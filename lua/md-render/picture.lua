--- `<picture>` support: pick one source and leave a plain `<img>` behind.
local M = {}

local inline = require "md-render.inline"

--- First URL of a `srcset`, without its `2x` / `480w` descriptor.
---@param srcset string
---@return string?
local function first_candidate(srcset)
  local url = srcset:match "^%s*(%S+)"
  return url and url:match "^(.*[^,])"
end

--- Whether a `<source>` applies. Only the color scheme is evaluated: a source
--- that depends on anything else (a width, a MIME type) is passed over, and
--- the `<img>` every `<picture>` carries stands in for it.
---@param tag string
---@param background string "dark" or "light"
---@return boolean
local function applies(tag, background)
  if inline.html_attribute(tag, "type") then return false end
  local media = inline.html_attribute(tag, "media")
  if not media then return true end
  return type(media) == "string"
    and media:lower():match "^%s*%(%s*prefers%-color%-scheme%s*:%s*(%a+)%s*%)%s*$" == background
end

--- Keep the original attributes in place. Quote unquoted values for the img
--- renderer, and keep newlines in filenames when collapsing a multiline tag.
local function image_tag(tag, url)
  local padding = tag:gsub("[^\n]", "")
  for _, name in ipairs { "src", "alt" } do
    local value, quoted, first, last = inline.html_attribute(tag, name)
    local selected = name == "src" and url
    if selected and not value then
      tag = tag:sub(1, 4) .. ' src=""' .. tag:sub(5)
      value, quoted, first, last = inline.html_attribute(tag, name)
    end
    if first and name == "src" and not selected and value:find "\n" then return tag end
    if first and (selected or not quoted) then
      value = selected or value
      local quote = value:find('"', 1, true) and "'" or '"'
      local pad = quoted and 1 or 0
      tag = tag:sub(1, first - pad - 1) .. quote .. value .. quote .. tag:sub(last + pad + 1)
    end
  end
  return (tag:gsub("\r?\n", " ")) .. padding
end

-- A shortcut or collapsed reference derives its key from the original label.
local function implicit_references(text, parsed)
  local labels = {}
  for _, link in pairs(parsed.links) do
    if link.url and link.finish - link.suffix_start < 2 then
      local label = text:sub(link.start, link.suffix_start - 1)
      labels[label] = (labels[label] or 0) + 1
    end
  end
  return labels
end

--- Resolve complete pictures without moving the img or following source rows.
function M.resolve(text, background, ref_links, raw_html)
  if not text:find "<[pP][iI][cC][tT][uU][rR][eE][%s>]" then return text end
  background = background or vim.o.background
  local out, pos = {}, 1
  local opening, previous, url, img, img_start
  local literal, depth
  local parsed = not raw_html and inline.scan(text, ref_links)
  local ranges = require("md-render.markdown").html_literal_ranges(text, raw_html, ref_links, parsed)
  local index = 1
  inline.each_html_element(text, parsed, function(first, last, tag, name, closing)
    while ranges[index] and first > ranges[index].finish do
      index = index + 1
    end
    if ranges[index] and first >= ranges[index].start then
      opening = nil
    elseif literal then
      if name == literal then
        depth = depth + (closing and -1 or 1)
        if depth == 0 then literal = nil end
      end
    elseif (name == "pre" or name == "code" or name == "template") and not closing then
      opening, literal, depth = nil, name, 1
    elseif name == "picture" and not closing and not tag:match "/>$" then
      opening, previous, url, img = first, last, nil, nil
    elseif opening then
      if text:sub(previous + 1, first - 1):find "%S" then
        opening = nil
      elseif name == "source" and not closing then
        local srcset = inline.html_attribute(tag, "srcset")
        if not img and not url and type(srcset) == "string" and applies(tag, background) then
          url = first_candidate(srcset)
        end
      elseif name == "img" and not closing and not img then
        img, img_start = tag, first
      elseif name == "picture" and closing and img then
        out[#out + 1] = text:sub(pos, opening - 1)
        out[#out + 1] = text:sub(opening, img_start - 1):gsub("[^\n]", "")
        out[#out + 1] = image_tag(img, url)
        out[#out + 1] = text:sub(img_start + #img, last):gsub("[^\n]", "")
        pos, opening = last + 1, nil
      elseif tag:sub(1, 4) ~= "<!--" then
        opening = nil
      end
      previous = last
    end
  end)
  if pos == 1 then return text end
  out[#out + 1] = text:sub(pos)
  local result = table.concat(out)
  if parsed and ref_links and next(ref_links) and text:find("[", 1, true) then
    local before = implicit_references(text, parsed)
    local after = implicit_references(result, inline.scan(result, ref_links))
    if not vim.deep_equal(before, after) then return text end
  end
  return result
end

return M
