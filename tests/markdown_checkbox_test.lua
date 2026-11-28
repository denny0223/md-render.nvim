-- Test checkbox rendering in Markdown.render
-- Run: nvim --headless -u NONE --noplugin -l tests/markdown_checkbox_test.lua

package.path = vim.fn.getcwd() .. "/lua/?.lua;" .. vim.fn.getcwd() .. "/lua/?/init.lua;" .. package.path

local Markdown = require "md-render.markdown"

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

-- Helper: render and return text, highlights, list_marker
local function render(input)
  local text, highlights, links, special_type, list_marker = Markdown.render(input)
  return text, highlights, list_marker
end

test("checkbox states follow the selected style with stable display width", function()
  local icons = require "md-render.icons"
  local original_style = icons.config().requested_style
  local original_ambiwidth = vim.o.ambiwidth
  for _, style in ipairs { "nerd", "unicode" } do
    icons.setup { style = style }
    for _, ambiwidth in ipairs { "single", "double" } do
      vim.o.ambiwidth = ambiwidth
      for _, case in ipairs {
        { " ", "󰄱", "⬜", "Comment" },
        { "x", "󰄲", "✅", "DiagnosticOk" },
        { "X", "󰄲", "✅", "DiagnosticOk" },
        { "-", "󰡖", "➖", "DiagnosticWarn" },
      } do
        local text, highlights, marker = render("- [" .. case[1] .. "] task")
        assert_eq(vim.fn.strcharpart(marker, 0, 1), case[style == "nerd" and 2 or 3], "checkbox follows the style")
        assert_eq(vim.api.nvim_strwidth(marker), 3, "checkbox marker keeps three display cells")
        assert_eq(highlights[1].hl, case[4], "checkbox retains its state highlight")
        assert_eq(highlights[1].end_col, #marker, "checkbox highlight does not consume content")
        assert_eq(text, marker .. "task", "checkbox padding separates the content")
      end
    end
  end
  icons.setup { style = original_style }
  vim.o.ambiwidth = original_ambiwidth
end)

-- Unchecked checkbox
test("unchecked checkbox text", function()
  local text, highlights, list_marker = render "- [ ] todo item"
  -- list_marker should be the icon (no dash)
  assert_eq(list_marker:match "^%s*[-*]", nil, "unchecked: list_marker should not contain dash")
  -- rendered text should not contain [ ]
  assert_eq(text:find "%[ %]", nil, "unchecked: rendered text should not contain [ ]")
  -- rendered text should not start with "- "
  assert_eq(text:match "^%- ", nil, "unchecked: rendered text should not start with '- '")
  -- rendered text should contain the content
  assert(text:find "todo item", "unchecked: rendered text should contain 'todo item'")
  -- highlight should be Comment
  assert_eq(highlights[1].hl, "Comment", "unchecked: highlight should be Comment")
end)

-- Checked checkbox (lowercase x)
test("checked checkbox text", function()
  local text, highlights, list_marker = render "- [x] done item"
  assert_eq(text:find "%[x%]", nil, "checked: rendered text should not contain [x]")
  assert_eq(text:match "^%- ", nil, "checked: rendered text should not start with '- '")
  assert(text:find "done item", "checked: rendered text should contain 'done item'")
  assert_eq(highlights[1].hl, "DiagnosticOk", "checked: highlight should be DiagnosticOk")
end)

-- Checked checkbox (uppercase X)
test("checked checkbox uppercase X", function()
  local text, highlights, list_marker = render "- [X] done item"
  assert_eq(text:find "%[X%]", nil, "checked uppercase: rendered text should not contain [X]")
  assert_eq(highlights[1].hl, "DiagnosticOk", "checked uppercase: highlight should be DiagnosticOk")
end)

-- Partial checkbox (-)
test("partial checkbox text", function()
  local text, highlights, list_marker = render "- [-] in progress"
  assert_eq(text:find "%[%-%]", nil, "partial: rendered text should not contain [-]")
  assert(text:find "in progress", "partial: rendered text should contain 'in progress'")
  assert_eq(highlights[1].hl, "DiagnosticWarn", "partial: highlight should be DiagnosticWarn")
end)

test("checkbox marker requires whitespace before content", function()
  for _, marker in ipairs { "[x]", "[X]", "[ ]" } do
    local text, highlights, list_marker = render("- " .. marker .. "done")
    assert_eq(text, "• " .. marker .. "done", marker .. ": adjacent text keeps literal marker")
    assert_eq(list_marker, "• ", marker .. ": ordinary bullet marker")
    assert_eq(highlights[1].hl, "Special", marker .. ": ordinary bullet styling")
  end
end)

test("checkbox separator and empty-marker behavior", function()
  for marker, style in pairs {
    ["[x]"] = "DiagnosticOk",
    ["[X]"] = "DiagnosticOk",
    ["[ ]"] = "Comment",
    ["[-]"] = "DiagnosticWarn",
  } do
    local spaced_text, _, spaced_marker = render("- " .. marker .. " task")
    local tabbed_text, tabbed_highlights = render("- " .. marker .. "\ttask")
    assert_eq(tabbed_text, spaced_text, marker .. ": tab separator matches space")
    assert_eq(tabbed_highlights[1].hl, style, marker .. ": task state survives tab separator")
    local empty_text, empty_highlights = render("- " .. marker)
    assert_eq(empty_text, spaced_marker, marker .. ": preserve existing empty task")
    assert_eq(empty_highlights[1].hl, style, marker .. ": preserve empty task state")
  end
end)

test("checkbox padding remains outside adjacent text highlights", function()
  local _, invalid_highlights = render "- [  ] todo"
  assert_eq(invalid_highlights[1].hl, "Special", "space collapsing cannot turn an invalid marker into a checkbox")
  for _, marker in ipairs { "[x]", "[X]", "[ ]", "[-]" } do
    for _, case in ipairs {
      { "**bold**   [label](/go)", "bold label" },
      { "*台灣*   [中文](/go)", "台灣 中文" },
    } do
      local text, highlights, list_marker = render("- " .. marker .. "   " .. case[1])
      local checkbox = highlights[1]
      assert_eq(text:sub(1, #list_marker), list_marker, "rendered marker retains its padding")
      assert_eq(text:sub(checkbox.col + 1, checkbox.end_col), list_marker, "checkbox span contains no body text")
      assert_eq(text:sub(#list_marker + 1), case[2], "body spaces still collapse after the preserved marker")
    end
  end
end)

-- Normal list item (no checkbox) - bullet replaced with •
test("normal list item bullet symbol", function()
  local text, highlights, list_marker = render "- normal item"
  assert_eq(list_marker:find "[-*+]", nil, "normal: list_marker should not contain raw bullet")
  assert(list_marker:find "•", "normal: list_marker should contain •")
  assert(text:find "normal item", "normal: rendered text should contain 'normal item'")
  assert_eq(highlights[1].hl, "Special", "normal: highlight should be Special")
end)

-- Asterisk list marker with checkbox
test("asterisk list marker checkbox", function()
  local text, highlights, list_marker = render "* [x] done"
  assert_eq(text:find "%[x%]", nil, "asterisk: rendered text should not contain [x]")
  assert_eq(highlights[1].hl, "DiagnosticOk", "asterisk: highlight should be DiagnosticOk")
end)

-- Ordered list with checkbox
test("ordered list checkbox", function()
  local text, highlights, list_marker = render "1. [x] done"
  assert_eq(text:find "%[x%]", nil, "ordered: rendered text should not contain [x]")
  assert_eq(highlights[1].hl, "DiagnosticOk", "ordered: highlight should be DiagnosticOk")
end)

-- Indented checkbox
test("indented checkbox", function()
  local text, highlights, list_marker = render "  - [x] nested done"
  assert_eq(text:find "%[x%]", nil, "indented: rendered text should not contain [x]")
  assert(text:find "nested done", "indented: rendered text should contain 'nested done'")
  -- list_marker should preserve leading whitespace
  assert_eq(list_marker:match "^(%s+)", "  ", "indented: list_marker should have 2-space indent")
  assert_eq(highlights[1].hl, "DiagnosticOk", "indented: highlight should be DiagnosticOk")
  -- highlight col should start after indent (2 bytes)
  assert_eq(highlights[1].col, 2, "indented: highlight col should start at 2 (after indent)")
end)

-- Highlight range should cover only the icon, not content text
test("highlight covers only icon", function()
  local text, highlights, list_marker = render "- [x] some content"
  local hl = highlights[1]
  -- The highlight should end at the list_marker boundary (icon + space)
  assert_eq(hl.end_col, #list_marker, "icon hl: end_col should equal list_marker byte length")
  -- The highlight should NOT extend into content
  assert(hl.end_col <= #list_marker, "icon hl: should not extend past list_marker")
end)

-- Text without checkbox should not be affected
test("non-list text unaffected", function()
  local text, highlights, list_marker = render "just some text"
  assert_eq(list_marker, nil, "non-list: list_marker should be nil")
end)

-- Checkbox with inline formatting
test("checkbox with bold content", function()
  local text, highlights, list_marker = render "- [x] **bold task**"
  assert_eq(text:find "%[x%]", nil, "bold: rendered text should not contain [x]")
  assert(text:find "bold task", "bold: rendered text should contain 'bold task'")
  -- Should have checkbox highlight and bold highlight
  local has_checkbox = false
  local has_bold = false
  for _, hl in ipairs(highlights) do
    if hl.hl == "DiagnosticOk" then has_checkbox = true end
    if hl.hl == "Bold" then has_bold = true end
  end
  assert(has_checkbox, "bold: should have checkbox highlight")
  assert(has_bold, "bold: should have bold highlight")
end)

-- Bullet symbol replacement tests

test("bullet: dash replaced with •", function()
  local text, highlights, list_marker = render "- item"
  assert(list_marker:find "•", "dash: should use • symbol")
  assert_eq(list_marker:find "-", nil, "dash: should not contain raw -")
end)

test("bullet: asterisk replaced with •", function()
  local text, highlights, list_marker = render "* item"
  assert(list_marker:find "•", "asterisk: should use • symbol")
end)

test("bullet: plus replaced with •", function()
  local text, highlights, list_marker = render "+ item"
  assert(list_marker:find "•", "plus: should use • symbol")
end)

test("bullet: nested level 1 uses ◦", function()
  local text, highlights, list_marker = render "  - nested item"
  assert(list_marker:find "◦", "nested 1: should use ◦ symbol")
end)

test("bullet: nested level 2 uses ▪", function()
  local text, highlights, list_marker = render "    - deep item"
  assert(list_marker:find "▪", "nested 2: should use ▪ symbol")
end)

test("bullet: nested level 3 cycles back to •", function()
  local text, highlights, list_marker = render "      - very deep item"
  assert(list_marker:find "•", "nested 3: should cycle back to • symbol")
end)

test("bullet: preserves indent in list_marker", function()
  local text, highlights, list_marker = render "  - nested"
  assert_eq(list_marker:match "^(%s+)", "  ", "nested: should preserve 2-space indent")
end)

test("ordered list: 1) style detected", function()
  local text, highlights, list_marker = render "1) item"
  assert_eq(list_marker, "1) ", "1) style: list_marker should be '1) '")
end)

test("bullet in blockquote: symbol replaced", function()
  local Markdown = require "md-render.markdown"
  local text, highlights, links, special_type, list_marker = Markdown.render "> - item in quote"
  assert_eq(special_type, "blockquote", "bq bullet: should be blockquote")
  assert(list_marker and list_marker:find "•", "bq bullet: list_marker should contain •")
  assert(text:find "item in quote", "bq bullet: should contain content")
end)

test("ordered list in blockquote: marker preserved", function()
  local Markdown = require "md-render.markdown"
  local text, highlights, links, special_type, list_marker = Markdown.render "> 1. first item"
  assert_eq(special_type, "blockquote", "bq ordered: should be blockquote")
  assert_eq(list_marker, "1. ", "bq ordered: list_marker should be '1. '")
end)

-- list_marker_type tests (CommonMark: same character/delimiter = same list)
test("list_marker_type: dash", function()
  assert_eq(Markdown.list_marker_type "- item", "-", "dash should return '-'")
end)

test("list_marker_type: asterisk", function()
  assert_eq(Markdown.list_marker_type "* item", "*", "asterisk should return '*'")
end)

test("list_marker_type: plus", function()
  assert_eq(Markdown.list_marker_type "+ item", "+", "plus should return '+'")
end)

test("list_marker_type: ordered dot", function()
  assert_eq(Markdown.list_marker_type "1. item", ".", "ordered dot should return '.'")
end)

test("list_marker_type: ordered paren", function()
  assert_eq(Markdown.list_marker_type "1) item", ")", "ordered paren should return ')'")
end)

test("list_marker_type: indented dash", function()
  assert_eq(Markdown.list_marker_type "  - item", "-", "indented dash should return '-'")
end)

test("list_marker_type: non-list", function()
  assert_eq(Markdown.list_marker_type "just text", nil, "plain text should be nil")
end)

test("list_marker_type: blank line", function()
  assert_eq(Markdown.list_marker_type "", nil, "blank line should be nil")
end)

-- render_document loose list collapsing tests
local ContentBuilder = require("md-render.content_builder").ContentBuilder

local function render_doc(input_lines, opts)
  local builder = ContentBuilder.new()
  builder:render_document(input_lines, opts or { max_width = 80, indent = "" })
  return builder.lines
end

test("ordered list numbering respects delimiters and source containers", function()
  local cases = {
    {
      name = "sibling markers may vary their indentation below the content column",
      source = { "3) first", "  3) second", "3) third" },
      lines = { "3) first", "  4) second", "5) third" },
      rows = { 1, 2, 3 },
    },
    {
      name = "consumed reference definitions separate lists",
      source = { "3) first", "", "[r]: /url", "", "3) second" },
      lines = { "3) first", "", "3) second" },
      rows = { 1, 2, 5 },
    },
    {
      name = "indented reference definitions remain inside their item",
      source = { "3) first", "", "   [r]: /url", "", "3) second" },
      lines = { "3) first", "", "4) second" },
      rows = { 1, 2, 5 },
    },
    {
      name = "four-space nested lists remain lists under bullet containers",
      -- An ordered sublist starting above 1 needs a paragraph boundary.
      source = { "- outer", "", "    3) first", "    3) second" },
      lines = { "• outer", "", "    3) first", "    4) second" },
      rows = { 1, 2, 3, 4 },
    },
    {
      name = "delimiter changes start new lists",
      source = { "3) first", "3) second", "1. dot", "1. next", "7) new", "7) last" },
      lines = { "3) first", "4) second", "1. dot", "2. next", "7) new", "8) last" },
      rows = { 1, 2, 3, 4, 5, 6 },
    },
    {
      name = "blank lines keep a list but an unrelated paragraph ends it",
      source = { "3) first", "", "3) second", "", "paragraph", "", "7) new", "7) last" },
      lines = { "3) first", "4) second", "", "paragraph", "", "7) new", "8) last" },
      rows = { 1, 3, 4, 5, 6, 7, 8 },
    },
    {
      name = "nested lists and item paragraphs preserve the parent counter",
      source = { "3) outer", "", "   7) child", "   7) child", "   - bullet", "3) outer", "", "   more", "3) last" },
      lines = { "3) outer", "   7) child", "   8) child", "   ◦ bullet", "4) outer", "", "   more", "5) last" },
      rows = { 1, 3, 4, 5, 6, 7, 8, 9 },
    },
    {
      name = "nested delimiter changes stay local",
      source = { "3) outer", "", "   7. child", "   7. child", "   2) new", "   2) next", "3) outer" },
      lines = { "3) outer", "", "   7. child", "   8. child", "   2) new", "   3) next", "4) outer" },
      rows = { 1, 2, 3, 4, 5, 6, 7 },
    },
    {
      name = "quote depth, optional spacing and separate quotes",
      source = {
        "> 3) first",
        ">3) second",
        ">>",
        ">> 7) deep",
        "> > 7) deep",
        "> 3) last",
        "",
        "> 3) new",
        "> 3) next",
      },
      lines = {
        "│ 3) first",
        "│ 4) second",
        "│ │ ",
        "│ │ 7) deep",
        "│ │ 8) deep",
        "│ 3) last",
        "",
        "│ 3) new",
        "│ 4) next",
      },
      rows = { 1, 2, 3, 4, 5, 6, 7, 8, 9 },
    },
    {
      name = "quotes in separate list items own separate counters",
      source = { "3) outer", "   > 7) child", "   > 7) child", "3) next", "   > 7) new", "   > 7) new", "3) last" },
      lines = {
        "3) outer",
        "   │ 7) child",
        "   │ 8) child",
        "4) next",
        "   │ 7) new",
        "   │ 8) new",
        "5) last",
      },
      rows = { 1, 2, 3, 4, 5, 6, 7 },
    },
    {
      name = "quoted blank lines remain in the same list",
      source = { ">> 3) first", ">>", ">> 3) next" },
      lines = { "│ │ 3) first", "│ │ ", "│ │ 4) next" },
      rows = { 1, 2, 3 },
    },
    {
      name = "nested comments do not supply list items",
      source = { "3) before", "   <!--", "   7) hidden", "   7) hidden", "   -->", "3) after" },
      lines = { "3) before", "4) after" },
      rows = { 1, 6 },
    },
    {
      name = "an unrelated fence ends the list without rewriting its literal items",
      source = { "3) before", "~~~text", "3) literal", "3) literal", "~~~", "3) after", "3) next" },
      lines = { "3) before", "3) literal", "3) literal", "3) after", "4) next" },
      rows = { 1, 3, 4, 6, 7 },
    },
    {
      name = "quoted fences keep literal items",
      source = { "> ~~~text", "> 3) literal", "> 3) literal", "> ~~~", "> 3) after", "> 3) next" },
      lines = { "│ 3) literal", "│ 3) literal", "│ 3) after", "│ 4) next" },
      rows = { 2, 3, 5, 6 },
    },
  }
  for _, case in ipairs(cases) do
    local original = vim.deepcopy(case.source)
    local builder = ContentBuilder.new()
    builder:render_document(case.source, { max_width = 1000, indent = "", text_scale = false })
    local content = builder:result()
    assert_eq(content.lines, case.lines, case.name .. ": displayed text")
    assert_eq(content.source_line_map, case.rows, case.name .. ": source rows")
    assert_eq(case.source, original, case.name .. ": source array unchanged")
  end
end)

test("ordered marker width changes preserve spans, code containers and source buffers", function()
  for _, delimiter in ipairs { ".", ")" } do
    local marker = "9" .. delimiter
    local input = {
      "[ref]: https://example.com/reference",
      "",
      marker .. " **bold** [link](https://example.com/direct)",
      marker .. " **bold** [link][ref]",
      "",
      "   ```text",
      "   3) literal",
      "   3) literal",
      "   ```",
      marker .. " last",
    }
    local source = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(source, 0, -1, false, input)
    local source_tick = vim.api.nvim_buf_get_changedtick(source)
    for _, width in ipairs { 1000, 10 } do
      local builder = ContentBuilder.new()
      builder:render_document(vim.api.nvim_buf_get_lines(source, 0, width == 1000 and -1 or 4, false), {
        max_width = width,
        indent = "",
        text_scale = false,
      })
      local content = builder:result()
      assert_eq(content.lines, width == 1000 and {
        "",
        marker .. " bold link",
        "10" .. delimiter .. " bold link",
        "",
        "   3) literal",
        "   3) literal",
        "11" .. delimiter .. " last",
      } or {
        "",
        marker .. " bold",
        "   link",
        "10" .. delimiter .. " bold",
        "    link",
      }, delimiter .. ": numbering and code text")
      assert_eq(
        content.source_line_map,
        width == 1000 and { 2, 3, 4, 5, 7, 8, 10 } or { 2, 3, 3, 4, 4 },
        delimiter .. ": source rows after definitions"
      )
      if width == 1000 then
        assert_eq(content.code_blocks[1].prefix_len, 3, delimiter .. ": original source marker width owns code")
        assert_eq(content.code_blocks[1].source_lines, { "3) literal", "3) literal" }, delimiter .. ": literal code")
      end
      local spans = { Special = {}, Bold = {} }
      for _, info in ipairs(content.highlights) do
        for _, hl in ipairs(info.groups) do
          if spans[hl.hl] then table.insert(spans[hl.hl], content.lines[info.line + 1]:sub(hl.col + 1, hl.end_col)) end
        end
      end
      assert_eq(
        spans.Special,
        { marker .. " ", "10" .. delimiter .. " ", width == 1000 and "11" .. delimiter .. " " or nil },
        "marker spans"
      )
      assert_eq(spans.Bold, { "bold", "bold" }, "Bold spans after marker growth")
      assert_eq(#content.link_metadata, 2, "direct and reference links")
      for i, link in ipairs(content.link_metadata) do
        assert_eq(content.lines[link.line + 1]:sub(link.col_start + 1, link.col_end), "link", "link label span")
        assert_eq(link.url, "https://example.com/" .. (i == 1 and "direct" or "reference"), "link destination")
      end
      local buffer = vim.api.nvim_create_buf(false, true)
      require("md-render.display_utils").apply_content_to_buffer(
        buffer,
        vim.api.nvim_create_namespace "ordered_list_test",
        content
      )
      assert_eq(vim.api.nvim_buf_get_lines(buffer, 0, -1, false), content.lines, "applied ordered list text")
      assert_eq(vim.api.nvim_buf_get_lines(source, 0, -1, false), input, "ordered list source buffer unchanged")
      assert_eq(vim.api.nvim_buf_get_changedtick(source), source_tick, "ordered list source buffer not modified")
      vim.api.nvim_buf_delete(buffer, { force = true })
    end
    vim.api.nvim_buf_delete(source, { force = true })
  end
end)

test("task boundaries preserve buffer text, spans, and source ownership", function()
  local input = {
    "- [x]done",
    "- [X]done",
    "- [ ]todo",
    "- [x] **bold** [link](https://example.com)",
    "  - [ ]\ttodo",
    "  - [X] done",
    "- [-] in progress",
    "- [x]**bold** [link](https://example.com)",
  }
  local source = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(source, 0, -1, false, input)
  local source_tick = vim.api.nvim_buf_get_changedtick(source)
  local builder = ContentBuilder.new()
  builder:render_document(vim.api.nvim_buf_get_lines(source, 0, -1, false), {
    max_width = 1000,
    indent = "",
    text_scale = false,
  })
  local content = builder:result()
  assert_eq(vim.list_slice(content.lines, 1, 3), { "• [x]done", "• [X]done", "• [ ]todo" }, "invalid task text")
  assert_eq(content.lines[8], "• [x]bold link", "invalid task keeps marker beside inline formatting")
  assert_eq(content.source_line_map, { 1, 2, 3, 4, 5, 6, 7, 8 }, "task source-line ownership")
  assert_eq(content.lines[5]:sub(1, 2), "  ", "nested unchecked task preserves indent")
  assert_eq(content.lines[6]:sub(1, 2), "  ", "nested checked task preserves indent")
  local styles, bold_lines = {}, {}
  for _, info in ipairs(content.highlights) do
    for _, hl in ipairs(info.groups) do
      styles[info.line + 1] = styles[info.line + 1] or hl.hl
      if hl.hl == "Bold" then
        table.insert(bold_lines, info.line + 1)
        assert_eq(content.lines[info.line + 1]:sub(hl.col + 1, hl.end_col), "bold", "task Bold span")
      end
    end
  end
  assert_eq(
    styles,
    { "Special", "Special", "Special", "DiagnosticOk", "Comment", "DiagnosticOk", "DiagnosticWarn", "Special" },
    "task and ordinary-list styles"
  )
  assert_eq(bold_lines, { 4, 8 }, "valid and invalid tasks retain Bold")
  assert_eq(#content.link_metadata, 2, "valid and invalid tasks retain links")
  for _, link in ipairs(content.link_metadata) do
    assert_eq(content.lines[link.line + 1]:sub(link.col_start + 1, link.col_end), "link", "task link label span")
    assert_eq(link.url, "https://example.com", "task link destination")
  end
  local buffer = vim.api.nvim_create_buf(false, true)
  local ok, err = pcall(
    require("md-render.display_utils").apply_content_to_buffer,
    buffer,
    vim.api.nvim_create_namespace "task_marker_test",
    content
  )
  assert_eq(ok, true, "task buffer application: " .. tostring(err))
  assert_eq(vim.api.nvim_buf_get_lines(buffer, 0, -1, false), content.lines, "applied task buffer text")
  assert_eq(vim.api.nvim_buf_get_lines(source, 0, -1, false), input, "task source buffer unchanged")
  assert_eq(vim.api.nvim_buf_get_changedtick(source), source_tick, "task source buffer not modified")
  vim.api.nvim_buf_delete(buffer, { force = true })
  vim.api.nvim_buf_delete(source, { force = true })
end)

test("loose list: blank lines between same-type items are collapsed", function()
  local lines = render_doc {
    "- item 1",
    "",
    "- item 2",
    "",
    "- item 3",
  }
  -- Should have 3 lines, no blank lines
  local blank_count = 0
  for _, l in ipairs(lines) do
    if l:match "^%s*$" then blank_count = blank_count + 1 end
  end
  assert_eq(blank_count, 0, "loose same-type: blank lines should be collapsed")
  assert_eq(#lines, 3, "loose same-type: should have 3 lines")
end)

test("loose list: blank lines between different marker types are kept (ul vs ol)", function()
  local lines = render_doc {
    "- item 1",
    "",
    "1. item 2",
  }
  local blank_count = 0
  for _, l in ipairs(lines) do
    if l:match "^%s*$" then blank_count = blank_count + 1 end
  end
  assert_eq(blank_count, 1, "ul vs ol: blank line should be kept")
end)

test("loose list: blank lines between different bullet chars are kept (- vs *)", function()
  local lines = render_doc {
    "- item 1",
    "",
    "* item 2",
  }
  local blank_count = 0
  for _, l in ipairs(lines) do
    if l:match "^%s*$" then blank_count = blank_count + 1 end
  end
  assert_eq(blank_count, 1, "dash vs asterisk: blank line should be kept")
end)

test("loose list: blank lines between different ordered delimiters are kept (. vs ))", function()
  local lines = render_doc {
    "1. item 1",
    "",
    "1) item 2",
  }
  local blank_count = 0
  for _, l in ipairs(lines) do
    if l:match "^%s*$" then blank_count = blank_count + 1 end
  end
  assert_eq(blank_count, 1, "dot vs paren: blank line should be kept")
end)

test("loose list with checkboxes: blank lines collapsed", function()
  local lines = render_doc {
    "- [ ] todo 1",
    "",
    "- [x] done 1",
    "",
    "- [-] partial 1",
  }
  local blank_count = 0
  for _, l in ipairs(lines) do
    if l:match "^%s*$" then blank_count = blank_count + 1 end
  end
  assert_eq(blank_count, 0, "checkbox loose list: blank lines should be collapsed")
  assert_eq(#lines, 3, "checkbox loose list: should have 3 lines")
end)

test("tight list: no change", function()
  local lines = render_doc {
    "- item 1",
    "- item 2",
    "- item 3",
  }
  assert_eq(#lines, 3, "tight list: should have 3 lines")
end)

-- render_document <details>/<summary> tests
local function render_doc_full(input_lines, opts)
  local builder = ContentBuilder.new()
  builder:render_document(input_lines, opts or { max_width = 80, indent = "" })
  return builder.lines, builder.callout_folds
end

test("details: collapsed by default (no open attribute)", function()
  local lines, folds = render_doc_full {
    "<details>",
    "<summary>Title</summary>",
    "",
    "Body content",
    "",
    "</details>",
  }
  -- Should show only the summary header, body is hidden
  assert_eq(#lines, 1, "collapsed details: should have 1 line (header only)")
  assert_eq(#folds, 1, "collapsed details: should have 1 fold entry")
  assert_eq(folds[1].collapsed, true, "collapsed details: fold should be collapsed")
  -- Header should contain the title
  local header = lines[1]
  assert_eq(header:match "Title" ~= nil, true, "collapsed details: header should contain title")
end)

test("details open: expanded by default with │ prefix", function()
  local lines, folds = render_doc_full {
    "<details open>",
    "<summary>Title</summary>",
    "",
    "Body content",
    "",
    "</details>",
  }
  -- Should show header + blank + body content
  assert_eq(#folds, 1, "open details: should have 1 fold entry")
  assert_eq(folds[1].collapsed, false, "open details: fold should be expanded")
  -- Body should be visible with │ prefix
  local has_body = false
  for _, l in ipairs(lines) do
    if l:match "│" and l:match "Body content" then has_body = true end
  end
  assert_eq(has_body, true, "open details: body should have │ prefix")
  -- Header should NOT have │ prefix
  local header = lines[1]
  assert_eq(header:match "^│" == nil, true, "open details: header should not have │ prefix")
end)

test("details: fold_state overrides default", function()
  local lines = render_doc_full({
    "<details>",
    "<summary>Title</summary>",
    "",
    "Body content",
    "",
    "</details>",
  }, { max_width = 80, indent = "", fold_state = { [1] = false } })
  -- fold_state says src_idx 1 (the <details> line) is NOT collapsed
  local has_body = false
  for _, l in ipairs(lines) do
    if l:match "Body content" then has_body = true end
  end
  assert_eq(has_body, true, "fold_state override: body should be visible")
end)

test("details: no summary tag renders default 'Details' label", function()
  local lines = render_doc_full {
    "<details open>",
    "Body without summary",
    "</details>",
  }
  local has_details_label = false
  for _, l in ipairs(lines) do
    if l:match "Details" then has_details_label = true end
  end
  assert_eq(has_details_label, true, "no summary: should use default 'Details' label")
end)

test("details: inline summary on details tag", function()
  local lines, folds = render_doc_full {
    "<details><summary>Inline Title</summary>",
    "",
    "Body",
    "",
    "</details>",
  }
  assert_eq(#folds, 1, "inline summary: should have 1 fold")
  assert_eq(lines[1]:match "Inline Title" ~= nil, true, "inline summary: header should contain title")
end)

test("details: nested details depth tracking", function()
  local lines = render_doc_full {
    "<details>",
    "<summary>Outer</summary>",
    "Outer body",
    "</details>",
  }
  -- Collapsed: only header visible
  assert_eq(#lines, 1, "nested: outer collapsed should have 1 line")
end)

-- HTML inline tag tests

test("html: <b> renders as Bold", function()
  local text, highlights = render "<b>bold text</b>"
  assert_eq(text, "bold text", "html b: text should have tags stripped")
  local has_bold = false
  for _, hl in ipairs(highlights) do
    if hl.hl == "Bold" then has_bold = true end
  end
  assert_eq(has_bold, true, "html b: should have Bold highlight")
end)

test("html: <strong> renders as Bold", function()
  local text, highlights = render "<strong>bold</strong>"
  assert_eq(text, "bold", "html strong: tags should be stripped")
  assert_eq(highlights[1].hl, "Bold", "html strong: should be Bold")
end)

test("html: <i> renders as Italic", function()
  local text, highlights = render "<i>italic</i>"
  assert_eq(text, "italic", "html i: tags should be stripped")
  assert_eq(highlights[1].hl, "Italic", "html i: should be Italic")
end)

test("html: <em> renders as Italic", function()
  local text, highlights = render "<em>emphasis</em>"
  assert_eq(text, "emphasis", "html em: tags should be stripped")
  assert_eq(highlights[1].hl, "Italic", "html em: should be Italic")
end)

test("html: <code> renders as MdRenderInlineCode", function()
  local text, highlights = render "<code>code</code>"
  assert_eq(text, "code", "html code: tags should be stripped")
  assert_eq(highlights[1].hl, "MdRenderInlineCode", "html code: should be MdRenderInlineCode")
end)

test("html: <s> renders as strikethrough", function()
  local text, highlights = render "<s>deleted</s>"
  assert_eq(text, "deleted", "html s: tags should be stripped")
  assert_eq(highlights[1].hl, "DiagnosticDeprecated", "html s: should be DiagnosticDeprecated")
end)

test("html: <del> renders as strikethrough", function()
  local text, highlights = render "<del>removed</del>"
  assert_eq(text, "removed", "html del: tags should be stripped")
  assert_eq(highlights[1].hl, "DiagnosticDeprecated", "html del: should be DiagnosticDeprecated")
end)

test("html: <u> renders as Underlined", function()
  local text, highlights = render "<u>underline</u>"
  assert_eq(text, "underline", "html u: tags should be stripped")
  assert_eq(highlights[1].hl, "Underlined", "html u: should be Underlined")
end)

test("html: <mark> renders as MdRenderHighlight", function()
  local text, highlights = render "<mark>highlighted</mark>"
  assert_eq(text, "highlighted", "html mark: tags should be stripped")
  assert_eq(highlights[1].hl, "MdRenderHighlight", "html mark: should be MdRenderHighlight")
end)

test("html: <kbd> renders as Special", function()
  local text, highlights = render "<kbd>Ctrl+C</kbd>"
  assert_eq(text, "Ctrl+C", "html kbd: tags should be stripped")
  assert_eq(highlights[1].hl, "Special", "html kbd: should be Special")
end)

test("html: <sub> strips tags without highlight", function()
  local text, highlights = render "<sub>subscript</sub>"
  assert_eq(text, "subscript", "html sub: tags should be stripped")
  assert_eq(#highlights, 0, "html sub: should have no highlights")
end)

test("html: <sup> strips tags without highlight", function()
  local text, highlights = render "<sup>superscript</sup>"
  assert_eq(text, "superscript", "html sup: tags should be stripped")
  assert_eq(#highlights, 0, "html sup: should have no highlights")
end)

test("html: <a href> renders as link", function()
  local text, highlights, _ = render '<a href="https://example.com">click here</a>'
  assert_eq(text, "click here", "html a: tags should be stripped")
  assert_eq(highlights[1].hl, "MdRenderLink", "html a: should use the link style")
end)

test("html: <a href> produces link metadata", function()
  local Markdown = require "md-render.markdown"
  local text, _, links = Markdown.render '<a href="https://example.com">link text</a>'
  assert_eq(text, "link text", "html a link: text")
  assert_eq(#links, 1, "html a link: should have 1 link")
  assert_eq(links[1].url, "https://example.com", "html a link: url should match")
end)

test("html: <img> renders as image display", function()
  local Markdown = require "md-render.markdown"
  local text, highlights, links = Markdown.render '<img src="photo.png" alt="My Photo">'
  assert(text:find "My Photo", "html img: should contain alt text")
  assert(text:find "My Photo", "html img: should contain image display text")
  assert_eq(#links, 1, "html img: should have 1 link")
  assert_eq(links[1].url, "photo.png", "html img: link url should be src")
end)

test("html: <img> without alt shows filename", function()
  local Markdown = require "md-render.markdown"
  local text = Markdown.render '<img src="/path/to/image.jpg">'
  assert(text:find "image.jpg", "html img no alt: should show filename")
end)

test("html: unknown tags are kept with Comment highlight", function()
  local text, highlights = render "<div>content</div>"
  assert_eq(text, "<div>content</div>", "html unknown: tags should be kept")
  local found_open = false
  local found_close = false
  for _, h in ipairs(highlights) do
    if h.hl == "Comment" and text:sub(h.col + 1, h.end_col) == "<div>" then found_open = true end
    if h.hl == "Comment" and text:sub(h.col + 1, h.end_col) == "</div>" then found_close = true end
  end
  assert_eq(found_open, true, "html unknown: <div> should have Comment highlight")
  assert_eq(found_close, true, "html unknown: </div> should have Comment highlight")
end)

test("html: self-closing unknown tags are kept with Comment highlight", function()
  local text, highlights = render "before<br/>after"
  assert_eq(text, "before<br/>after", "html br: tag should be kept")
  local found = false
  for _, h in ipairs(highlights) do
    if h.hl == "Comment" and text:sub(h.col + 1, h.end_col) == "<br/>" then found = true end
  end
  assert_eq(found, true, "html br: should have Comment highlight")
end)

test("html: inline comments are stripped", function()
  local text = render "before<!-- comment -->after"
  assert_eq(text, "beforeafter", "html comment: inline comment should be removed")
end)

test("html: standalone comment line is stripped", function()
  local text = render "<!-- this is a comment -->"
  assert_eq(text, "", "html comment: standalone comment should be removed")
end)

test("html: tags inside backticks are preserved", function()
  local text = render "`<b>not bold</b>`"
  assert(text:find "<b>", "html in backtick: <b> should be preserved")
end)

test("html: mixed markdown and html", function()
  local text, highlights = render "**bold** and <i>italic</i>"
  assert_eq(text, "bold and italic", "mixed: markers and tags stripped")
  local has_bold, has_italic = false, false
  for _, hl in ipairs(highlights) do
    if hl.hl == "Bold" then has_bold = true end
    if hl.hl == "Italic" then has_italic = true end
  end
  assert_eq(has_bold, true, "mixed: should have Bold")
  assert_eq(has_italic, true, "mixed: should have Italic")
end)

test("html: <strike> renders as strikethrough", function()
  local text, highlights = render "<strike>old</strike>"
  assert_eq(text, "old", "html strike: tags should be stripped")
  assert_eq(highlights[1].hl, "DiagnosticDeprecated", "html strike: should be DiagnosticDeprecated")
end)

-- render_document HTML block-level tests

test("html: <h1> renders as heading", function()
  local lines = render_doc { "<h1>Title</h1>" }
  assert_eq(#lines, 2, "html h1: includes its separator")
  assert(lines[1]:find "Title", "html h1: should contain title text")
end)

test("html: <h3> renders as heading level 3", function()
  local lines = render_doc { "<h3>Section</h3>" }
  assert(lines[1]:find "Section", "html h3: should contain section text")
end)

test("html: <hr> renders as horizontal rule", function()
  local lines = render_doc {
    "above",
    "<hr>",
    "below",
  }
  local has_rule = false
  for _, l in ipairs(lines) do
    if l:match "─" then has_rule = true end
  end
  assert_eq(has_rule, true, "html hr: should have horizontal rule")
  assert_eq(#lines, 5, "html hr: should have 5 lines (text + blank + rule + blank + text)")
end)

test("html: <hr/> self-closing renders as rule", function()
  local lines = render_doc {
    "above",
    "<hr/>",
    "below",
  }
  local has_rule = false
  for _, l in ipairs(lines) do
    if l:match "─" then has_rule = true end
  end
  assert_eq(has_rule, true, "html hr/: should have horizontal rule")
end)

-- HTML inside <details> tests

test("details: inline HTML tags work in body", function()
  local lines = render_doc_full {
    "<details open>",
    "<summary>Info</summary>",
    "",
    "<b>bold text</b> inside details",
    "",
    "</details>",
  }
  local has_body = false
  for _, l in ipairs(lines) do
    if l:match "bold text" and l:match "│" then has_body = true end
  end
  assert_eq(has_body, true, "details inline html: body with <b> should have │ prefix")
end)

test("details: <h3> works in body", function()
  local lines = render_doc_full {
    "<details open>",
    "<summary>Heading test</summary>",
    "",
    "<h3>Sub Section</h3>",
    "",
    "</details>",
  }
  local has_heading = false
  for _, l in ipairs(lines) do
    if l:match "Sub Section" and l:match "│" then has_heading = true end
  end
  assert_eq(has_heading, true, "details h3: heading should have │ prefix")
end)

test("details: <hr> works in body with │ prefix", function()
  local lines = render_doc_full {
    "<details open>",
    "<summary>Rule test</summary>",
    "",
    "<hr>",
    "",
    "</details>",
  }
  local has_rule_with_prefix = false
  for _, l in ipairs(lines) do
    if l:match "─" and l:match "│" then has_rule_with_prefix = true end
  end
  assert_eq(has_rule_with_prefix, true, "details hr: rule should have │ prefix")
end)

test("details: <a> link works in body", function()
  local builder = ContentBuilder.new()
  builder:render_document({
    "<details open>",
    "<summary>Links</summary>",
    "",
    '<a href="https://example.com">click</a>',
    "",
    "</details>",
  }, { max_width = 80, indent = "" })
  local has_link = false
  for _, l in ipairs(builder.lines) do
    if l:match "click" and l:match "│" then has_link = true end
  end
  assert_eq(has_link, true, "details a: link text should have │ prefix")
  local has_link_meta = false
  for _, link in ipairs(builder.link_metadata) do
    if link.url == "https://example.com" then has_link_meta = true end
  end
  assert_eq(has_link_meta, true, "details a: should have link metadata")
end)

-- Nested HTML tag tests

test("html nested: <b><i>text</i></b>", function()
  local text, highlights = render "<b><i>text</i></b>"
  assert_eq(text, "text", "nested bi: tags should be stripped")
  local has_bold, has_italic = false, false
  for _, hl in ipairs(highlights) do
    if hl.hl == "Bold" then has_bold = true end
    if hl.hl == "Italic" then has_italic = true end
  end
  assert_eq(has_bold, true, "nested bi: should have Bold")
  assert_eq(has_italic, true, "nested bi: should have Italic")
end)

test("html nested: <a><b>text</b></a>", function()
  local Markdown = require "md-render.markdown"
  local text, highlights, links = Markdown.render '<a href="https://example.com"><b>link</b></a>'
  assert_eq(text, "link", "nested a-b: tags should be stripped")
  local has_bold, has_link_style = false, false
  for _, hl in ipairs(highlights) do
    if hl.hl == "Bold" then has_bold = true end
    if hl.hl == "MdRenderLink" then has_link_style = true end
  end
  assert_eq(has_bold, true, "nested a-b: should have Bold")
  assert_eq(has_link_style, true, "nested a-b: should have MdRenderLink")
  assert_eq(#links, 1, "nested a-b: should have 1 link")
  assert_eq(links[1].url, "https://example.com", "nested a-b: url should match")
end)

test("html nested: highlight positions are correct", function()
  local text, highlights = render "before <b><i>inner</i></b> after"
  assert_eq(text, "before inner after", "nested pos: text correct")
  for _, hl in ipairs(highlights) do
    if hl.hl == "Bold" then
      assert_eq(hl.col, 7, "nested pos: Bold start")
      assert_eq(hl.end_col, 12, "nested pos: Bold end")
    end
    if hl.hl == "Italic" then
      assert_eq(hl.col, 7, "nested pos: Italic start")
      assert_eq(hl.end_col, 12, "nested pos: Italic end")
    end
  end
end)

-- Multi-line HTML tag tests

test("html multiline: inline <b> spanning lines", function()
  local lines = render_doc { "<b>bold", "text</b>" }
  -- Should be joined into one line with bold
  local found = false
  for _, l in ipairs(lines) do
    if l:match "bold text" then found = true end
  end
  assert_eq(found, true, "multiline b: should join lines with space")
end)

test("html multiline: block <div> strips wrapper and renders content", function()
  local lines = render_doc {
    "<div>",
    "line one",
    "line two",
    "</div>",
  }
  local has_content = false
  for _, l in ipairs(lines) do
    if l:match "line one" or l:match "line two" then has_content = true end
  end
  assert_eq(has_content, true, "multiline div: inner content should be rendered")
  -- <div> wrapper tags should be stripped (not shown)
  local has_div = false
  for _, l in ipairs(lines) do
    if l:match "<div>" then has_div = true end
  end
  assert_eq(has_div, false, "multiline div: <div> tags should be stripped")
end)

test("html multiline: nested same-type block", function()
  local lines = render_doc {
    "<div>",
    "<div>inner</div>",
    "</div>",
  }
  local has_inner = false
  for _, l in ipairs(lines) do
    if l:match "inner" then has_inner = true end
  end
  assert_eq(has_inner, true, "nested div: inner content should show")
end)

test("html multiline: <p> joins content", function()
  local lines = render_doc {
    "<p>",
    "Paragraph content here.",
    "</p>",
  }
  local found = false
  for _, l in ipairs(lines) do
    if l:match "Paragraph content" then found = true end
  end
  assert_eq(found, true, "multiline p: content should show")
end)

test("html multiline: <h1> with img and links (neovim-style)", function()
  local builder = ContentBuilder.new()
  builder:render_document({
    '<h1 align="center">',
    '  <img src="https://example.com/logo.png" alt="Neovim">',
    '  <a href="https://neovim.io/doc/">Documentation</a> |',
    '  <a href="https://example.com/chat">Chat</a>',
    "</h1>",
  }, { max_width = 80, indent = "" })
  -- Image is split out from heading: image line(s) + heading line with links
  local all_text = table.concat(builder.lines, "\n")
  assert(all_text:find "Neovim", "h1 multiline: should contain Neovim (from img alt)")
  assert(all_text:find "Documentation", "h1 multiline: should contain Documentation")
  assert(all_text:find "Chat", "h1 multiline: should contain Chat")
  -- Should have heading highlight
  local has_h1 = false
  for _, hl in ipairs(builder.highlights) do
    for _, g in ipairs(hl.groups) do
      if g.hl == "MdRenderH1" then has_h1 = true end
    end
  end
  assert_eq(has_h1, true, "h1 multiline: should have MdRenderH1 highlight")
end)

test("html multiline: inline <b> has Bold highlight after join", function()
  local builder = ContentBuilder.new()
  builder:render_document({
    "<b>bold",
    "text</b>",
  }, { max_width = 80, indent = "" })
  local has_bold = false
  for _, hl in ipairs(builder.highlights) do
    for _, g in ipairs(hl.groups) do
      if g.hl == "Bold" then has_bold = true end
    end
  end
  assert_eq(has_bold, true, "multiline b highlight: should have Bold")
end)

test("html multiline: code block inside block element not broken", function()
  local lines = render_doc {
    "<div>",
    "```python",
    "print('hello')",
    "```",
    "</div>",
  }
  local has_print = false
  for _, l in ipairs(lines) do
    if l:match "print" then has_print = true end
  end
  assert_eq(has_print, true, "div+code: code content should render")
end)

test("html multiline: tags inside code blocks not preprocessed", function()
  local lines = render_doc {
    "```",
    "<div>",
    "should stay",
    "</div>",
    "```",
  }
  local has_div = false
  for _, l in ipairs(lines) do
    if l:match "<div>" then has_div = true end
  end
  assert_eq(has_div, true, "code block div: <div> should be preserved")
end)

test("html multiline: <div> with attributes", function()
  local lines = render_doc {
    '<div class="note" id="foo">',
    "styled content",
    "</div>",
  }
  local found = false
  for _, l in ipairs(lines) do
    if l:match "styled content" then found = true end
  end
  assert_eq(found, true, "div attrs: content should show")
  -- Tags are now kept with Comment highlight, not stripped
end)

test("html multiline: unclosed tag outputs lines as-is", function()
  local lines = render_doc {
    "<b>unclosed",
    "still here",
  }
  assert_eq(#lines >= 1, true, "unclosed: should output something")
end)

test("html multiline: <div> content on opening tag line", function()
  local lines = render_doc {
    "<div>first line content",
    "second line",
    "</div>",
  }
  local has_first, has_second = false, false
  for _, l in ipairs(lines) do
    if l:match "first line content" then has_first = true end
    if l:match "second line" then has_second = true end
  end
  assert_eq(has_first, true, "div inline open: first line content")
  assert_eq(has_second, true, "div inline open: second line content")
end)

test("html block comment: single-line comment is skipped", function()
  local lines = render_doc {
    "before",
    "<!-- this is a comment -->",
    "after",
  }
  for _, l in ipairs(lines) do
    assert_eq(l:match "comment", nil, "html block comment: should not show comment")
  end
  local has_before, has_after = false, false
  for _, l in ipairs(lines) do
    if l:match "before" then has_before = true end
    if l:match "after" then has_after = true end
  end
  assert_eq(has_before, true, "html block comment: before should show")
  assert_eq(has_after, true, "html block comment: after should show")
end)

test("html block comment: multi-line comment is skipped", function()
  local lines = render_doc {
    "before",
    "<!-- multi",
    "line comment",
    "-->",
    "after",
  }
  for _, l in ipairs(lines) do
    assert_eq(l:match "multi", nil, "html multi comment: should not show first line")
    assert_eq(l:match "line comment", nil, "html multi comment: should not show middle")
  end
  local has_before, has_after = false, false
  for _, l in ipairs(lines) do
    if l:match "before" then has_before = true end
    if l:match "after" then has_after = true end
  end
  assert_eq(has_before, true, "html multi comment: before should show")
  assert_eq(has_after, true, "html multi comment: after should show")
end)

test("link with inline code: underline covers full text", function()
  local Markdown = require "md-render.markdown"
  local text, highlights, links = Markdown.render "[`async.wrap`](#31-asyncwrap)"
  assert_eq(text, "async.wrap", "code-in-link: text should strip backticks and link syntax")
  -- Find Underlined highlight
  local underline
  for _, hl in ipairs(highlights) do
    if hl.hl == "Underlined" then underline = hl end
  end
  assert_eq(underline ~= nil, true, "code-in-link: should have Underlined highlight")
  if underline then
    assert_eq(underline.col, 0, "code-in-link: underline col should be 0")
    assert_eq(underline.end_col, #text, "code-in-link: underline end_col should cover full text")
  end
  -- Link should also cover full text
  assert_eq(#links, 1, "code-in-link: should have 1 link")
  if #links >= 1 then
    assert_eq(links[1].col_start, 0, "code-in-link: link col_start should be 0")
    assert_eq(links[1].col_end, #text, "code-in-link: link col_end should cover full text")
  end
end)

test("reference link with inline code: underline covers full text", function()
  local Markdown = require "md-render.markdown"
  local ref_links = { ["vim.system"] = "https://neovim.io/doc/user/lua.html#vim.system()" }
  local text, highlights, links = Markdown.render("[`vim.system`][vim.system]", nil, nil, ref_links)
  assert_eq(text, "vim.system", "ref-code-in-link: text should strip backticks and link syntax")
  local underline
  for _, hl in ipairs(highlights) do
    if hl.hl == "MdRenderLink" then underline = hl end
  end
  assert_eq(underline ~= nil, true, "ref-code-in-link: should have MdRenderLink highlight")
  if underline then
    assert_eq(underline.col, 0, "ref-code-in-link: underline col should be 0")
    assert_eq(underline.end_col, #text, "ref-code-in-link: underline end_col should cover full text")
  end
end)

test("multiple code spans with link: underline position correct", function()
  local Markdown = require "md-render.markdown"
  local input = "`sleep` text [`:cmd`](https://example.com) text `0` text [`target.func`](#section) end"
  local text, highlights, links = Markdown.render(input)
  -- Find the Underlined highlight for target.func
  local target_hl
  for _, hl in ipairs(highlights) do
    if hl.hl == "Underlined" then
      local covered = text:sub(hl.col + 1, hl.end_col)
      if covered:find "target" then target_hl = hl end
    end
  end
  assert_eq(target_hl ~= nil, true, "multi-code-link: should have Underlined for target.func")
  if target_hl then
    local covered = text:sub(target_hl.col + 1, target_hl.end_col)
    assert_eq(covered, "target.func", "multi-code-link: underline should cover exactly target.func")
  end
end)

-- Fenced code blocks inside plain blockquotes
local function render_doc_full_cb(input_lines, opts)
  local builder = ContentBuilder.new()
  builder:render_document(input_lines, opts or { max_width = 80, indent = "" })
  return builder.lines, builder.highlights, builder.code_blocks
end

test("blockquote code fence: fence lines are not rendered as text", function()
  local lines = render_doc_full_cb {
    "> hoge",
    "> ```sh",
    "> echo $FOO",
    "> ```",
    "> fuga",
  }
  assert_eq(#lines, 3, "bq code fence: only hoge/code/fuga lines rendered")
  assert_eq(lines[1], "│ hoge", "bq code fence: first quote line")
  assert_eq(lines[2], "│ echo $FOO", "bq code fence: code line keeps │ prefix, no backticks")
  assert_eq(lines[3], "│ fuga", "bq code fence: last quote line")
  for _, l in ipairs(lines) do
    assert_eq(l:find "```" == nil, true, "bq code fence: no literal backtick fence in output")
  end
end)

test("blockquote code fence: registers a code block for syntax highlighting", function()
  local _, _, code_blocks = render_doc_full_cb {
    "> ```sh",
    "> echo $FOO",
    "> ```",
  }
  assert_eq(#code_blocks, 1, "bq code fence: one code block registered")
  assert_eq(code_blocks[1].language, "sh", "bq code fence: language detected")
  assert_eq(code_blocks[1].source_lines[1], "echo $FOO", "bq code fence: source line captured")
end)

test("blockquote code fence: code content gets String highlight, prefix FloatBorder", function()
  local _, highlights = render_doc_full_cb {
    "> ```sh",
    "> echo $FOO",
    "> ```",
  }
  -- Only the code line is rendered (line index 0), fences consumed
  local groups
  for _, h in ipairs(highlights) do
    if h.line == 0 then groups = h.groups end
  end
  assert_eq(groups ~= nil, true, "bq code fence: highlight groups present for code line")
  if groups then
    local has_border, has_string = false, false
    for _, g in ipairs(groups) do
      if g.hl == "FloatBorder" then has_border = true end
      if g.hl == "String" then has_string = true end
      -- must not be styled as an alert/callout
      assert_eq(g.hl:find "MdRenderAlert" == nil, true, "bq code fence: no alert styling")
    end
    assert_eq(has_border, true, "bq code fence: │ prefix is FloatBorder")
    assert_eq(has_string, true, "bq code fence: code content is String")
  end
end)

-- Print summary
print(string.format("\n%d passed, %d failed", pass_count, fail_count))
if fail_count > 0 then os.exit(1) end
