--- HTML paragraph breaks are display boundaries, not new Markdown source lines.
local inline = require "md-render.inline"
local SourceMap = require "md-render.source_map"

local M = {}

--- Split only after the block parser has established paragraph and container
--- ownership. Keep soft breaks and their physical rows for links and images.
function M.split(text, sources, tags, raw)
  local parts, from, map = {}, 1, SourceMap.new(text)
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

  local open, owner
  for first, last, token in tags do
    local name, closing = inline.html_name(token)
    if owner then
      if name == owner and closing then owner = nil end
    elseif name == "p" or name == "div" then
      if token:sub(-2) == "/>" then return end
      if closing then
        if open ~= name then return end
        open = nil
      else
        open = name
      end
      add(first - 1)
      from = last + 1
    elseif name and not closing and not token:match "/>$" and name ~= "img" and name ~= "br" then
      owner = name
    end
  end
  if from == 1 or (raw and open) then return end
  add(#text)
  return parts, open
end

return M
