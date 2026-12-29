-- <picture>: the image for the current 'background' is shown
-- Run: nvim --headless -u NONE --noplugin -l tests/picture_test.lua

package.path = vim.fn.getcwd() .. "/lua/?.lua;" .. vim.fn.getcwd() .. "/lua/?/init.lua;" .. package.path

local ContentBuilder = require("md-render.content_builder").ContentBuilder
local image = require "md-render.image"
local inline = require "md-render.inline"
local picture = require "md-render.picture"
local preview = require "md-render.preview"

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

local DARK = '<source media="(prefers-color-scheme: dark)" srcset="dark.png">'
local LIGHT = '<source media="(prefers-color-scheme: light)" srcset="light.png">'

local function pic(sources, img)
  return "<picture>" .. sources .. (img or '<img src="base.png" alt="x">') .. "</picture>"
end

--- The src of the image `line` is reduced to.
local function src(line, background)
  return inline.html_target(picture.resolve(line, background))
end

test("the source for the background is chosen", function()
  assert_eq(src(pic(DARK), "dark"), "dark.png", "dark source on dark")
  assert_eq(src(pic(DARK), "light"), "base.png", "img on light")
  assert_eq(src(pic(DARK .. LIGHT), "light"), "light.png", "light source on light")
  assert_eq(src(pic "", "dark"), "base.png", "no source at all")
end)

test("the other attributes of the img are kept", function()
  assert_eq(
    picture.resolve(pic(DARK, '<img data-src="lazy.png" alt="x" src=\'base.png\' width="10" />'), "dark"),
    '<img data-src="lazy.png" alt="x" src="dark.png" width="10" />',
    "only src is replaced"
  )
end)

test("tags and quotes may be written in other ways", function()
  local line = "<PICTURE><Source srcset='d.png' media='( Prefers-Color-Scheme:DARK )'/><IMG src=\"b.png\"></PICTURE>"
  assert_eq(src(line, "dark"), "d.png", "case, quotes and spacing")
end)

test("the first srcset candidate is used", function()
  local media = '<source media="(prefers-color-scheme: dark)" srcset="%s">'
  assert_eq(src(pic(media:format "a.png 1x, b.png 2x"), "dark"), "a.png", "with a descriptor")
  assert_eq(src(pic(media:format "a.png, b.png 2x"), "dark"), "a.png", "without a descriptor")
  assert_eq(src(pic(media:format ""), "dark"), "base.png", "empty srcset")
end)

test("sources with other conditions are passed over", function()
  for _, attrs in ipairs {
    'media="(min-width: 600px)"',
    'media="(prefers-color-scheme: dark) and (min-width: 600px)"',
    'type="image/avif"',
    "type=image/avif",
    "type",
    "media",
    "media=print",
  } do
    assert_eq(src(pic("<source " .. attrs .. ' srcset="other.png">'), "dark"), "base.png", attrs)
  end
end)

test("only real source attributes before the image can select a URL", function()
  local hidden = '<source srcset="hidden.png">'
  assert_eq(src(pic("<!-- " .. hidden .. " -->")), "base.png", "comment")
  assert_eq(src(pic [[<source title=' srcset="hidden.png"'>]]), "base.png", "quoted text")
  assert_eq(src(pic "<source srcset>"), "base.png", "missing value")
  assert_eq(src(pic("", '<img src="base.png">' .. hidden)), "base.png", "late source")
  assert_eq(src(pic("<source srcset=first.png>" .. DARK), "dark"), "first.png", "source order")
  local img = [[<img alt='a > b src="lazy.png"' src="base.png">]]
  local tag = picture.resolve(pic([[<source srcset='a"b.png'>]], img))
  assert_eq(inline.html_target(tag), 'a"b.png', "URL stays inside the value")
  assert_eq(inline.html_attribute(tag, "alt"), 'a > b src="lazy.png"', "alt preserved")
end)

test("what cannot be resolved is left as written", function()
  for _, line in ipairs {
    "write `" .. pic(DARK) .. "` in the README",
    "write ``" .. pic(DARK) .. "`` in the README",
    "\\" .. pic(DARK),
    "<!-- " .. pic(DARK) .. " -->",
    "<script>" .. pic(DARK) .. "</script>",
    "<code>" .. pic(DARK) .. "</code>",
    "<picture-frame>" .. DARK .. '<img src="base.png"></picture-frame>',
    "<picture>" .. DARK .. "</picture>",
    "<picture>" .. DARK,
  } do
    assert_eq(picture.resolve(line, "dark"), line, line)
  end
end)

test("several pictures and the text around them", function()
  assert_eq(
    picture.resolve("a " .. pic(DARK, '<img src="1.png">') .. " b " .. pic("", '<img src="2.png">') .. " c", "dark"),
    'a <img src="dark.png"> b <img src="2.png"> c',
    "each one is replaced in place"
  )
end)

