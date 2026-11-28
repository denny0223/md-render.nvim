-- Source ownership for GFM tables inside lists and blockquotes.
-- Run: nvim --headless -u NONE --noplugin -l tests/container_table_source_test.lua
package.path = vim.fn.getcwd() .. "/lua/?.lua;" .. vim.fn.getcwd() .. "/lua/?/init.lua;" .. package.path
local Builder = require("md-render.content_builder").ContentBuilder
require("md-render.image").supports_kitty = function()
  return false
end

local function build(lines)
  local builder = Builder.new()
  builder:render_document(lines, { indent = "", max_width = 80, text_scale = false })
  return builder:result()
end

local function eq(actual, expected, message)
  assert(vim.deep_equal(actual, expected), message .. ": " .. vim.inspect(actual) .. " ~= " .. vim.inspect(expected))
end

local function rows_at(content, src)
  local rows = {}
  for i, source in ipairs(content.source_line_map) do
    if source == src then rows[#rows + 1] = content.lines[i] end
  end
  return rows
end

local function contains(content, src, text)
  for _, row in ipairs(rows_at(content, src)) do
    if row:find(text, 1, true) then return end
  end
  error(("missing %q at source %d: %s"):format(text, src, vim.inspect(content.lines)))
end

-- An image starts an ordinary table row. The following reference-looking row
-- is cell text, even though the same source spelling defines a link elsewhere.
local refs = build {
  "> H|B",
  "> -|-",
  "> ![map](image.png)|圖",
  "> [r]: /fake",
  "> [good]|LAST",
  "",
  "[r] [good]",
  "",
  "[good]: /real",
}
contains(refs, 4, "[r]: /fake")
contains(refs, 5, "LAST")
contains(refs, 7, "[r] good")
eq(
  vim.tbl_map(function(link)
    return { refs.source_line_map[link.line + 1], link.url }
  end, refs.link_metadata),
  { { 3, "image.png" }, { 5, "/real" }, { 7, "/real" } },
  "links belong to their source rows"
)

-- A marker shares its source with a confirmed header. A short delimiter
-- cannot split a task or steal the next item.
local task = build { "> - [x] HEAD | tail", ">   -|-", ">   cell|right", "> - [x] TODO" }
eq(#rows_at(task, 1), 2, "marker and header share the source")
contains(task, 1, "[x] HEAD")
contains(task, 3, "right")
assert(not rows_at(task, 4)[1]:find("[x]", 1, true), "ordinary task uses its checkbox")
local short = build { "> - [x] TODO | TAIL", ">  -|-", "> NEXT" }
eq(#short.lines, 1, "underindented delimiter leaves the task together")
contains(short, 1, "TAIL -|- NEXT")

-- A new item can put its header at the same column as the preceding table.
for _, marker in ipairs { "- ", "1. " } do
  local indent = string.rep(" ", #marker)
  local siblings = build {
    marker .. "Site | State",
    indent .. "--- | ---",
    indent .. "Taipei | Open",
    marker .. "Region | Backup | Contact",
    indent .. "--- | --- | ---",
    indent .. "East | Kobe | [On call](#pager)",
  }
  contains(siblings, 4, marker == "- " and "•" or "2.")
  contains(siblings, 4, "Contact")
  contains(siblings, 5, "─")
  contains(siblings, 6, "On call")
  local link = assert(siblings.link_metadata[1])
  eq({ siblings.source_line_map[link.line + 1], link.url }, { 6, "#pager" }, "sibling owns its link")
end

local heading = build { "- A|B", "  -|-", "  x|y", "- Appendix", "  ========" }
contains(heading, 4, "•")
for row in pairs(heading.table_lines) do
  assert(heading.source_line_map[row + 1] < 4, "a sibling Setext heading ends the preceding table")
end
local one = build { "- A|B", "  -|-", "  C|D", "  -|-", "  plain" }
contains(one, 4, "│ -")
contains(one, 5, "│ plain")

local numbered = build { "> 8) A|B", ">    -|-", ">    a|b", "> 1) C|D|E", ">    -|-|-", ">    c|d|last", "> 1) end" }
contains(numbered, 1, "8)")
contains(numbered, 4, "9)")
contains(numbered, 6, "last")
contains(numbered, 7, "10) end")

local nested = build {
  "> - A|B",
  ">   -|-",
  ">   a|b",
  ">   - I|J|K",
  ">     -|-|-",
  ">     i|j|inner",
  ">   R|S",
  ">   -|-",
  ">   r|parent",
}
contains(nested, 6, "inner")
contains(nested, 9, "parent")
local mixed = build { "- > FIRST|B", "  > -|-", "  > v|w", "> - > SECOND|C", ">   > -|-", ">   > x|y" }
for _, idx in ipairs { 1, 4 } do
  eq(#rows_at(mixed, idx), 2, "mixed container marker and header share their source")
end

-- Only the header can borrow a paragraph's missing container marker.
local lazy = build { "> intro", "H|B", "> -|-", "> LOW|TAIL", "EXIT|OUT", "> LAST" }
contains(lazy, 2, "H")
contains(lazy, 4, "TAIL")
eq(rows_at(lazy, 5), { "EXIT|OUT" }, "an unmarked body row leaves the quote")
local missing = build { "> A|B", "-|-", "> LAST" }
eq(missing.lines, { "│ A|B -|- LAST" }, "an unmarked delimiter stays in its quote paragraph")
local list = build { "- intro", "H|B", "  -|-", "  LOW|TAIL", "EXIT|OUT" }
contains(list, 4, "TAIL")
contains(list, 5, "EXIT|OUT")
for _, prefix in ipairs { "", "> " } do
  local function source(lines)
    return vim.tbl_map(function(line)
      return prefix .. line
    end, lines)
  end
  local item = build(source { "- intro", "H|B", "  -|-", "  cell|tail" })
  contains(item, 2, "H")
  contains(item, 4, "tail")
  eq(#build(source { "- intro", "H|B", "-|-", "cell|tail" }).lines, 1, "missing list indentation keeps the paragraph")

  local ordered = build(source { "history", "2. A|B", "   -|-", "   data|tail" })
  contains(ordered, 2, "2. A")
  contains(ordered, 4, "tail")
  eq(#build(source { "2. A|B", "-|-", "cell|tail" }).lines, 1, "an opening ordered item owns its paragraph")
  local first = build(source { "history", "1. A|B", "-|-", "cell|tail" })
  contains(first, 2, "1. A|B -|- cell|tail")
end
local function table_sources(content)
  local rows = {}
  for row, src in ipairs(content.source_line_map) do
    if content.table_lines[row - 1] then rows[#rows + 1] = src end
  end
  return rows
end

-- After this quote and list prefix, a tab advances three source columns.
do
  local source = {
    "> 1. Item",
    ">",
    ">    \tWhere | Times",
    ">    --- | ---",
    ">    [Desk](#notes) | Night",
    ">    Exit | Morning",
    "",
    "## notes",
  }
  local tab = build(source)
  eq(table_sources(tab), { 3, 4, 5, 6 }, "a tab-indented header keeps every table source row")
  contains(tab, 6, "Exit")
  local link = assert(tab.link_metadata[1])
  eq({ link.url, tab.source_line_map[link.line + 1] }, { "#notes", 5 }, "cell link belongs to the first body row")
  source[3] = ">       Where | Times"
  eq(build(source).lines, tab.lines, "equivalent spaces render the same table")
  source[3] = ">    \t Where | Times"
  local code = build(source)
  eq(table_sources(code), {}, "four columns beyond the item start indented code")
  contains(code, 3, "Where | Times")
end

local function separator_columns(content, src)
  local count = 0
  for _, cell in ipairs(vim.split(rows_at(content, src)[1], "│", { plain = true })) do
    if cell:find("─", 1, true) then count = count + 1 end
  end
  return count
end

-- After an omitted container, a space before the first pipe is an empty
-- header cell. A fully matched container strips optional indentation.
for _, container in ipairs {
  { "- Tasks", "", "  " },
  { "> - Tasks", "> ", ">   " },
  { "- - Tasks", "  ", "    " },
  { "> > Tasks", "> ", "> > " },
} do
  local opening, partial_prefix, full_prefix = unpack(container)
  for _, case in ipairs {
    { partial_prefix .. "|A|B|", 2, { "A", "B" } },
    { partial_prefix .. " |A|B|", 2 },
    { partial_prefix .. " |A|B|", 3, { "", "A", "B" } },
    { full_prefix .. " |A|B|", 2, { "A", "B" } },
    { partial_prefix .. " A|B|", 2, { "A", "B" } },
    { partial_prefix .. " |", 1, { "" } },
    { partial_prefix .. " ||", 2, { "", "" } },
  } do
    local header, columns, expected = unpack(case)
    local content = build {
      opening,
      header,
      full_prefix .. "|" .. ("---|"):rep(columns),
      full_prefix .. "[Keep](#inside)|[Note](#note)|[Extra](#unused)",
    }
    if expected and table.concat(expected) ~= "" then
      eq(table_sources(content), { 2, 3, 4 }, "matching header, delimiter and body")
      local display_rows = rows_at(content, 2)
      local fields = vim.split(display_rows[#display_rows], "│", { plain = true })
      eq(vim.tbl_map(vim.trim, vim.list_slice(fields, #fields - columns, #fields - 1)), expected, "header cells")
    else
      eq(table_sources(content), expected and { 4 } or {}, "only a matching empty header renders the body as a table")
    end
    local links = vim.tbl_map(function(link)
      return link.url
    end, content.link_metadata)
    eq(links, vim.list_slice({ "#inside", "#note", "#unused" }, 1, expected and columns or 3), "visible link targets")
  end
end

-- A quote on a new item's marker line cannot inherit the preceding item's
-- open list, fence or HTML block, even at the same content column.
for _, prefixes in ipairs {
  { "- > ", "- > ", "  > " },
  { "1) > ", "2) > ", "   > " },
  { "-\t> ", "+\t> ", "\t> " },
  { "> - > ", "> - > ", ">   > " },
  { "- > - > ", "  > - > ", "  >   > " },
} do
  local first, sibling, continued = unpack(prefixes)
  for _, previous in ipairs { "- a", "```", "<pre>" } do
    local source = { first .. previous, sibling .. "H|B", continued .. "-|-", continued .. "x|[pager](#p)|[extra](#e)" }
    local content = build(source)
    eq(table_sources(content), { 2, 3, 4 }, "the new item owns a complete table")
    eq(#content.link_metadata, 1, "only the retained body cell has a link")
    local link = content.link_metadata[1]
    eq({ link.url, content.source_line_map[link.line + 1] }, { "#p", 4 }, "the body link stays on its source")
    source[2] = continued .. "H|B"
    eq(table_sources(build(source)), {}, "continuing the same item retains its previous block")
  end
end

-- The first quote returns from Child to Parent. Leaving Parent starts a
-- different quote even when the two quote markers have the same depth.
for _, items in ipairs {
  { "- Parent", "  - Child", "  > ", "> " },
  { "12) Parent", "    - Child", "\t> ", "> " },
  { "1. Parent", "   1. Child", "    > ", "> " },
  { "1. Parent", "   1. Child", "     > ", "> " },
  { "> - Parent", ">   - Child", ">   > ", "> > " },
  { "> 12) Parent", ">     - > Child", ">     > ", "> > " },
} do
  local parent, child, inside, outside = unpack(items)
  local source = {
    parent,
    child,
    inside .. "H|B",
    inside .. "-|-",
    outside .. "X|Y|Z",
    outside .. "-|-|-",
    outside .. "x|y|[PAGER](#pager)",
    "",
    "# Pager",
  }
  local separate = build(source)
  eq(table_sources(separate), { 3, 4, 5, 6, 7 }, "each table owns its header, delimiter and body")
  eq({ separator_columns(separate, 4), separator_columns(separate, 6) }, { 2, 3 }, "both tables retain their columns")
  contains(separate, 5, "Z")
  contains(separate, 7, "PAGER")
  local link = assert(separate.link_metadata[1])
  eq({ separate.source_line_map[link.line + 1], link.url }, { 7, "#pager" }, "third column keeps its link")
  source[4] = outside .. "-|-"
  eq(table_sources(build(source)), { 5, 6, 7 }, "delimiter cannot leave the header's parent item")
end

-- The list margin is mandatory on every row. Spaces before a quote are
-- optional after that margin, even when the preceding paragraph is open.
local varied = build {
  "> - > text",
  ">     > X|Y|Z",
  ">   > -|-|-",
  ">\t > x|y|[PAGER](#pager)|[EXTRA](#drop)",
  ">      > single",
}
eq(table_sources(varied), { 2, 3, 4, 5 }, "physical quote markers can vary within the same item")
contains(varied, 1, "text")
contains(varied, 2, "Z")
contains(varied, 4, "PAGER")
contains(varied, 5, "single")
eq(#varied.link_metadata, 1, "an excess body cell stays outside the table's columns")
eq(varied.link_metadata[1].url, "#pager", "the third column retains its link")

local overindented = build { "> - > text", ">       > H|B", ">       > -|-", ">       > x|y" }
eq(table_sources(overindented), {}, "overindented quote markers are text within the paragraph")
local continued = build { "12) Parent", "    - Child", "    H|B", "      -|-", "      x|y", "    > Next" }
eq(table_sources(continued), { 3, 4, 5 }, "underindented text can continue the child's paragraph into a header")
contains(continued, 6, "    │ Next")
local missing_quote = build { "> - Parent", ">   - Child", "\t> H|B", ">     -|-" }
eq(table_sources(missing_quote), { 3, 4 }, "a missing quote marker leaves the tab in the paragraph")
contains(missing_quote, 3, "> H")

local closed_items =
  build { "> - > 12) > Child", ">   > > H|B", ">   > > -|-", ">     >     > X|Y", ">     >     > -|-" }
eq(table_sources(closed_items), { 2, 3 }, "the new quote leaves the ordered item closed on subsequent lines")

-- A quote can start on a later line of an item. Only its list indentation
-- is mandatory; the nested quote marker itself can move by up to three columns.
for _, item in ipairs {
  { "- intro", "  ", ">\t> " },
  { "11. intro", "    ", "> \t  > " },
  { "999999999) intro", string.rep(" ", 11), "> \t\t\t > " },
} do
  local marker, margin, tabbed = unpack(item)
  local header = "> " .. margin .. "> A|B"
  local delimiter = "> " .. margin .. "   > -|-"
  for _, opening in ipairs { { "> " .. marker }, { "> " .. marker, ">" } } do
    local source = vim.list_extend(vim.deepcopy(opening), { header, delimiter, tabbed .. "x|INSIDE", "> > OUTSIDE" })
    local content = build(source)
    local first = #opening + 1
    eq(table_sources(content), { first, first + 1, first + 2 }, "table stays in its list with a later quote")
    contains(content, first + 2, "INSIDE")
    eq(rows_at(content, first + 3), { "│ │ OUTSIDE" }, "dedented quote starts a separate paragraph")
    source[first + 1] = "> > -|-"
    eq(build(source).table_lines, {}, "a delimiter outside the list cannot confirm the header")
  end
end

-- The outer item survives a blank and another nesting level, even when
-- the optional indentation on the next quote is shorter.
local reopened = build {
  "> - outer",
  ">",
  ">      > A|B",
  ">   > -|-",
  ">   > a|b",
  ">   >",
  ">   > 11. inner",
  ">   >",
  ">   >     > C|D",
  ">   >     > -|-",
  ">   >     > c|d",
  ">   > > E|F|G",
  ">   > > -|-|-",
  ">   > > e|f|KEEP",
  "> > > OUTSIDE",
}
eq(table_sources(reopened), { 3, 4, 5, 9, 10, 11, 12, 13, 14 }, "tables retain each surviving ancestor")
contains(reopened, 14, "KEEP")
eq(rows_at(reopened, 15), { "│ │ │ OUTSIDE" }, "only quotes remain after the outer item ends")

local depth = build { "> > A|B", ">   > -|-", ">> X|Y" }
contains(depth, 3, "Y")

-- Quoted math keeps its literal source rows until the fence or container ends.
for _, inner in ipairs { "", "  " } do
  local math = { "> " .. inner .. "$$", "> " .. inner .. "A|B", "> " .. inner .. "-|-", "> " .. inner .. "x|y" }
  if inner ~= "" then
    table.insert(math, 1, ">")
    table.insert(math, 1, "> - intro")
  end
  local first = #math - 3
  for _, close in ipairs { true, false } do
    local source = vim.deepcopy(math)
    if close then source[#source + 1] = "> " .. inner .. "$$" end
    local prefix = (close or inner ~= "") and "> " or ""
    local after = #source + 1
    vim.list_extend(source, { prefix .. "after|header", prefix .. "-|-", prefix .. "end|value" })
    local content = build(source)
    for offset, literal in ipairs { "$$", "A|B", "-|-", "x|y" } do
      eq(rows_at(content, first + offset - 1), { "│ " .. inner .. literal }, "literal math row and physical source")
    end
    contains(content, after, "after")
    contains(content, after + 2, "value")
  end
end

local math_exit = build {
  "> - Parent",
  ">",
  ">   > $$",
  ">   > A|B",
  ">   > -|-",
  ">   > x|y",
  "> > Next|Table",
  "> > -|-",
  "> > z|outside",
}
contains(math_exit, 5, "-|-")
eq(table_sources(math_exit), { 7, 8, 9 }, "leaving the item also ends its quoted dollar markers")

local math_indent = build {
  "> - Steps",
  ">   > $$",
  ">     > [guide]",
  ">     > H|B",
  ">     > -|-",
  ">     > x|y|[extra](#jump)",
  ">     > $$",
  "",
  "[guide]: /guide",
}
eq(table_sources(math_indent), {}, "optional quote indentation preserves literal math rows")
eq(
  vim.tbl_map(function(link)
    return { math_indent.source_line_map[link.line + 1], link.url }
  end, math_indent.link_metadata),
  { { 3, "/guide" }, { 6, "#jump" } },
  "ordinary links retain their physical source rows inside quoted dollar markers"
)

print "Container table source ownership passed"
