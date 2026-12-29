--- HTML paragraph breaks affect layout after Markdown block parsing.
local inline = require "md-render.inline"
local SourceMap = require "md-render.source_map"

local M = {}

--- Keep soft breaks and their physical rows for links and images.
local function split(text, sources, ranges, raw)
  local parts, from, map = {}, 1, SourceMap.new(text)
  if #map.runs > #sources then return end
  local function add(last)
    local part = text:sub(from, last)
    local start = part:find "%S"
    if not start then return end
    local finish = part:match "^.*()%S"
    parts[#parts + 1] = {
      text = part:sub(start, finish),
      sources = vim.list_slice(sources, map:at(from + start - 2), map:at(from + finish - 2)),
    }
  end

  -- Spanning emphasis and math keep their original inline context. Never
  -- count delimiter bytes belonging to attributes, code or destinations.
  local delimiters, cursor = {}, 1
  local function spans_break(last)
    for mark in text:sub(cursor, last):gmatch "[*_$~]+" do
      local char = mark:sub(1, 1)
      local previous = delimiters[char]
      if previous and previous.first ~= from then return true end
      if previous and previous.run == mark then
        delimiters[char] = nil
      else
        delimiters[char] = { first = from, run = mark }
      end
    end
  end

  local open, owner, depth = {}, nil, 0
  for _, range in ipairs(ranges) do
    if not raw and spans_break(range.start - 1) then return end
    cursor = range.finish + 1
    if range.html then
      local token = text:sub(range.start, range.finish)
      local name, closing = inline.html_name(token)
      if owner then
        if name == owner and not token:match "/>$" then
          depth = depth + (closing and -1 or 1)
          if depth == 0 then owner = nil end
        end
      elseif name == "p" or name == "div" then
        if token:sub(-2) == "/>" then return end
        if closing then
          if open[#open] ~= name then return end
          open[#open] = nil
        else
          open[#open + 1] = name
        end
        add(range.start - 1)
        from = range.finish + 1
      elseif raw then
        -- Other raw elements can own rows, links, folds and media across lines.
        return
      elseif name and not closing and not token:match "/>$" and name ~= "img" and name ~= "br" then
        owner, depth = name, 1
      end
    end
  end
  if from == 1 or (raw and #open > 0) or (not raw and spans_break(#text)) then return end
  add(#text)
  return parts, open[#open], #map.runs
end

--- Only the inline scanner can identify real tags outside code, comments and links.
function M.split(text, sources, ranges)
  if not text:find "<[pP][%s>]" and not text:find "<[dD][iI][vV][%s>]" then return end
  if text:find "^%s*|" or text:find("[[", 1, true) then return end
  return split(text, sources, ranges, false)
end

function M.closing_tail(line, name)
  local last = line:lower():match("^%s*</" .. name .. "%s*>%s*()")
  if last and not line:find("<", last, true) then return line:sub(last) end
end

--- Only join complete plain-text pairs, before raw wrapper lines are unwrapped.
function M.raw_paragraph(html, line, sources)
  local first = line:match "^%s*()<"
  local last = first and inline.html_end(line, first)
  if not last or not line:find("%S", last + 1) then return end
  local name, closing = inline.html_name(line:sub(first, last))
  if closing or (name ~= "p" and name ~= "div") then return end
  local _, close = inline.html_closing(html, name, last + 1)
  if not close or (close <= #line and not line:find("%S", close + 1)) then return end
  local text = html:sub(1, (html:find("\n", close + 1, true) or #html + 1) - 1)
  local ranges = {}
  for start, finish in inline.html_tags(html) do
    if start > #text then break end
    if finish > #text then return end
    ranges[#ranges + 1] = { start = start, finish = finish, html = true }
  end
  local parts, _, count = split(text, sources, ranges, true)
  return parts, count
end

--- Raw Markdown spelling and enclosing anchors stay on the original HTML path.
function M.image_row(line, row)
  if not row or #row.links < 2 then return end
  local images = inline.image_line(line, nil, true)
  if not images or #images ~= #row.links then return end
  for i, entry in ipairs(images) do
    if entry.label_start or entry.src ~= row.links[i].url then return end
  end
  return images
end

return M