local fixtures = vim.fn.getcwd() .. "/tests/fixtures"

local function build(lines, offset)
  local original = image.supports_kitty
  image.supports_kitty = function()
    return true
  end
  local b = ContentBuilder.new()
  local ok, err = pcall(
    b.render_document,
    b,
    lines,
    { max_width = 80, indent = "  ", buf_dir = fixtures, source_line_offset = offset }
  )
  image.supports_kitty = original
  if not ok then error(err) end
  return b:result()
end

test("mixed image rows keep each source, caption and enclosing link", function()
  local first = [[<IMG alt="x > src='wrong.png'" data-src="missing.png" src="test_4x4.png">]]
  local last = [[<img alt='*literal*' src='https://example.invalid/last.png?a=1&amp;b=2' />]]
  local content = build({
    first .. " [![**middle**][logo]](guide.md) " .. last,
    "",
    "[logo]: test_4x4.png",
    "",
    "[after](next.md)",
  }, 10)
  local images = content.image_placements
  assert_eq(#images, 3, "all three occurrences")
  assert_eq(images[1].path, fixtures .. "/test_4x4.png", "real src after quoted > and fake attributes")
  assert_eq(images[3].src_url, "https://example.invalid/last.png?a=1&b=2", "remote query separator")
  assert_eq(
    vim.tbl_map(function(p)
      return { p.display_name, content.source_line_map[p.line + 1] }
    end, images),
    { { "x > src='wrong.png'", 11 }, { "middle", 11 }, { "*literal*", 11 } },
    "caption ownership"
  )
  assert_eq(#content.link_metadata, 2, "only the linked image and following link")
  local link = content.link_metadata[1]
  assert_eq({ link.url, link.line }, { "guide.md", images[2].line - 1 }, "href follows its own occurrence")
  assert_eq(content.link_metadata[2].url, "next.md", "following link remains independent")
end)

test("adjacent pictures keep the source row of each img", function()
  local source = '<source srcset="test_4x4.png">'
  local first = pic(source, '<img src="missing.png" alt="first">')
  local last = '<img src="test_4x4.png" alt="last"></picture>'
  for _, lines in ipairs { { first .. "<picture>" .. last }, { first .. " <picture>", last } } do
    local content = build(lines)
    assert_eq(
      vim.tbl_map(function(p)
        return { p.display_name, content.source_line_map[p.line + 1] }
      end, content.image_placements),
      { { "first", 1 }, { "last", #lines } },
      "each picture owns its fallback row"
    )
  end
end)

test("only complete, image-only rows use the block layout", function()
  local tag = '<img src="test_4x4.png" alt="photo">'
  local pair = tag .. tag
  local raw = build { "<div>", pair, "</div>" }
  assert_eq(#raw.image_placements, 2, "a raw HTML row can hold two images")
  for _, case in ipairs {
    { { "before " .. tag .. " " .. pic("", tag) .. " after" }, "after" },
    { { tag .. [[<img alt="missing" data-src="test_4x4.png">]] .. tag }, "missing" },
    { { "<div>", tag .. " ![literal](test_4x4.png) " .. tag, "</div>" }, "![literal](test_4x4.png)" },
    { { "> <div>", "> " .. pair, "> </div>" }, "photo" },
    { { "- <div>", "  " .. pair, "  </div>" }, "photo" },
    { { "| A |", "|---|", "| " .. pair .. " |" }, "photo" },
  } do
    local content = build(case[1])
    assert_eq(#content.image_placements, 0, "keep the existing text layout for " .. case[1][1])
    assert_eq(table.concat(content.lines):find(case[2], 1, true) ~= nil, true, "retain " .. case[2])
  end
  local linked = build { '<a href="guide.md">', pair, "</a>" }
  assert_eq(#linked.image_placements, 0, "an enclosing anchor stays with the raw row")
  assert_eq(linked.link_metadata[1].url, "guide.md", "the anchor is preserved")
end)

test("a picture over several lines becomes an image placement", function()
  vim.o.background = "dark"
  local content = build {
    '<p align="center">',
    "  <picture>",
    '    <source media="(prefers-color-scheme: dark)" srcset="test_4x4.png">',
    '    <img src="missing.png" alt="first" width="280">',
    "  </picture>",
    "  <picture>",
    '    <source media="(prefers-color-scheme: light)" srcset="missing.png">',
    '    <img src="test_4x4.png" alt="second" width="280">',
    "  </picture>",
    "</p>",
    "",
    "[after](next.md)",
  }
  local titles = vim.tbl_map(function(p)
    return p.display_name
  end, content.image_placements)
  assert_eq(titles, { "first", "second" }, "both pictures are placed")
  for i, placement in ipairs(content.image_placements) do
    assert_eq(content.source_line_map[placement.line + 1], 4 * i, "placement belongs to img")
  end
  assert_eq(content.link_metadata[#content.link_metadata].url, "next.md", "following link")
  local text = table.concat(content.lines, "\n")
  assert_eq(text:find("<", 1, true), nil, "no tag is left in the text")
  assert_eq(content.source_line_map[#content.source_line_map], 12, "the text after keeps its source line")
end)

test("multiline tokens and comments keep the selected image on its own row", function()
  local content = build({
    "<picture>",
    '  <!-- <source srcset="https://example.invalid/hidden.png"> -->',
    "  <source",
    '    srcset="test_4x4.png 1x, missing.png 2x">',
    "  <img",
    '    src="missing.png" alt="a > b">',
    "</picture>",
    "",
    "after",
  }, 10)
  local placed = content.image_placements[1]
  assert_eq(#content.image_placements, 1, "one image")
  assert_eq(placed.path, fixtures .. "/test_4x4.png", "local candidate")
  assert_eq(placed.display_name, "a > b", "preserved alt")
  assert_eq(content.source_line_map[placed.line + 1], 15, "offset img row")
  assert_eq(content.source_line_map[#content.lines], 19, "offset after")
  assert_eq(content.source_line_map[1], 15, "no empty wrapper rows")
end)

test("literal examples never place the selected remote image", function()
  local markup = pic '<source srcset="https://example.invalid/hidden.png">'
  for _, lines in ipairs {
    { "``" .. markup .. "``" },
    { "    " .. markup },
    { "> ```html", "> " .. markup, "> ```" },
  } do
    local content = build(lines)
    assert_eq(#content.image_placements, 0, "no image in code")
    assert_eq(table.concat(content.lines):find("<picture>", 1, true) ~= nil, true, "literal opening")
  end
end)

test("pictures keep list markers, links, table cells and joined source rows", function()
  local source = '<source srcset="test_4x4.png">'
  local markup = pic(source)
  local ordered = build { "1. <picture>", "   " .. source, '   <img src="base.png">', "   </picture>", "", "2. next" }
  assert_eq(vim.trim(ordered.lines[1]), "1.", "ordered list marker")
  local joined = build { "<picture>" .. source, '<img src="base.png">', "</picture>" }
  assert_eq(joined.source_line_map[joined.image_placements[1].line + 1], 2, "joined img row")
  local linked = build { '<a href="guide.md">', markup, "</a>" }
  assert_eq(linked.link_metadata[1].url, "guide.md", "enclosing href")
  local heading = build { '<h1><a href="guide.md">docs</a> ' .. markup .. "</h1>" }
  assert_eq(#heading.link_metadata, 1, "unrelated heading link stays on the text")
  local reference = build { "[" .. markup .. "][]", "", "[" .. markup .. "]: guide.md" }
  assert_eq(reference.link_metadata[1].url, "guide.md", "collapsed reference uses the source label")
  local unrelated =
    build { "![" .. markup .. "][]", "", "[" .. picture.resolve(markup) .. "]: https://example.invalid/other.png" }
  assert_eq(#unrelated.image_placements, 0, "resolution cannot create a Markdown reference")
  for _, lines in ipairs {
    { "| Logo |", "|---|", "| " .. markup .. " |" },
    { "<table><tr><td>" .. markup .. "</td></tr></table>" },
  } do
    local cell = build(lines)
    assert_eq(cell.image_placements[1].path, fixtures .. "/test_4x4.png", "table image source")
    assert_eq(table.concat(cell.lines):find("<picture>", 1, true), nil, "no table markup")
  end
end)

test("preserve attribute values when selecting sources", function()
  local remote = "https://example.invalid/logo.png?a=1&amp;b=2"
  local content = build { pic('<source srcset="' .. remote .. '">', [[<img src="base.png" alt="a &amp;amp; b\!">]]) }
  assert_eq(content.image_placements[1].src_url, "https://example.invalid/logo.png?a=1&b=2", "query separator")
  assert_eq(content.image_placements[1].display_name, [[a &amp;amp; b\!]], "literal caption and backslashes")
  local tag = picture.resolve(pic("", "<img src=base.png alt=logo>"))
  local path, alt = inline.html_image(tag)
  assert_eq({ path, alt }, { "base.png", "logo" }, "unquoted fallback")
  assert_eq(inline.html_image(picture.resolve(pic("", '<img src="a\nb.png">'))), "a\nb.png", "literal filename")
  assert_eq(src(pic '<source srcset="a,b.png, next.png">'), "a,b.png", "interior comma")
  assert_eq(inline.html_image '<img src="a&amp;b.png">', "a&amp;b.png", "local file stays literal")
  local encoded = '<img src="https&#58;//example.invalid/hidden.png">'
  assert_eq(#build({ encoded }).image_placements, 0, "cannot turn a path into a download")
  assert_eq(#build({ "| A |", "|---|", "| " .. encoded .. " |" }).image_placements, 0, "table keeps local paths")
  local _, caption = inline.html_image(picture.resolve(pic("", '<img src="base.png" alt="a\r\nb">')))
  assert_eq(caption, "a b", "CRLF is one space")
end)

test("inert and literal HTML cannot select a remote source", function()
  local markup = pic '<source srcset="https://example.invalid/hidden.png">'
  for _, lines in ipairs {
    { "<template>", markup, "</template>" },
    { "<div>", "<code><code></code>", markup, "</code>", "</div>" },
    { ("<b>"):rep(inline.MAX_NESTING + 1), markup, ("</b>"):rep(inline.MAX_NESTING + 1) },
  } do
    local content = build(lines)
    assert_eq(#content.image_placements, 0, "no download")
    assert_eq(table.concat(content.lines):find("<picture>", 1, true) ~= nil, true, "preserve literal bytes")
  end
end)

test("a picture in a fenced code block is shown as code", function()
  local text = table.concat(build({ "```html", pic(DARK), "```" }).lines, "\n")
  assert_eq(text:find("<picture>", 1, true) ~= nil, true, "the tag is still there")
end)

test("the preview follows 'background'", function()
  vim.o.background = "dark"
  vim.cmd "enew"
  vim.api.nvim_buf_set_lines(0, 0, -1, false, {
    "text " .. pic('<source media="(prefers-color-scheme: dark)" srcset="d.png">', '<img src="l.png">'),
  })
  vim.bo.filetype = "markdown"
  preview.show_tab()
  local buf = vim.api.nvim_get_current_buf()
  assert_eq(vim.b[buf].md_render, true, "the preview is open")
  local function shows(needle)
    return vim.wait(2000, function()
      return table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n"):find(needle, 1, true) ~= nil
    end, 10)
  end
  assert_eq(shows "d.png", true, "dark image first")
  local session = preview._sessions[buf]
  local rebuild, builds = session.rebuild, 0
  session.rebuild = function(self, ...)
    builds = builds + 1
    return rebuild(self, ...)
  end
  vim.o.background = "light"
  vim.api.nvim_exec_autocmds("ColorScheme", { pattern = "default" })
  assert_eq(shows "l.png", true, "light image after the change")
  vim.wait(30, function()
    return false
  end)
  assert_eq(builds, 1, "background and colorscheme share one rebuild")
  builds = 0
  vim.o.background = "dark"
  assert_eq(shows "d.png", true, "OptionSet works without ColorScheme")
  assert_eq(builds, 1, "one standalone background rebuild")
  session.rebuild = rebuild
end)

test("hidden jumps and reentrant builds never fetch the stale picture", function()
  vim.cmd "tabnew"
  vim.o.background = "dark"
  vim.o.hidden = true
  vim.bo.filetype = "markdown"
  local dark = "https://example.invalid/dark.png"
  local light = "https://example.invalid/light.png"
  local markup =
    pic('<source media="(prefers-color-scheme: dark)" srcset="' .. dark .. '">', '<img src="' .. light .. '">')
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { markup, "", "# Target" })
  local requests = {}
  image._set_kitty_supported(true)
  image._test_cell_size = { cell_w = 10, cell_h = 20 }
  image.set_download_fn(function(url, _, callback)
    requests[#requests + 1] = url
    callback(false)
    return true
  end)
  preview.toggle()
  local session = preview._sessions[vim.api.nvim_get_current_buf()]
  assert_eq(
    vim.wait(1000, function()
      return #requests > 0
    end),
    true,
    "first request"
  )
  vim.api.nvim_win_set_cursor(0, { session.content.heading_anchors.target + 1, 0 })
  vim.cmd.clearjumps()
  vim.cmd "normal! m'"
  preview.toggle()
  requests = {}
  vim.o.background = "light"
  vim.wait(50)
  vim.cmd.normal { args = { vim.keycode "<C-o>" }, bang = true }
  assert_eq(
    vim.wait(1000, function()
      return vim.tbl_contains(requests, light)
    end),
    true,
    "new request"
  )
  assert_eq(vim.tbl_contains(requests, dark), false, "no stale download during BufEnter")
  local original = preview.build_content
  preview.build_content = function(...)
    local content = original(...)
    preview.build_content = original
    -- A terminal probe can deliver an OptionSet before an outer build returns.
    vim.o.background = "dark"
    vim.wait(50)
    return content
  end
  session:rebuild()
  assert_eq(session.content.image_placements[1].src_url, dark, "outer build cannot overwrite the new selection")
  image.set_download_fn(nil)
end)

print(string.format("\npicture_test: %d passed, %d failed", pass_count, fail_count))
if fail_count > 0 then os.exit(1) end
