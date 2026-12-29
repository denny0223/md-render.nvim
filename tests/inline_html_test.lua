-- HTML tags in the middle of a line
-- Run: nvim --headless -u NONE --noplugin -l tests/inline_html_test.lua

package.path = vim.fn.getcwd() .. "/lua/?.lua;" .. vim.fn.getcwd() .. "/lua/?/init.lua;" .. package.path

local ContentBuilder = require("md-render.content_builder").ContentBuilder
local image = require "md-render.image"

image.supports_kitty = function()
  return true
end
image._test_cell_size = { cell_w = 10, cell_h = 20 }
vim.o.background = "dark"

local pass_count = 0
local fail_count = 0

local function assert_eq(actual, expected, msg)
  if vim.deep_equal(actual, expected) then
    pass_count = pass_count + 1
  else
    fail_count = fail_count + 1
    print("FAIL: " .. msg)
    print("  expected: " .. vim.inspect(expected))
    print("  actual:   " .. vim.inspect(actual))
  end
end

local function test(name, fn)
  local ok, err = pcall(fn)
  if not ok then
    fail_count = fail_count + 1
    print("ERROR: " .. name .. ": " .. tostring(err))
  end
end

--- The text (without blank and image rows) and the image titles of `lines`.
local function render(lines, opts)
  local b = ContentBuilder.new()
  b:render_document(
    lines,
    vim.tbl_extend("force", { max_width = 80, indent = "", buf_dir = vim.fn.getcwd() .. "/tests/fixtures" }, opts or {})
  )
  local content = b:result()
  local images, image_rows = {}, {}
  for _, p in ipairs(content.image_placements) do
    table.insert(images, p.display_name)
    image_rows[p.line] = true -- the caption, 1-indexed
  end
  local text, sources = {}, {}
  for i, l in ipairs(content.lines) do
    if l:match "%S" and not image_rows[i] and not l:find("Loading image", 1, true) then
      table.insert(text, vim.trim(l))
      table.insert(sources, content.source_line_map[i])
    end
  end
  return text, images, content, sources
end

test("a paragraph is broken at <p> and <div>", function()
  local lines, _, _, src = render { "one", 'two <p align="center"> three </p> four', "<div>five</div>" }
  assert_eq(lines, { "one two", "three", "four", "five" }, "lines")
  assert_eq(src, { 1, 2, 2, 3 }, "source lines")
  assert_eq((render { "two <p>three</p> four" }), { "two", "three", "four" }, "no tag is left")
end)

test("text on the line that opens or closes a <p> is kept", function()
  assert_eq((render { "<p>one", "two</p>", "", "three" }), { "one two", "three" }, "both ends")
end)

test("lines whose tags must stay on them are left alone", function()
  for _, line in ipairs {
    "| a <p>b</p> |",
    "- item <p>b</p>",
    "1. item <p>b</p>",
    "> quote <p>b</p>",
    "# heading <p>b</p>",
    "    code <p>b</p>",
    "code `<p>` span",
    "<td><p>b</p></td>",
    "<pre> <p> <param>",
    "a < b <param> c",
  } do
    local expected = line:gsub("^[->] ", ""):gsub("`", "")
    local text = render { line }
    assert_eq(text[1]:find(vim.trim(expected), 1, true) ~= nil, true, line)
  end
  local fenced = { "```html", "a <p>b</p>", "a <picture>", "</picture>", "```" }
  assert_eq((render(fenced)), vim.list_slice(fenced, 2, 4), "fenced code")
end)

test("a <picture> that starts in the middle of a line", function()
  local text, images, content = render({
    'before <p align="center"> <picture> <source media="(prefers-color-scheme: dark)" srcset="test_4x4.png">',
    '    <img src="missing.png" alt="pic">',
    "  </picture>",
    "</p>",
    "",
    "after",
  }, { source_line_offset = 10 })
  assert_eq(images, { "pic" }, "the image is placed")
  assert_eq(text, { "before", "after" }, "no tag is left")
  local pic = content.image_placements[1]
  assert_eq(
    { pic.path, content.source_line_map[pic.line + 1] },
    { vim.fn.getcwd() .. "/tests/fixtures/test_4x4.png", 12 },
    "selected source and img row"
  )
end)

