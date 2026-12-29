local M = {}

-- ponytail: cap nested presentation at 32 levels; deeper source stays literal.
-- Increase only with bounded-work tests for every consumer of this shared limit.
M.MAX_NESTING = 32

local ESCAPABLE = [[!"#$%&'()*+,-./:;<=>?@[\]^_`{|}~]]

local function escaped(text, pos)
  return text:sub(pos, pos) == "\\" and pos < #text and ESCAPABLE:find(text:sub(pos + 1, pos + 1), 1, true)
end

local function skip_space(text, pos)
  pos = text:match("^[ \t]*()", pos)
  if text:sub(pos, pos) == "\r" then
    pos = pos + 1
    if text:sub(pos, pos) == "\n" then pos = pos + 1 end
  elseif text:sub(pos, pos) == "\n" then
    pos = pos + 1
  end
  return text:match("^[ \t]*()", pos)
end

--- End of a valid angle autolink, including its closing >.
function M.autolink_end(text, start)
  if text:sub(start, start) ~= "<" then return end
  local finish = text:find("[<>%z\1-\32\127]", start + 1)
  if not finish or text:sub(finish, finish) ~= ">" then return end
  local value = text:sub(start + 1, finish - 1)
  local scheme = value:match "^([A-Za-z][A-Za-z0-9.+-]*):"
  if scheme and #scheme >= 2 and #scheme <= 32 then return finish end
  local domain = value:match "^[A-Za-z0-9.!#$%%&'*+/=?^_`{|}~%-]+@(.+)$"
  if not domain or domain:find("..", 1, true) or domain:sub(-1) == "." then return end
  for label in domain:gmatch "[^.]+" do
    if #label > 63 or not label:match "^[A-Za-z0-9][A-Za-z0-9%-]*$" or not label:match "[A-Za-z0-9]$" then return end
  end
  if domain:sub(1, 1) ~= "." then return finish end
end

--- GFM URL punctuation is excluded only at the end; interior parentheses stay.
function M.trim_autolink(url)
  local previous
  repeat
    previous = url
    url = url:gsub("[?!.,:*_~]+$", ""):gsub("&[A-Za-z0-9]+;$", "")
    if url:sub(-1) == ")" then
      local _, opening = url:gsub("%(", "")
      local _, closing = url:gsub("%)", "")
      local excess = math.min(closing - opening, #(url:match "%)%)*$"))
      if excess > 0 then url = url:sub(1, #url - excess) end
    end
  until previous == url
  return url
end

local function www_end(text, start, source_label)
  local before = text:sub(1, start - 1)
  if source_label then before = source_label(before) end
  if before ~= "" and not before:sub(-1):find "[%s*_~(]" then return end
  -- A www segment inside an existing HTTP URL belongs to that URL.
  if before:match 'https?://[^%s<>"`]*$' then return end
  local url = M.trim_autolink(text:match("^[^%s<]+", start))
  local domain = url:match "^[A-Za-z0-9_.%-]+"
  if not domain or domain:find("..", 1, true) then return end
  local penultimate, last = domain:match "([^.]+)%.([^.]+)$"
  if not last or last:find("_", 1, true) or penultimate:find("_", 1, true) then return end
  return start + #url - 1
end

local function delimiter_end(text, delimiter, pos, failed)
  if failed and failed[delimiter] and pos >= failed[delimiter] then return end
  local _, finish = text:find(delimiter, pos, true)
  if failed and not finish then failed[delimiter] = pos end
  return finish
end

--- HTML and code have equal precedence: the first complete construct wins.
local function html_end(text, start, attributes, failed)
  local rest = text:sub(start, start + 8)
  if rest:sub(1, 5) == "<!-->" then return start + 4 end
  if rest:sub(1, 6) == "<!--->" then return start + 5 end
  for _, pair in ipairs { { "<!--", "-->" }, { "<?", "?>" }, { "<![CDATA[", "]]>" } } do
    if rest:sub(1, #pair[1]) == pair[1] then return delimiter_end(text, pair[2], start + #pair[1], failed) end
  end
  if text:match("^<![A-Za-z]", start) then return delimiter_end(text, ">", start + 3, failed) end
  local closing = text:match("^</[A-Za-z][A-Za-z0-9%-]*()", start)
  if closing then
    closing = skip_space(text, closing)
    if text:sub(closing, closing) == ">" then return closing end
    return
  end
  local pos = text:match("^<[A-Za-z][A-Za-z0-9%-]*()", start)
  if not pos then return end
  while pos <= #text do
    local next_pos = skip_space(text, pos)
    if text:sub(next_pos, next_pos) == ">" then return next_pos end
    if text:sub(next_pos, next_pos + 1) == "/>" then return next_pos + 1 end
    if next_pos == pos then return end
    local name_end = text:match("^[A-Za-z_:][A-Za-z0-9:._%-]*()", next_pos)
    if not name_end then return end
    local name = attributes and text:sub(next_pos, name_end - 1):lower()
    local value, quoted, value_first, value_last = true, false
    pos = skip_space(text, name_end)
    if text:sub(pos, pos) == "=" then
      pos = skip_space(text, pos + 1)
      local quote = text:sub(pos, pos)
      if quote == '"' or quote == "'" then
        local finish = delimiter_end(text, quote, pos + 1, failed)
        if not finish then return end
        value, quoted = text:sub(pos + 1, finish - 1), true
        value_first, value_last = pos + 1, finish - 1
        pos = finish + 1
      else
        local first = pos
        while pos <= #text and not text:sub(pos, pos):find "[%z \t\r\n\"'=<>`]" do
          pos = pos + 1
        end
        if pos == first then return end
        value = text:sub(first, pos - 1)
        value_first, value_last = first, pos - 1
      end
    else
      pos = name_end
    end
    if attributes and attributes[name] == nil then
      attributes[name] = { value = value, quoted = quoted, first = value_first, last = value_last }
    end
  end
end

--- Failed searches may be reused only for the same immutable source.
function M.html_end(text, start, failed)
  return html_end(text, start, nil, failed)
end

--- Read an actual attribute of the first complete opening tag, in source spelling.
--- Boolean attributes return true; duplicate names keep their first value.
---@return string|boolean? value
---@return boolean? quoted
---@return integer? first 1-based inclusive value start; nil for boolean attributes
---@return integer? last 1-based inclusive value end; first - 1 for an empty value
function M.html_attribute(tag, name)
  local attributes = {}
  if not html_end(tag, 1, attributes) then return end
  local attribute = attributes[name:lower()]
  if attribute then return attribute.value, attribute.quoted, attribute.first, attribute.last end
end

--- Iterate complete HTML tokens, keeping quoted attributes and comments opaque.
function M.html_tags(text, pos, failed)
  pos = pos or 1
  failed = failed or {}
  return function()
    while pos <= #text do
      local first = text:find("<", pos, true)
      if not first then return end
      local last = M.html_end(text, first, failed)
      pos = (last or first) + 1
      if last then return first, last, text:sub(first, last) end
    end
  end
end

--- Normalize an element name without changing case-sensitive attribute values.
function M.html_name(token)
  local closing, name = token:match "^<(/?)([A-Za-z][A-Za-z0-9%-]*)[%s/>]"
  if name then return name:lower(), closing == "/" end
end

--- Find a real closing tag outside attributes and comments.
function M.html_closing(text, name, start)
  name = name:lower()
  for first, last, token in M.html_tags(text, start) do
    local tag_name, closing = M.html_name(token)
    if closing and tag_name == name then return first, last end
  end
end

--- Index closers and quoted video sources once for the same immutable source.
--- Matching retains html_closing's first-following-closer semantics.
function M.html_closing_index(text)
  local closers, sources = {}, {}
  for first, last, token in M.html_tags(text) do
    local name, closing = M.html_name(token)
    if closing then
      closers[name] = closers[name] or {}
      closers[name][#closers[name] + 1] = { first, last }
    elseif name == "source" then
      local target, quoted = M.html_attribute(token, "src")
      if quoted then sources[#sources + 1] = { first, target } end
    end
  end
  local function following(ranges, start)
    local first, last = 1, #ranges
    while first <= last do
      local mid = math.floor((first + last) / 2)
      if ranges[mid][1] < (start or 1) then
        first = mid + 1
      else
        last = mid - 1
      end
    end
    return ranges[first]
  end
  return function(name, start)
    local range = following(closers[name:lower()] or {}, start)
    if range then return range[1], range[2] end
  end, function(start, finish)
    local range = following(sources, start)
    if range and range[1] < finish then return range[2] end
  end
end

--- Hide complete comment tokens while preserving tags and physical rows.
---@param sources? MdRender.SourceMap
function M.hide_html_comments(text, sources)
  local parts, pos = {}, 1
  local edits = sources and {}
  for first, last, token in M.html_tags(text) do
    parts[#parts + 1] = text:sub(pos, first - 1)
    local comment = token:sub(1, 4) == "<!--"
    parts[#parts + 1] = comment and token:gsub("[^\n]", "") or token
    if comment and sources then
      for start, finish in token:gmatch "()[^\n]+()" do
        edits[#edits + 1] = { first = first + start - 2, last = first + finish - 2 }
      end
    end
    pos = last + 1
  end
  parts[#parts + 1] = text:sub(pos)
  if sources then sources:replace(edits) end
  return table.concat(parts)
end

--- Existing supported HTML semantics use quoted href/src values.
---@return string? target
---@return integer? first 1-based inclusive value start in tag
---@return integer? last 1-based inclusive value end in tag
function M.html_target(tag)
  local name, closing = M.html_name(tag)
  if closing then return end
  local attribute = name == "a" and "href" or (name == "img" or name == "video") and "src"
  if attribute then
    local value, quoted, first, last = M.html_attribute(tag, attribute)
    if quoted then return value, first, last end
    if name == "video" then
      for start, _, token in M.html_tags(tag) do
        local source_name, source_closing = M.html_name(token)
        if source_name == "source" and not source_closing then
          value, quoted, first, last = M.html_attribute(token, "src")
          if quoted then return value, start + first - 1, start + last - 1 end
        end
      end
    end
  end
end

--- Resolve HTML entities in the source, keeping the standalone caption literal.
function M.html_image(tag)
  local src = M.html_target(tag)
  if not src then return end
  local alt, quoted = M.html_attribute(tag, "alt")
  if src:find("&", 1, true) then
    local is_url = require("md-render.image").is_url
    if is_url(src) then
      local decoded = require("md-render.character_references").decode(src, true)
      if is_url(decoded) then src = decoded end
    end
  end
  return src, quoted and alt or nil
end

--- First byte after a valid destination (angle delimiters included).
function M.destination_end(text, start)
  local pos = start
  if text:sub(pos, pos) == "<" then
    pos = pos + 1
    while pos <= #text and text:sub(pos, pos) ~= ">" do
      local c = text:sub(pos, pos)
      if c == "<" or c == "\n" or c == "\r" or c == "\0" then return end
      pos = pos + (escaped(text, pos) and 2 or 1)
    end
    if pos > #text then return end
    pos = pos + 1
  else
    local depth = 0
    while pos <= #text do
      local c = text:sub(pos, pos)
      if escaped(text, pos) then
        pos = pos + 2
      elseif c == "(" then
        depth = depth + 1
        pos = pos + 1
      elseif c == ")" then
        if depth == 0 then break end
        depth = depth - 1
        pos = pos + 1
      elseif text:byte(pos) == 127 then
        return
      elseif text:byte(pos) <= 32 then
        break
      else
        pos = pos + 1
      end
    end
    if depth ~= 0 then return end
  end
  return pos
end

--- First byte after a complete title, including its closing delimiter.
function M.title_end(text, start)
  local pos = start
  local delimiter = text:sub(pos, pos)
  if not (delimiter == '"' or delimiter == "'" or delimiter == "(") then return end
  local closing = delimiter == "(" and ")" or delimiter
  pos = pos + 1
  local title_start = pos
  while pos <= #text and text:sub(pos, pos) ~= closing do
    if delimiter == "(" and text:sub(pos, pos) == "(" then return end
    pos = pos + (escaped(text, pos) and 2 or 1)
  end
  if pos > #text then return end
  local title = text:sub(title_start, pos - 1):gsub("\r\n", "\n"):gsub("\r", "\n")
  if title:find "\n[ \t]*\n" then return end
  return pos + 1
end

--- Closing parenthesis of a valid inline link destination and optional title.
function M.link_end(text, start)
  if text:sub(start, start) ~= "(" then return end
  local dest_end = M.destination_end(text, skip_space(text, start + 1))
  if not dest_end then return end
  local pos = skip_space(text, dest_end)
  if text:sub(pos, pos) == ")" then return pos end
  if pos == dest_end then return end
  pos = M.title_end(text, pos)
  if not pos then return end
  pos = skip_space(text, pos)
  if text:sub(pos, pos) == ")" then return pos end
end

--- Decode only a validated destination; optional titles are outside its bounds.
function M.link_destination(text)
  local first = skip_space(text, 1)
  local last = M.destination_end(text, first)
  local destination = last and text:sub(first, last - 1) or ""
  if destination:sub(1, 1) == "<" then destination = destination:sub(2, -2) end
  return require("md-render.character_references").decode(destination)
end

local function index_runs(text, start)
  local runs, pos = {}, start
  while pos <= #text do
    local first, last = text:find("`+", pos)
    if not first then break end
    local ticks = last - first + 1
    runs[ticks] = runs[ticks] or { cursor = 1 }
    local matches = runs[ticks]
    matches[#matches + 1] = { start = first, finish = last }
    pos = last + 1
  end
  return runs
end

local function code_end(text, start, runs)
  local _, run_end = text:find("`+", start)
  local ticks = run_end - start + 1
  local matches = runs[ticks]
  if matches then
    -- Scan positions only move forward, so each candidate is visited once.
    while matches[matches.cursor] and matches[matches.cursor].start <= run_end do
      matches.cursor = matches.cursor + 1
    end
    local closing = matches[matches.cursor]
    if closing then return closing.finish, ticks, run_end end
  end
  return nil, ticks, run_end
end

function M.reference_end(text, start, source_label)
  if text:sub(start, start) ~= "[" then return end
  local pos = start + 1
  -- UTF-8 uses at most four bytes per character; include the closing bracket.
  -- Protected labels need restoration before the source character count below.
  while pos <= #text and (source_label or pos - start <= 4 * 999 + 1) do
    local c = text:sub(pos, pos)
    if escaped(text, pos) then
      pos = pos + 2
    elseif c == "]" then
      local label = text:sub(start + 1, pos - 1)
      if source_label then label = source_label(label) end
      if vim.fn.strchars(label) <= 999 then return pos end
      return
    elseif c == "[" then
      return
    else
      pos = pos + 1
    end
  end
end

--- Labels retain source escapes/entities; only case and label whitespace fold.
function M.normalize_reference_label(label)
  label = label:gsub("[ \t\r\n]+", " "):gsub("^ ", ""):gsub(" $", "")
  if not label:find "[\128-\255]" then return label:lower() end
  local exceptions = require "md-render.casefold"
  return (
    label:gsub("[%z\1-\127\194-\253][\128-\191]*", function(char)
      return exceptions[char] or vim.fn.tolower(char)
    end)
  )
end

--- Parse a complete definition at a line start; return its final newline byte.
--- The caller supplies one container at a time and owns block/code boundaries.
function M.reference_definition(text, start)
  local pos = text:match("^ ? ? ?()", start)
  local label_end = M.reference_end(text, pos)
  if not label_end or text:sub(label_end + 1, label_end + 1) ~= ":" then return end
  local label = text:sub(pos + 1, label_end - 1)
  if label:sub(1, 1) == "^" or label:find "\n[ \t]*\n" then return end
  label = M.normalize_reference_label(label)
  if label == "" then return end
  local dest_start = skip_space(text, label_end + 2)
  local dest_end = M.destination_end(text, dest_start)
  if not dest_end or dest_end == dest_start then return end
  local line_end = text:match("^[ \t]*()", dest_end)
  local destination_only = line_end > #text or text:sub(line_end, line_end) == "\n"
  pos = skip_space(text, dest_end)
  local title_end = pos > dest_end and M.title_end(text, pos)
  if title_end then
    title_end = text:match("^[ \t]*()", title_end)
    if title_end > #text or text:sub(title_end, title_end) == "\n" then
      return label, text:sub(dest_start, dest_end - 1), title_end
    end
  end
  if destination_only then return label, text:sub(dest_start, dest_end - 1), line_end end
end

-- Only image-only layouts consume Pandoc attributes. Match a complete list so
-- ordinary braces stay in the paragraph and quoted values can contain Markdown.
local image_attributes
do
  local P, S, R = vim.lpeg.P, vim.lpeg.S, vim.lpeg.R
  local space = S " \t"
  local name = (R("az", "AZ", "09", "\128\255") + S "_:.-") ^ 1
  local function quoted(delimiter)
    local escaped_char = P "\\" * (1 - S "\r\n")
    return P(delimiter) * (escaped_char + (1 - S(delimiter .. "\\\r\n"))) ^ 0 * delimiter
  end
  local value = quoted '"' + quoted "'" + (1 - S " \t\r\n{}\"'") ^ 1
  local attribute = S "#." * name + name * "=" * value
  image_attributes = P "{" * space ^ 0 * attribute * (space ^ 1 * attribute) ^ 0 * space ^ 0 * "}"
end

--- Scan one already-parsed paragraph; block boundaries are the caller's job.
local function scan(text, refs, request, source_label, bare_url)
  local spans, brackets, autolinks, invalid_destinations, hard_breaks = {}, {}, {}, {}, {}
  local standard_ranges, links, images = {}, {}, {}
  local wanted_link = request and request.link
  local labels = request and request.labels
  local attribute_ranges = request and request.attributes
  local link_labels, label_cursor, label_finish = nil, 1, 0
  local wiki_close
  local last_link_start = 0
  local runs
  local html_closing, html_source
  local failed_html = {}
  local autolink_finish = 0
  local has_angle_link = false
  local function note_angle_link()
    if #brackets > 0 then
      brackets[#brackets].angle_link = true
    else
      has_angle_link = true
    end
  end
  local function source_angle_link(bracket, last)
    if not source_label or not bracket or bracket.angle_link or bracket.source_start > last then return end
    -- A child reports its own angle ownership when it closes. Restore only
    -- the parent's direct fragments, not every growing ancestral label.
    local label = text:sub(bracket.source_start, last)
    local original = source_label(label)
    if original ~= label and original:find("<", 1, true) and scan(original, refs).has_angle_link then
      bracket.angle_link = true
    end
  end
  local pos = wanted_link or 1
  while pos <= #text do
    local c = text:sub(pos, pos)
    if escaped(text, pos) then
      pos = pos + 2
    elseif c == "`" then
      runs = runs or index_runs(text, pos)
      local finish, ticks, run_end = code_end(text, pos, runs)
      if finish then
        spans[#spans + 1] = { start = pos, finish = finish, ticks = ticks }
        standard_ranges[#standard_ranges + 1] = { start = pos, finish = finish }
      end
      pos = (finish or run_end) + 1
    elseif c == "<" then
      local finish = M.autolink_end(text, pos)
      local angle_link = finish ~= nil
      if finish then
        autolinks[#autolinks + 1] = { start = pos, finish = finish, angle = true }
        note_angle_link()
      end
      finish = finish or M.html_end(text, pos, failed_html)
      if finish then
        local tag = text:sub(pos, finish)
        local tag_name, closing = M.html_name(tag)
        local target
        if tag_name == "img" and request and request.html_images then
          local src, alt = M.html_image(tag)
          target = src
          if src and src ~= "" then images[#images + 1] = { start = pos, finish = finish, src = src, alt = alt } end
        else
          target = angle_link or M.html_target(tag)
        end
        if (tag_name == "a" or tag_name == "video") and not closing and not html_closing then
          html_closing, html_source = M.html_closing_index(text)
        end
        if tag_name == "a" and not closing and not html_closing("a", finish + 1) then target = nil end
        if tag_name == "video" and not closing then
          local video_start = html_closing("video", finish + 1)
          target = video_start and (target or html_source(finish + 1, video_start)) or nil
        end
        standard_ranges[#standard_ranges + 1] =
          { start = pos, finish = finish, link = target ~= nil or nil, html = not angle_link or nil }
      end
      pos = (finish or pos) + 1
    elseif
      not wanted_link
      and not labels
      and (text:sub(pos, pos + 3) == "www." or (bare_url and text:match("^https?://", pos)))
    then
      -- Hard-break ownership reuses Markdown's established HTTP matcher.
      local url = bare_url and text:match("^https?://", pos) and bare_url(pos)
      local finish = url and pos + #url - 1 or www_end(text, pos, source_label)
      -- Autolinks apply to text nodes, never a resolved link/image label.
      -- Index future label ownership once, instead of rescanning the suffix
      -- for every unmatched opener. Candidates then advance one range cursor.
      if finish and #brackets > 0 then
        if not link_labels then
          link_labels = scan(text, refs, { labels = {} }, source_label).labels
          table.sort(link_labels, function(a, b)
            return a.start < b.start
          end)
        end
        while link_labels[label_cursor] and link_labels[label_cursor].start <= pos do
          label_finish = math.max(label_finish, link_labels[label_cursor].finish)
          label_cursor = label_cursor + 1
        end
        if pos <= label_finish then finish = nil end
      end
      if finish then
        autolink_finish = finish
        if not url then autolinks[#autolinks + 1] = { start = pos, finish = finish } end
      end
      pos = (finish or pos) + 1
    elseif text:sub(pos, pos + 1) == "%%" then
      -- Obsidian comments, like HTML comments, cannot open code spans.
      local finish = text:find("%%", pos + 2, true)
      pos = finish and finish + 2 or pos + 2
    elseif c == "\n" then
      local first = pos
      while text:sub(first - 1, first - 1) == " " and first > 1 do
        first = first - 1
      end
      if pos - first < 2 then
        local slash = pos
        while text:sub(slash - 1, slash - 1) == "\\" and slash > 1 do
          slash = slash - 1
        end
        first = (pos - slash) % 2 == 1 and pos - 1 or pos
      end
      if first > autolink_finish and first < pos and pos < #text then
        hard_breaks[#hard_breaks + 1] = { start = first, finish = pos }
      end
      pos = pos + 1
    elseif c == "[" or text:sub(pos, pos + 1) == "![" then
      -- Ancestors were marked when their immediate child opened.
      if #brackets > 0 then
        source_angle_link(brackets[#brackets], pos - 1)
        brackets[#brackets].nested = true
      end
      local image_marker = c == "!"
      -- link_bounds() starts at [, so recover a preceding unescaped image marker.
      local preceding_escape = wanted_link == pos and text:sub(1, pos - 1):match "(\\*)!$" or nil
      local image = image_marker or (preceding_escape ~= nil and #preceding_escape % 2 == 0)
      brackets[#brackets + 1] = {
        start = pos + (image_marker and 1 or 0),
        source_start = pos + (image_marker and 2 or 1),
        image = image,
        last_link_start = last_link_start,
      }
      local start = brackets[#brackets].start
      if labels and text:sub(start, start + 1) == "[[" then
        if not wiki_close or wiki_close < start + 2 then wiki_close = text:find("]]", start + 2, true) or #text + 1 end
        if wiki_close <= #text then labels[#labels + 1] = { start = start, finish = wiki_close + 1 } end
      end
      pos = pos + (image_marker and 2 or 1)
    elseif c == "]" and #brackets > 0 then
      local bracket = table.remove(brackets)
      source_angle_link(bracket, pos - 1)
      local active = bracket.image or (bracket.start > last_link_start and not bracket.angle_link)
      local finish = active and M.link_end(text, pos + 1) or nil
      if not finish and text:sub(pos + 1, pos + 1) == "(" then
        invalid_destinations[#invalid_destinations + 1] = pos + 1
      end
      local matched = finish ~= nil
      local url
      if active and not matched and refs then
        local ref_end = M.reference_end(text, pos + 1, source_label)
        local label = ref_end and text:sub(pos + 2, ref_end - 1)
        if not label or label == "" then label = not bracket.nested and text:sub(bracket.start + 1, pos - 1) or nil end
        if label then
          label = source_label and source_label(label) or label
          if vim.fn.strchars(label) <= 999 then url = refs[M.normalize_reference_label(label)] end
        end
        matched = url ~= nil
        if matched then finish = ref_end or pos end
      end
      -- Images may contain links in their description; a valid image consumes
      -- that ownership, while literal brackets leave the inner autolink active.
      if bracket.angle_link and not (bracket.image and matched) then note_angle_link() end
      if matched and bracket.image then last_link_start = bracket.last_link_start end
      if wanted_link == bracket.start then
        return { code_spans = spans, suffix_start = matched and pos + 1 or nil, link_end = finish, reference_url = url }
      end
      if matched then
        links[bracket.start] =
          { start = bracket.start, suffix_start = pos + 1, finish = finish, url = url, image = bracket.image }
        local media
        if bracket.image then
          local destination = text:sub(pos + 2, finish - 1)
          media = {
            start = bracket.start - 1,
            finish = finish,
            label_start = bracket.start + 1,
            label_end = pos - 1,
            src = url or M.link_destination(source_label and source_label(destination) or destination),
          }
          images[#images + 1] = media
          links[bracket.start].media = media
        else
          local child = links[bracket.start + 2]
          local image = child and child.media
          if image and (image.attributes_end or image.finish) == pos - 1 then
            local destination = text:sub(pos + 2, finish - 1)
            image.href = url or M.link_destination(source_label and source_label(destination) or destination)
            image.outer_start, image.outer_finish = bracket.start, finish
            media = image
          end
        end
        if attribute_ranges and media then
          local after = image_attributes:match(text, finish + 1)
          if after then attribute_ranges[#attribute_ranges + 1] = { finish + 1, after - 1 } end
          media.attributes_end = after and after - 1
          finish = media.attributes_end or finish
        end
        if labels then labels[#labels + 1] = { start = bracket.start, finish = pos } end
        standard_ranges[#standard_ranges + 1] = {
          start = bracket.start - (bracket.image and 1 or 0),
          finish = finish,
          link = true,
        }
      end
      if matched and not bracket.image then
        -- Only earlier link openers become inactive; images may contain links.
        last_link_start = bracket.start
      end
      if #brackets > 0 then brackets[#brackets].source_start = (finish or pos) + 1 end
      pos = (finish or pos) + 1
    else
      pos = pos + 1
    end
  end
  for _, bracket in ipairs(brackets) do
    if bracket.angle_link then has_angle_link = true end
  end
  table.sort(images, function(a, b)
    return a.start < b.start
  end)
  local visible_images = {}
  for _, image in ipairs(images) do
    local previous = visible_images[#visible_images]
    if not previous or image.start > previous.finish then visible_images[#visible_images + 1] = image end
  end
  return {
    code_spans = spans,
    autolinks = autolinks,
    invalid_destinations = invalid_destinations,
    hard_breaks = hard_breaks,
    has_angle_link = has_angle_link,
    standard_ranges = standard_ranges,
    links = links,
    images = visible_images,
    labels = labels,
  }
end

--- Index one immutable paragraph; callers discard it after transforming bytes.
function M.scan(text, ref_links, source_label)
  return scan(text, ref_links, nil, source_label)
end

--- Existing block media layouts apply only when images are the sole content.
---@param html_images? boolean include HTML tags alongside Markdown images
---@return table[]? images occurrences in original source coordinates
---@return table[]? attributes inclusive byte ranges omitted when measuring a single-image table cell
function M.image_line(text, ref_links, html_images)
  if not text:find("![", 1, true) and not (html_images and text:find "<[iI][mM][gG]%s") then return end
  local attribute_ranges = text:find("{", 1, true) and {}
  local images = scan(text, ref_links, { attributes = attribute_ranges, html_images = html_images }).images
  if #images == 0 then return end
  local pos = 1
  for _, image in ipairs(images) do
    local between = text:sub(pos, (image.outer_start or image.start) - 1)
    if not M.hide_html_comments(between):match "^%s*$" then return end
    pos = (image.attributes_end or image.outer_finish or image.finish) + 1
  end
  if M.hide_html_comments(text:sub(pos)):match "^%s*$" then return images, attribute_ranges end
end

--- Hard breaks belong to text nodes, never code, HTML or valid link suffixes.
function M.hard_breaks(text, ref_links, source_label, bare_url)
  if not text:find("\n", 1, true) then return {} end
  return scan(text, ref_links, nil, source_label, bare_url).hard_breaks
end

-- HTML raw text and RCDATA contain no child tags. In particular, pre and code
-- still allow real br elements even though pre can open a Markdown HTML block.
local TEXT_ELEMENTS = {
  script = true,
  style = true,
  textarea = true,
  title = true,
  iframe = true,
  noembed = true,
  noframes = true,
  xmp = true,
}

--- Track literal containers while walking one HTML source in document order.
function M.media_literal()
  local owner, depth
  return function(name, closing)
    if owner then
      if name == owner then
        depth = depth + (closing and -1 or 1)
        if depth == 0 then owner = nil end
      end
      return true
    end
    if not closing and (TEXT_ELEMENTS[name] or name == "pre" or name == "code" or name == "template") then
      owner, depth = name, 1
      return true
    end
  end
end

--- Visit real elements outside raw text, Markdown destinations and image descriptions.
function M.each_html_element(text, parsed, callback)
  local text_element
  local function visit(first, last, token)
    local name, closing = M.html_name(token)
    if text_element then
      if closing and name == text_element then text_element = nil end
    elseif not closing and TEXT_ELEMENTS[name] then
      text_element = name
    else
      callback(first, last, token, name, closing)
    end
  end
  if not parsed then
    for first, last, token in M.html_tags(text) do
      visit(first, last, token)
    end
    return
  end
  local i = 1
  for _, range in ipairs(parsed.standard_ranges) do
    if range.html then
      while parsed.images[i] and parsed.images[i].finish < range.start do
        i = i + 1
      end
      if not parsed.images[i] or parsed.images[i].start > range.start then
        visit(range.start, range.finish, text:sub(range.start, range.finish))
      end
    end
  end
end

--- Keep breaks inside link labels, but never in destinations or image descriptions.
--- Raw HTML cells have no Markdown label resolver or Markdown escapes.
function M.table_breaks(text, ref_links, source_label)
  local ranges = {}
  if not text:find "</?[bB][rR][%s/>]" then return ranges end
  local parsed = source_label and scan(text, ref_links, nil, source_label)
  M.each_html_element(text, parsed, function(first, last, _, name)
    if name == "br" then ranges[#ranges + 1] = { start = first, finish = last } end
  end)
  return ranges
end

--- Source-literal autolinks follow the shared escape, code, comment and link precedence.
function M.autolinks(text, ref_links, source_label)
  if not text:find("<", 1, true) and not text:find("www.", 1, true) then return {} end
  return scan(text, ref_links, nil, source_label).autolinks
end

--- Raw, matched code ranges: 1-based inclusive byte offsets and delimiter length.
function M.code_spans(text, ref_links)
  if not text:find("`", 1, true) then return {} end
  return scan(text, ref_links).code_spans
end

--- The same label/code boundaries used by whitespace and link rendering.
---@return integer? suffix_start 1-based byte after the closing label bracket
---@return integer? finish 1-based inclusive end of the whole link
---@return string? reference_url decoded destination for a resolved reference
function M.link_bounds(text, start, ref_links, source_label, links)
  if links then
    local link = links[start]
    if link then return link.suffix_start, link.finish, link.url end
    return
  end
  local result = scan(text, ref_links, { link = start }, source_label)
  return result.suffix_start, result.link_end, result.reference_url
end

--- Standard code/link/image and HTML/autolink ownership, including nested labels.
--- Return disjoint 1-based inclusive ranges; an outer image/link owns its label.
function M.standard_ranges(text, ref_links, source_label, parsed)
  if not text:find "[`<%[]" then return {} end
  local ranges = (parsed or scan(text, ref_links, nil, source_label)).standard_ranges
  table.sort(ranges, function(a, b)
    return a.start < b.start or (a.start == b.start and a.finish > b.finish)
  end)
  local owners = {}
  for _, range in ipairs(ranges) do
    local previous = owners[#owners]
    if previous and range.start <= previous.finish then
      previous.finish = math.max(previous.finish, range.finish)
    else
      owners[#owners + 1] = range
    end
  end
  return owners
end

--- Standard targets anywhere in an extension compete; code/HTML only own its target bytes.
--- All three positions are 1-based inclusive source byte offsets.
function M.extension_owned(ranges, first, last, target_end)
  for _, range in ipairs(ranges) do
    if range.start <= last and range.finish >= first and (range.link or range.start <= target_end) then return true end
  end
  return false
end

--- Pick a marker absent from the source, even after source fragments are joined.
--- The common case requires only one search; collisions use a character set.
function M.token_prefix(text, codepoint)
  local marker = vim.fn.nr2char(codepoint)
  if not text:find(marker, 1, true) then return marker end
  local used = {}
  for char in text:gmatch "[\240-\244][\128-\191]+" do
    used[char] = true
  end
  for cp = codepoint + 1, 0x10FFFD do
    if cp <= 0xFFFFD or cp >= 0x100000 then
      marker = vim.fn.nr2char(cp)
      if not used[marker] then return marker end
    end
  end
  -- A source containing every remaining PUA character can still be protected:
  -- it cannot contain or synthesize more copies than its total source count.
  marker = vim.fn.nr2char(codepoint)
  local _, count = text:gsub(marker, "")
  return marker:rep(count + 1)
end

--- A rejected source destination cannot become valid after comments disappear.
--- Protect only its opening parenthesis, preserving bracket/reference ownership.
---@param sources? MdRender.SourceMap
function M.protect_invalid_destinations(text, ref_links, source_label, sources)
  if not text:find("](", 1, true) then return text, {} end
  local positions = scan(text, ref_links, nil, source_label).invalid_destinations
  if #positions == 0 then return text, {} end
  local invalid, spans = {}, {}
  for _, pos in ipairs(positions) do
    invalid[pos] = true
  end
  local prefix = M.token_prefix(text .. (source_label and source_label(text) or ""), 0xF1006)
  local edits = sources and {}
  local protected = text:gsub("()%(", function(pos)
    if not invalid[pos] then return "(" end
    local placeholder = prefix .. (#spans + 1) .. "\u{F1007}"
    local span = { placeholder = placeholder, content = "(", raw = "(" }
    spans[#spans + 1] = span
    if sources then sources:protect(edits, span, pos - 1, pos) end
    return placeholder
  end)
  if sources then sources:replace(edits) end
  return protected, spans
end

--- Protect code before display whitespace, comments, escapes, or entities change.
---@param sources? MdRender.SourceMap
function M.protect_code(text, ref_links, sources)
  if not text:find("`", 1, true) then return text, {} end
  local spans, parts, pos = {}, {}, 1
  local edits = sources and {}
  local prefix = M.token_prefix(text, 0xF1000)
  for _, range in ipairs(M.code_spans(text, ref_links)) do
    local content = text:sub(range.start + range.ticks, range.finish - range.ticks)
    local content_sources = sources and sources:slice(range.start + range.ticks - 1, range.finish - range.ticks)
    if content_sources then
      local cr_edits = {}
      for first in content:gmatch "()\r\n" do
        cr_edits[#cr_edits + 1] = { first = first - 1, last = first }
      end
      content_sources:replace(cr_edits)
    end
    content = content:gsub("\r\n", "\n"):gsub("[\r\n]", " ")
    if content:sub(1, 1) == " " and content:sub(-1) == " " and content:find "[^ ]" then
      if content_sources then content_sources = content_sources:slice(1, #content - 1) end
      content = content:sub(2, -2)
    end
    local placeholder = prefix .. (#spans + 1) .. "\u{F1001}"
    local span = { placeholder = placeholder, content = content, raw = text:sub(range.start, range.finish) }
    spans[#spans + 1] = span
    if sources then sources:protect(edits, span, range.start - 1, range.finish, content_sources) end
    parts[#parts + 1] = text:sub(pos, range.start - 1)
    parts[#parts + 1] = placeholder
    pos = range.finish + 1
  end
  parts[#parts + 1] = text:sub(pos)
  if sources then sources:replace(edits) end
  return table.concat(parts), spans
end

return M
