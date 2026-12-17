-- Native rich headings must retain their Markdown bytes, styles and links.
package.path = vim.fn.getcwd() .. "/lua/?.lua;" .. vim.fn.getcwd() .. "/lua/?/init.lua;" .. package.path
-- Neovim keeps the spelling from first registration, even after a theme reset.
vim.api.nvim_set_hl(0, "mdrenderh1", { bold = true })
local size = require "md-render.text_size"
local preview = require "md-render.preview"
vim.o.termguicolors = true
size.setup { backend = "auto" }
size.supports = function()
  return true
end
require("md-render.image").png_status = function()
  return { supported = false, reason = "image headings are not supported through tmux" }
end
local fixture = {
  "Body",
  "",
  "# **共同文字** Heading",
  "",
  "## [FIRST](#first) [SECOND](#second)",
  "",
  "### `:Telescope md_render` 擴充功能",
  "",
  "#### *文字 italic* and **bold**",
  "",
  "##### ~~移除文字~~ and [外部連結](https://example.com)",
  "",
  "###### `共同`**文字***測試*[連結](#first) ordinary text",
  "",
  "## First",
  "",
  "## Second",
}
for _, width in ipairs { 32, 52, 80 } do
  local out = preview.build_content(fixture, { max_width = width, indent = "" })
  assert(out.heading_backend == "native" and not out.heading_fallback, "rich content must not downgrade the document")
  local levels, urls = {}, {}
  for _, p in ipairs(out.text_placements) do
    levels[p.hl] = true
    assert(p.width <= width, "style boundaries must be included in wrapping: " .. p.text)
    local text = {}
    for _, run in ipairs(p.runs) do
      text[#text + 1] = run.text
      if run.url then urls[run.url] = (urls[run.url] or "") .. run.text end
      assert(p.text:sub(run.byte + 1, run.byte + #run.text) == run.text, "run byte offsets survive wrapping")
    end
    assert(table.concat(text) == p.text, "run splitting must preserve every byte")
    assert(out.lines[p.line + 1]:sub(p.col + 1) == p.text, "the buffer retains the same searchable text")
  end
  for level = 1, 6 do
    assert(levels["MdRenderH" .. level], "missing heading level " .. level)
  end
  assert(urls["#first"] == "FIRST連結" and urls["#second"] == "SECOND", "adjacent destinations must remain distinct")
  assert(urls["https://example.com"] == "外部連結", "external link survives wrapping")
end
local readme = preview.build_content(vim.fn.readfile "README.zh-TW.md", { max_width = 80, indent = "  " })
assert(readme.heading_backend == "native" and not readme.heading_fallback, "the real README stays native")
assert(size.status(readme):find("auto -> native", 1, true), "status reports the usable native backend")

-- OSC 66 drops controls instead of drawing Neovim's tab/control feedback.
-- Test after Markdown decoding, and preserve every source and rendered byte.
for _, case in ipairs {
  { "### `a\tb` X", "### a\tb X" },
  { "### before [a\tb](#destination) after", "### before a\tb after" },
  { "### before [a&#9;b](#destination) after", "### before a\tb after" },
  { "### a&#x7F;b", "### a\127b" },
} do
  local source = { "Body", "", "# Ordinary", "", case[1], "", "## Destination" }
  local original = vim.deepcopy(source)
  local out = preview.build_content(source, { max_width = 80, indent = "" })
  assert(out.heading_backend == "plain" and #out.text_placements == 0, "controls must not enter native runs")
  assert(
    out.heading_fallback == "native heading text contains control characters",
    "fallback explains the actual limit"
  )
  assert(size.status(out):find(out.heading_fallback, 1, true), "status reports the control-character fallback")
  assert(vim.list_contains(out.lines, case[2]), "plain fallback must retain control bytes")
  assert(vim.list_contains(out.lines, "# Ordinary"), "fallback preserves the whole document's hierarchy")
  assert(vim.deep_equal(source, original), "heading fallback must not alter the source")
end

-- Exercise emitted styles, not only layout metadata. Changing an inline group
-- must invalidate its SGR cache without rebuilding or losing the heading style.
vim.o.columns, vim.o.lines = 140, 55
vim.wo.cursorline = false
vim.cmd "nohlsearch"
for level = 1, 6 do
  vim.api.nvim_set_hl(0, "MdRenderH" .. level, { fg = 0x112233, bold = true })
end
vim.api.nvim_set_hl(0, "MdRenderInlineCode", { fg = 0x445566, bg = 0x101010 })
vim.api.nvim_set_hl(0, "MdRenderLink", { fg = 0x778899, underline = true })
local content = preview.build_content({
  "Body",
  "",
  "### `code` [外部](https://example.com) [TAB](https://example.com/a&#9;b) [DEL](https://example.com/a&#x7F;b)",
}, { max_width = 100, indent = "" })
local buf = vim.api.nvim_get_current_buf()
vim.api.nvim_buf_set_lines(buf, 0, -1, false, content.lines)
local writes = {}
vim.api.nvim_ui_send = function(bytes)
  writes[#writes + 1] = bytes
end
local state = size.attach(vim.api.nvim_get_current_win(), content)
size.paint(state)
local output = table.concat(writes)
assert(output:find("38;2;68;85;102", 1, true), "code foreground must be painted")
assert(output:find("38;2;119;136;153", 1, true), "link foreground must be painted")
assert(output:find("\27[4m", 1, true), "link underline must be painted")
assert(output:find("\27]8;;https://example.com\27\\", 1, true), "terminal links cover the scaled text")
assert(output:find("\27]8;;https://example.com/a%09b\27\\", 1, true), "URL tabs must be encoded, not deleted")
assert(output:find("\27]8;;https://example.com/a%7Fb\27\\", 1, true), "URL DEL must be encoded, not deleted")
vim.api.nvim_set_hl(0, "MdRenderInlineCode", { fg = 0xabcdef })
writes = {}
size.paint(state)
assert(table.concat(writes):find("38;2;171;205;239", 1, true), "inline color changes take effect immediately")
size.detach(state)

-- Containers add full-line highlights after the inline runs have been split.
vim.api.nvim_set_hl(0, "MdRenderAlertNoteBg", { bg = 0x225577 })
vim.api.nvim_set_hl(0, "MdRenderDetailsBg", { bg = 0x345678 })
vim.api.nvim_set_hl(0, "MdRenderLinkAnchor", { fg = 0x778899 })
local nested = preview.build_content({
  "> [!NOTE]",
  "> # A [link](#a)",
  "",
  "<details open>",
  "<summary>More</summary>",
  "",
  "> [!NOTE]",
  "> # B [link](#b)",
  "",
  "</details>",
}, { max_width = 80, indent = "  " })
vim.api.nvim_buf_set_lines(buf, 0, -1, false, nested.lines)
state = size.attach(vim.api.nvim_get_current_win(), nested)
size.paint(state)
assert(#state.drawn == 2, "callout headings stay enlarged inside and outside details")
for index, bg in ipairs { "48;2;34;85;119", "48;2;52;86;120" } do
  local drawn = state.drawn[index]
  assert(drawn.sgr:find(bg, 1, true), "the outermost container supplies the heading background")
  for _, style in ipairs(drawn.styles) do
    assert(style:find(bg, 1, true), "each inline run carries the same container background")
  end
  assert(drawn.styles[#drawn.styles]:find("38;2;119;136;153", 1, true), "the link keeps its foreground")
end
size.detach(state)

-- A marked link must keep the same colors in the buffer and in OSC 66,
-- regardless of which syntax the Markdown parser processes first.
vim.api.nvim_set_hl(0, "Normal", { fg = 0x112233, bg = 0xffffff })
vim.api.nvim_set_hl(0, "MdRenderH1", { bold = true })
vim.api.nvim_set_hl(0, "MdRenderAlertNoteBg", { fg = 0xffffff, bg = 0x112233 })
vim.api.nvim_set_hl(0, "MdRenderDetailsBg", { bg = 0xffffff })
vim.api.nvim_set_hl(0, "MdRenderHighlight", { fg = 0xffec80, bg = 0x3b3600 })
vim.api.nvim_set_hl(0, "MdRenderInlineCode", { fg = 0x445566, bg = 0x101010 })
local marked = preview.build_content({
  "Menu",
  "",
  "> [!NOTE]",
  '> # <mark>[MD](#a) or <a href="#a">HTML</a> https://nvim.io</mark> ==`code`==',
  "",
  "<details open>",
  "<summary>More</summary>",
  "",
  "> [!NOTE]",
  "> # Nested",
  ">",
  "> Body",
  ">",
  "> A | B",
  "> --- | ---",
  "> Row | Table",
  "",
  "</details>",
}, { max_width = 100, indent = "  " })
vim.cmd "redraw!"
vim.api.nvim__inspect_cell(1, 0, 0) -- enable hlstate before drawing
local display = require "md-render.display_utils"
local ns = vim.api.nvim_create_namespace ""
display.apply_content_to_buffer(buf, ns, marked)
vim.api.nvim_win_set_cursor(0, { 1, 0 })
vim.cmd "redraw!"
state = size.attach(vim.api.nvim_get_current_win(), marked)
size.paint(state)
assert(#state.drawn == 2, "both boxed headings stay enlarged")
local function grid_style(row, col, glyph)
  local pos = vim.fn.screenpos(0, row, col)
  local cell = vim.api.nvim__inspect_cell(1, pos.row - 1, pos.col - 1)
  assert(cell[1] == glyph, "expected " .. glyph)
  return cell[2].foreground or vim.api.nvim_get_hl(0, { name = "Normal" }).fg, cell[2].background, cell[2].underline
end
local function check_word(index, word, fg, bg, url)
  local p = marked.text_placements[index]
  for i, run in ipairs(p.runs) do
    if run.text == word then
      local ink, paper, underline = grid_style(p.line + 1, p.col + run.byte + 1, vim.fn.strcharpart(word, 0, 1))
      local sgr = state.drawn[index].styles[i]
      local function rgb(n)
        return ("%d;%d;%d"):format(math.floor(n / 65536), math.floor(n / 256) % 256, n % 256)
      end
      assert(ink == fg and paper == bg, word .. " grid")
      assert(sgr:find("38;2;" .. rgb(fg), 1, true) and sgr:find("48;2;" .. rgb(bg), 1, true), word .. " OSC colors")
      if url then assert(run.url == url and underline and sgr:find("\27[4m", 1, true), word .. " remains a link") end
      return
    end
  end
  error("missing run " .. word)
end
check_word(1, "MD", 0xffec80, 0x3b3600, "#a")
check_word(1, "HTML", 0xffec80, 0x3b3600, "#a")
check_word(1, "https://nvim.io", 0xffec80, 0x3b3600, "https://nvim.io")
check_word(1, "code", 0x445566, 0x101010)
check_word(2, "Nested", 0x112233, 0xffffff)
size.detach(state)

-- A light inner callout inherits the window's dark text even when details
-- supplies white text for its own background. The outer bar stays dark.
vim.api.nvim_set_hl(0, "MdRenderDetailsBg", { fg = 0xffffff, bg = 0x1e123a })
vim.api.nvim_set_hl(0, "MdRenderAlertNoteBg", { bg = 0xf7fbfd })
vim.cmd "redraw!"
for _, word in ipairs { "Body", "Table" } do
  local row = vim.fn.search(word, "nw")
  local ink, paper = grid_style(row, marked.lines[row]:find(word, 1, true), word:sub(1, 1))
  assert(ink == 0x112233 and paper == 0xf7fbfd, word .. " inherits window ink")
  local _, margin = grid_style(row, #"  │ ", " ")
  assert(margin == 0x1e123a, "the margin keeps the details tint")
end

-- Marked text wins even when a surrounding style makes the parser discover
-- the link or math last. Tables bypass the normal paragraph builder.
local spans = '<b><mark>https://example.org</mark></b> <b><mark><a href="#a">Site</a></mark></b> *==$Math$==*'
  .. " [$Formula$](https://example.org) [#Topic](#a)"
local rows = {}
for _, prefix in ipairs { "> ", "" } do
  vim.list_extend(rows, prefix == "" and { "<details open>", "<summary>More</summary>", "" } or { "> [!NOTE]" })
  for _, line in ipairs { spans, "", "A | B", "--- | ---", "Cell | " .. spans } do
    rows[#rows + 1] = prefix .. line
  end
  rows[#rows + 1] = ""
end
vim.list_extend(rows, { "</details>", "", "# A" })
vim.api.nvim_set_hl(0, "MdRenderLink", { fg = 0x007373, underline = true })
vim.api.nvim_set_hl(0, "MdRenderMath", { fg = 0xffffff, bg = 0x007373 })
vim.api.nvim_set_hl(0, "MdRenderTag", { fg = 0xeeeeee, bg = 0x778899 })
vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
local body = preview.build_content(rows, { max_width = 110, indent = "" })
display.apply_content_to_buffer(buf, ns, body)
vim.cmd "redraw!"
local function check_body(word, fg, bg, url)
  local checked = 0
  for row, text in ipairs(body.lines) do
    local col = text:find(word, 1, true)
    if col then
      local ink, paper, underline = grid_style(row, col, word:sub(1, 1))
      assert(ink == fg and paper == bg, "lost colors on " .. word .. " in " .. text)
      if url then
        assert(underline and require("md-render.links").at(buf, ns, row - 1, col - 1) == url, word .. " link")
      end
      checked = checked + 1
    end
  end
  assert(checked == 4, word .. " in paragraphs and tables in both containers")
end
check_body("https://example.org", 0xffec80, 0x3b3600, "https://example.org")
check_body("Site", 0xffec80, 0x3b3600, "#a")
check_body("Math", 0xffec80, 0x3b3600)
check_body("Formula", 0xffffff, 0x007373, "https://example.org")
check_body("#Topic", 0xeeeeee, 0x778899, "#a")

-- A complete, explicit container pair takes precedence over default ink.
vim.o.background = "light"
vim.cmd "colorscheme default"
-- The link is explicit even when the target is a default highlight.
vim.api.nvim_set_hl(0, "MdRenderDetailsBg", { link = "MdRenderHighlight" })
require("md-render").setup_highlights()
local title = "# Title[Site](https://example.org)[Anchor](#target)==Mark== #Tag [$Math$](https://example.org) [^a]"
marked = preview.build_content({
  "Menu",
  "",
  "> [!NOTE]",
  "> " .. title,
  ">",
  "> [Shop](https://example.org) [$Price$](https://example.org) $Outside$",
  "",
  "<details open>",
  "<summary>More</summary>",
  "",
  title,
  "",
  "</details>",
  "",
  "# Target",
  "",
  "[^a]: Footnote",
}, { max_width = 100, indent = "  " })
vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
display.apply_content_to_buffer(buf, ns, marked)
vim.api.nvim_win_set_cursor(0, { 1, 0 })
vim.cmd "redraw!"
state = size.attach(vim.api.nvim_get_current_win(), marked)
size.paint(state)
local function repaint()
  vim.cmd "redraw!"
  size.paint(state)
end

-- Ex can leave the default flag on a relinked group. The new target wins.
vim.cmd "hi CustomNote guifg=#eeeeee guibg=#182039"
vim.cmd "hi! link MdRenderAlertNoteBg CustomNote"
repaint()
for index, pair in ipairs { { fg = 0xeeeeee, bg = 0x182039 }, { fg = 0xffec80, bg = 0x3b3600 } } do
  check_word(index, "Title", pair.fg, pair.bg)
  check_word(index, "Site", pair.fg, pair.bg, "https://example.org")
  check_word(index, "Anchor", pair.fg, pair.bg, "#target")
  check_word(index, "Mark", 0xffec80, 0x3b3600)
end

-- Keep the very same preview and extmarks while changing one group at a time.
vim.api.nvim_set_hl(0, "MdRenderAlertNoteBg", { link = "CustomNote" })
repaint()
check_word(1, "Title", 0xeeeeee, 0x182039)
vim.cmd "hi MdRenderAlertNoteBg guifg=#182039 guibg=#eeeeee gui=nocombine"
repaint()
local shop = vim.fn.search("Shop", "nw")
local ink, paper, underline = grid_style(shop, marked.lines[shop]:find "Shop", "S")
assert(ink == 0x182039 and paper == 0xeeeeee and underline, "body link follows the block")
check_word(1, "Title", 0x182039, 0xeeeeee)
check_word(1, "Site", 0x182039, 0xeeeeee, "https://example.org")

-- A heading with its own pair supersedes the block, including the color
-- inherited through Underlined by internal links.
vim.api.nvim_set_hl(0, "Underlined", { fg = 0x182039, underline = true })
vim.api.nvim_set_hl(0, "MdRenderH1", { fg = 0xeeeeee, bg = 0x182039, bold = true, nocombine = true })
repaint()
for _, word in ipairs { "Title", "#Tag", "¹" } do
  check_word(1, word, 0xeeeeee, 0x182039)
end
check_word(1, "Math", 0xeeeeee, 0x182039, "https://example.org")
check_word(1, "Site", 0xeeeeee, 0x182039, "https://example.org")
check_word(1, "Anchor", 0xeeeeee, 0x182039, "#target")
check_word(2, "Site", 0xeeeeee, 0x182039, "https://example.org")
check_word(1, "Mark", 0xffec80, 0x3b3600)

vim.cmd "hi CustomLink guifg=#66ff66 gui=underline"
vim.cmd "hi! link MdRenderLink CustomLink"
repaint()
check_word(1, "Site", 0x66ff66, 0x182039, "https://example.org")
check_word(1, "Math", 0xeeeeee, 0x182039, "https://example.org")
local price = marked.lines[shop]:find "Price"
assert(select(3, grid_style(shop, price, "P")), "a linked formula keeps the custom underline")
vim.api.nvim_set_hl(0, "MdRenderLink", { fg = 0xaaddcc, underline = true })
repaint()
check_word(1, "Site", 0xaaddcc, 0x182039, "https://example.org")
check_word(1, "Math", 0xeeeeee, 0x182039, "https://example.org")
check_word(1, "Anchor", 0xeeeeee, 0x182039, "#target")
vim.api.nvim_set_hl(0, "MdRenderLink", { fg = 0xaaddcc, underline = false })
repaint()
assert(not select(3, grid_style(shop, price, "P")), "a link can opt out of the underline")
vim.cmd "hi! link MdRenderLinkAnchor CustomLink"
repaint()
check_word(1, "Anchor", 0x66ff66, 0x182039, "#target")

-- Check the opposite nesting too. Only the formula inside the link borrows
-- its pair, even when the block and heading have no pair of their own.
vim.cmd "colorscheme default"
vim.api.nvim_set_hl(0, "Underlined", { fg = 0xffffff, bg = 0x007373, underline = true })
require("md-render").setup_highlights()
local function check_formula(fg, bg)
  repaint()
  check_word(1, "Math", fg, bg, "https://example.org")
  local price_fg, price_bg = grid_style(shop, price, "P")
  assert(price_fg == fg and price_bg == bg, "linked formula inherits the link pair")
end
check_formula(0xffffff, 0x007373)
vim.api.nvim_set_hl(0, "MdRenderLink", { fg = 0xeeeeee, bg = 0x182039, underline = true })
check_formula(0xeeeeee, 0x182039)
local outside = grid_style(shop, marked.lines[shop]:find "Outside", "O")
assert(outside == vim.api.nvim_get_hl(0, { name = "MdRenderMath", link = false }).fg, "unlinked formula keeps math ink")
size.detach(state)
print "Native rich headings: six levels, measured wrap, README, source bytes, styles and links OK"