test("a <picture> within a sentence becomes a link in it", function()
  local text, images = render { "see <picture>", '<img src="test_4x4.png" alt="pic">', "</picture> here" }
  assert_eq(images, {}, "no block image, as for ![](…) in a sentence")
  assert_eq(#text, 1, "one line")
  assert_eq(text[1]:match "^see .*pic here$" ~= nil, true, "the alt text stands in for it")
end)

test("a <picture> that is never closed swallows nothing", function()
  local lines = { "see <picture>", "one", "", "two </picture>" }
  assert_eq((render(lines)), { "see <picture> one", "two </picture>" }, "the blank line ends it")
end)

test("several <img> on one line are all shown, in order", function()
  local text, images = render {
    "<img src=\"test_4x4.png\" alt=\"a\"> ![b](test_4x4.png) <img alt='c' src='test_4x4.png' />",
  }
  assert_eq(images, { "a", "b", "c" }, "three images")
  assert_eq(text, {}, "and nothing else")
  local _, pictures =
    render { '<picture><img src="test_4x4.png" alt="a"></picture> <picture><img src="test_4x4.png" alt="b"></picture>' }
  assert_eq(pictures, { "a", "b" }, "two pictures")
  local _, separate = render { 'lead <p><img src="test_4x4.png" alt="a"></p><p><img src="test_4x4.png" alt="b"></p>' }
  assert_eq(separate, { "a", "b" }, "underscores in attributes stay with their tags")
end)

test("only parsed HTML can break a paragraph", function()
  local tag = '<img src="test_4x4.png" alt="hidden">'
  local text, images = render {
    "lead %% <div>" .. tag .. "</div> %% <!-- <p>hidden</p> --> end <p>ok</p> after",
  }
  assert_eq(text, { "lead end", "ok", "after" }, "hidden content stays hidden")
  assert_eq(images, {}, "comments cannot request media")
  for _, line in ipairs {
    "text <template><template></template><p>" .. tag .. "</p></template> end",
    "text <code><code></code><p>" .. tag .. "</p></code> end",
    "text [link <p>" .. tag .. "</p>](real.md) end",
    "text $<p>" .. tag .. "</p>$ end",
  } do
    local _, placements = render { line }
    assert_eq(placements, {}, "no promotion in " .. line)
  end
  assert_eq((render { "a **bold <p>text</p> end**" }), { "a bold <p>text</p> end" }, "spanning emphasis")
  assert_eq(
    (render { [[alpha ``<p>sa`mple</p>`` [尾](next.md "<p>trap</p>")]] }),
    { "alpha <p>sa`mple</p> 尾" },
    "code span and link title"
  )
end)

test("breaks do not create Markdown blocks", function()
  local text, _, content = render {
    'before <p title="foo > bar">**ok** [鏈](next.md)</p> # heading <div>[id]: go</div> [id]',
  }
  assert_eq(text, { "before", "ok 鏈", "# heading", "[id]: go", "[id]" }, "block syntax stays literal")
  assert_eq(#content.link_metadata, 1, "only the real link")
  local link = content.link_metadata[1]
  assert_eq(
    { link.url, content.lines[link.line + 1]:sub(link.col_start + 1, link.col_end) },
    { "next.md", "鏈" },
    "UTF-8 link"
  )
  assert_eq((render { "a <p>- item</p> ---" }), { "a", "- item", "---" }, "list and rule")
  assert_eq((render { "a <p>x</p> b", "---" })[1], "## a <p>x</p> b", "setext heading owns its line")
  assert_eq((render { "a <div>outer <p>inner</p></div> tail" }), { "a", "outer", "inner", "tail" }, "nested breaks")
  assert_eq((render { "a <p>inner", "</p> tail" }), { "a", "inner", "tail" }, "following raw closing row")
  assert_eq((render { "<div>one</div> trailing" }), { "one", "trailing" }, "raw suffix shown once")
end)

test("raw paragraphs preserve folds, literal embeds and cross-row anchors", function()
  local text, images =
    render { "<p>one", "<details><summary>Title</summary>", 'hidden <img src="test_4x4.png">', "</details>", "two</p>" }
  assert_eq(table.concat(text):find("hidden", 1, true), nil, "collapsed body stays hidden")
  assert_eq(images, {}, "no images in collapsed content")
  text, images = render { "<p>first</p> <p>![[test_4x4.png]]</p>" }
  assert_eq(text, { "first", "![[test_4x4.png]]" }, "raw Markdown is literal")
  assert_eq(images, {}, "raw Markdown cannot request images")
  local _, captions, content = render { '<p><a href="guide.md">', '<img src="test_4x4.png" alt="photo">', "</a></p>" }
  assert_eq(captions, { "photo" }, "standalone image retained")
  assert_eq(content.link_metadata[1].url, "guide.md", "enclosing anchor retained")
  assert_eq(content.source_line_map[content.image_placements[1].line + 1], 2, "image row")
  local _, _, anchors = render { "<p>one", 'two</p><a href="guide.md">MORE', "LINE</a>" }
  assert_eq(#anchors.link_metadata, 2, "anchor spans two rows")
end)

test("a picture cannot consume the following block", function()
  for _, block in ipairs {
    { "```html", '<img src="test_4x4.png" alt="trap">', "```" },
    { "<pre>", "literal <p>x</p>", "</pre>" },
  } do
    local _, images, content =
      render { "see <picture>", block[1], block[2], "</picture>", block[3], "", "[tail](next.md)" }
    assert_eq(images, {}, "no image across the boundary")
    local rows = {}
    for i, line in ipairs(content.lines) do
      rows[content.source_line_map[i]] = line
    end
    assert_eq({ rows[3], rows[4] }, { block[2], "</picture>" }, "literal rows")
    assert_eq(content.source_line_map[content.link_metadata[1].line + 1], 7, "following link")
  end
end)

test("image rows count once toward the preview limit", function()
  local text, captions, content = render(
    { 'one <p><img src="test_4x4.png" alt="pic"></p> [tail](guide.md)' },
    { max_lines = 5 }
  )
  assert_eq(text, { "one", "tail" }, "room for trailing text")
  assert_eq(captions, { "pic" }, "image retained")
  assert_eq(content.link_metadata[1].url, "guide.md", "tail is navigable")
  assert_eq(
    (render({ "one <p>two</p> three" }, { max_lines = 2 })),
    { "one", "two", "... (truncated)" },
    "text truncates at limit"
  )
end)

test("leading raw paragraphs retain their list containers", function()
  assert_eq((render { "- <p>one", "  two</p>", "  tail" }), { "• <p>one", "two</p>", "tail" }, "list marker")
  assert_eq(
    (render { "1. <p>one", "   two</p>", "2. <p>three", "   four</p>" }),
    { "1. <p>one", "two</p>", "2. <p>three", "four</p>" },
    "numbered items"
  )
  assert_eq((render { "- first", "  <p>one", "  two</p>" }), { "• first", "<p>one", "two</p>" }, "list continuation")
  assert_eq((render { "- first", "", "  next <p>one</p>" }), { "• first", "next <p>one</p>" }, "indented paragraph")
end)

test("a raw closing line cannot split a multiline token", function()
  assert_eq(
    (render { "<p>one</p><!-- secret", "body", "-->visible" }),
    { "<p>one</p>", "visible" },
    "comment stays hidden"
  )
  local _, _, content = render { "<p>one", "two</p><img", 'src="test_4x4.png" alt="actual">', "next" }
  assert_eq(content.link_metadata[1].url, "test_4x4.png", "complete image link")
end)

test("a collapsed details block hides its first row without a summary", function()
  local tag = '<img src="test_4x4.png" alt="hidden">'
  for _, body in ipairs {
    { tag },
    { tag .. tag },
    { "<p>" .. tag .. tag .. "</p>" },
    {
      "",
      "lead <p>" .. tag .. "</p> tail",
      "",
    },
  } do
    local lines = { "<details>" }
    vim.list_extend(lines, body)
    lines[#lines + 1] = "</details>"
    local text, images = render(lines)
    assert_eq(images, {}, "no hidden images")
    assert_eq(text, { "▶ Details" }, "only the default summary is visible")
  end
  local _, shown = render { "<details open>", tag .. tag, "</details>" }
  assert_eq(shown, { "hidden", "hidden" }, "expanded body stays visible")
end)

test("literal containers never promote image rows", function()
  local tag = '<img src="test_4x4.png" alt="literal">'
  for _, name in ipairs { "script", "style", "pre", "textarea", "template", "code", "iframe", "title" } do
    local first, last = "<" .. name .. ">", "</" .. name .. ">"
    for _, lines in ipairs {
      { first, tag, last },
      { first, tag .. tag, last },
      { "<div>", first, tag .. tag, last, "</div>" },
    } do
      local _, images = render(lines)
      assert_eq(images, {}, "no image in " .. name)
    end
  end
  local _, images =
    render { "<div>", "<template><template></template>", tag .. tag, "</template>", tag .. tag, "</div>" }
  assert_eq(images, { "literal", "literal" }, "resume after the outer closing tag")
end)

test("nested emphasis keeps images inline", function()
  local tag = '<img src="test_4x4.png" alt="literal">'
  for _, line in ipairs {
    "lead **bold <p>" .. tag .. "</p> *inner*** tail",
    "lead ***bold italic <p>" .. tag .. "</p> rest** end* tail",
  } do
    local text, images = render { line }
    assert_eq(images, {}, "no promotion in nested emphasis")
    assert_eq(table.concat(text):find("*", 1, true), nil, "no orphan markers")
  end
end)

print(string.format("\ninline_html_test: %d passed, %d failed", pass_count, fail_count))
if fail_count > 0 then os.exit(1) end
