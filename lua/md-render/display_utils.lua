local UrlHover = require "md-render.url_hover"
local Links = require "md-render.links"
local async = require "md-render.async"

local cover = require "md-render.cover"

local M = {}

--- Text-area width after number, sign, fold and status columns.
---@param win integer
---@return integer
function M.usable_win_width(win)
  local info = vim.fn.getwininfo(win)[1]
  return math.max(1, vim.api.nvim_win_get_width(win) - (info and info.textoff or 0))
end

--- Locate the visible content when its rendered row has an ambiguous source.
---@param line integer 1-indexed source row
---@return integer? row, integer? col 1-indexed rendered row and 0-indexed byte
function M.preferred_source_position(content, line)
  local row = content.preferred_source_rows and content.preferred_source_rows[line]
    or content.footnote_rows and content.footnote_rows[line]
  if not row then return end
  local point = content.heading_positions and content.heading_positions[row]
  if point and point.sources then
    for _, run in ipairs(point.sources.runs) do
      if run.source_line == line and run.col < point.length then return row, point.col + run.col end
    end
  end
  return row, 0
end

--- Center a picker grep hit on its rendered line.
---@param win integer
---@param line integer
function M.scroll_to_picker_line(win, line, content)
  local map = content.source_line_map
  if not map then return end
  local target, col = M.preferred_source_position(content, line)
  if not target then
    target = 1
    while target < #map and map[target] < line do
      target = target + 1
    end
  end
  target = math.min(target, vim.api.nvim_buf_line_count(vim.api.nvim_win_get_buf(win)))
  local top = math.max(1, target - math.floor(vim.api.nvim_win_get_height(win) / 2))
  vim.api.nvim_win_call(win, function()
    vim.fn.winrestview { topline = top }
  end)
  vim.api.nvim_win_set_cursor(win, { target, col or 0 })
end

local function show_image_error(buf, ns, placement, reason)
  local count = vim.api.nvim_buf_line_count(buf)
  if placement.line >= count then return end
  local row = math.min(placement.line + math.floor((placement.rows or 1) / 2), count - 1)
  local line = vim.api.nvim_buf_get_lines(buf, row, row + 1, false)[1]
  local pending = placement.mermaid_source
    or placement.plantuml_source
    or placement.src_url
    or line:find "Loading %w+%.%.%."
    or line:find "Rendering %w+ diagram%.%.%."
  local columns = placement.cols or 50
  local width, prefix = columns, ""
  local col
  if pending and not placement.cell_cols then
    -- The source fields identify the reserved progress row even after clipping.
    local start = vim.fn.match(line, "\\%" .. ((placement.col or 0) + 1) .. "v")
    prefix = line:sub(1, start >= 0 and start or #line)
    col = 0
    width = math.max(width, vim.fn.strdisplaywidth(line) - vim.fn.strdisplaywidth(prefix))
  else
    row = placement.line
    line = vim.api.nvim_buf_get_lines(buf, row, row + 1, false)[1]
    col = vim.fn.match(line, "\\%" .. ((placement.col or 0) + 1) .. "v")
    if col < 0 then
      col = #line
      prefix = string.rep(" ", math.max(0, (placement.col or 0) - vim.fn.strdisplaywidth(line)))
    end
  end
  width = math.max(1, width)
  local start = vim.fn.strdisplaywidth(line:sub(1, col) .. prefix)
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    local info = vim.fn.getwininfo(win)[1]
    columns = math.min(columns, math.max(1, info.width - info.textoff - start))
  end
  local failed = placement.video and "Video failed" or "Image failed"
  local status = reason and (failed .. ": " .. reason) or (failed .. "; see :messages and :checkhealth md-render")
  if #status > columns then status = reason or (failed .. "; :messages") end
  if #status > columns then status = failed end
  if #status > columns then status = "Failed" end
  if #status > columns then status = "!" end
  vim.api.nvim_buf_set_extmark(buf, ns, row, col, {
    virt_text = { { prefix .. status .. string.rep(" ", width - #status), "ErrorMsg" } },
    virt_text_pos = "overlay",
    virt_text_repeat_linebreak = pending ~= nil and not placement.cell_cols or false,
    priority = vim.hl.priorities.user,
  })
end

--- Overlay a failure using the target buffer's display options, even after an async callback.
---@param reason? string short download diagnostic
function M.show_image_error(buf, ns, placement, reason)
  vim.api.nvim_buf_call(buf, function()
    show_image_error(buf, ns, placement, reason)
  end)
end

--- Mouse coordinates shared by preview clicks and URL hover.
function M.getmousepos(release)
  local mouse = vim.fn.getmousepos()
  for _, name in ipairs { "md-render.heading_image", "md-render.text_size" } do
    local headings = package.loaded[name]
    if headings and headings.mouse_position then
      local position, projected = headings.mouse_position(mouse)
      if release and headings.release_mouse(mouse.winid) then
        -- A coalesced drag must never become a link click.
        return vim.tbl_extend("force", position, { line = 0, column = 0 }), projected
      end
      if projected then return position, true end
    end
  end
  return mouse
end

--- Terminal overlays must leave floating UI, including its border, to Neovim.
M.floating_rects = cover.rects

function M.covered_by_float(rect, floats)
  for _, other in ipairs(floats) do
    if
      rect.top <= other.bottom
      and rect.bottom >= other.top
      and rect.left <= other.right
      and rect.right >= other.left
    then
      return true
    end
  end
  return false
end

local _osc8_supported = nil

local function is_wezterm()
  return vim.env.TERM_PROGRAM == "WezTerm" or vim.env.WEZTERM_EXECUTABLE ~= nil
end

--- Check if the terminal supports OSC 8 hyperlinks
---@return boolean
function M.supports_osc8()
  if _osc8_supported ~= nil then return _osc8_supported end

  local term = vim.env.TERM_PROGRAM
  if term then
    local osc8_terminals = {
      ["iTerm.app"] = true,
      ["WezTerm"] = true,
      ["kitty"] = true,
      ["foot"] = true,
      ["contour"] = true,
      ["rio"] = true,
      ["alacritty"] = true,
      ["ghostty"] = true,
    }
    if osc8_terminals[term] then
      _osc8_supported = true
      return true
    end
  end

  -- VTE-based terminals (GNOME Terminal, etc.)
  if vim.env.VTE_VERSION then
    _osc8_supported = true
    return true
  end

  -- Windows Terminal
  if vim.env.WT_SESSION then
    _osc8_supported = true
    return true
  end

  -- Fallback: detect via terminal-specific env vars
  if vim.env.KITTY_WINDOW_ID or vim.env.GHOSTTY_RESOURCES_DIR or vim.env.WEZTERM_EXECUTABLE then
    _osc8_supported = true
    return true
  end

  _osc8_supported = false
  return false
end

function M.reset_osc8_cache()
  _osc8_supported = nil
end

-- Common info-string aliases that don't match a treesitter parser name directly.
-- nvim-treesitter "main" branch and bare Neovim register no defaults, so without
-- this table fenced blocks tagged ```sh / ```js / ... silently lose highlighting.
-- Users can add more via vim.treesitter.language.register() — that path is tried
-- first via vim.treesitter.language.get_lang().
local LANG_ALIASES = {
  sh = "bash",
  shell = "bash",
  shellscript = "bash",
  zsh = "bash",
  js = "javascript",
  jsx = "javascript",
  ts = "typescript",
  py = "python",
  rb = "ruby",
  rs = "rust",
  yml = "yaml",
  md = "markdown",
  ps1 = "powershell",
}

--- Resolve a fenced-block info string to a treesitter parser name.
---@param name string
---@return string
local function resolve_lang(name)
  local lower = name:lower()
  local registered = vim.treesitter.language.get_lang(lower)
  if registered and registered ~= lower then return registered end
  return LANG_ALIASES[lower] or lower
end

M._resolve_lang = resolve_lang
M._LANG_ALIASES = LANG_ALIASES

--- Apply treesitter syntax highlighting to code blocks
---@param buf integer
---@param ns integer
---@param content MdRender.Content
---@param previous? integer[] Syntax extmarks to replace within the shared render namespace
---@return integer[] marks
function M.apply_treesitter_highlights(buf, ns, content, previous)
  for _, id in ipairs(previous or {}) do
    vim.api.nvim_buf_del_extmark(buf, ns, id)
  end
  local marks = {}
  for _, block in ipairs(content.code_blocks or {}) do
    local prefix_len = block.prefix_len or 0
    local code_lines
    if block.source_lines then
      -- Use original non-truncated lines for accurate treesitter parsing
      code_lines = block.source_lines
    else
      code_lines = {}
      for i = block.start_line, block.end_line do
        local line = content.lines[i + 1] or ""
        table.insert(code_lines, line:sub(prefix_len + 1))
      end
    end
    local code_text = table.concat(code_lines, "\n")

    local lang = resolve_lang(block.language)

    local ok, parser = pcall(vim.treesitter.get_string_parser, code_text, lang)
    if not ok or not parser then goto continue end

    local trees = parser:parse()
    if not trees or #trees == 0 then goto continue end

    local query = vim.treesitter.query.get(lang, "highlights")
    if not query then goto continue end

    for id, node in query:iter_captures(trees[1]:root(), code_text) do
      local name = query.captures[id]
      local sr, sc, er, ec = node:range()
      local buf_sr = block.start_line + sr
      local buf_sc = sc + prefix_len
      local buf_er = block.start_line + er
      local buf_ec = ec + prefix_len

      -- Clamp to actual line lengths to handle truncated lines correctly.
      local start_line_text = content.lines[buf_sr + 1]
      if start_line_text and buf_sc > #start_line_text then
        if buf_sr == buf_er then goto skip_capture end
        buf_sr = buf_sr + 1
        buf_sc = prefix_len
      end

      local end_line_text = content.lines[buf_er + 1]
      if end_line_text and buf_ec > #end_line_text then buf_ec = #end_line_text end

      local placed, mark = pcall(vim.api.nvim_buf_set_extmark, buf, ns, buf_sr, buf_sc, {
        end_row = buf_er,
        end_col = buf_ec,
        hl_group = "@" .. name .. "." .. lang,
        priority = 4200,
      })
      if placed then marks[#marks + 1] = mark end
      ::skip_capture::
    end

    ::continue::
  end
  return marks
end

--- Keep the same source passage and heading character when reflow changes rows.
function M.remap_view(view, old, new)
  local function row_at(row)
    local source = old.source_line_map[row]
    if not source then return math.min(row, #new.lines) end
    local first = row
    while first > 1 and old.source_line_map[first - 1] == source do
      first = first - 1
    end
    local target, last
    for index, value in ipairs(new.source_line_map) do
      if value == source then
        target, last = target or index, index
      end
    end
    return target and math.min(target + row - first, last) or math.min(row, #new.lines)
  end
  local position = (old.heading_positions or {})[view.lnum]
  local source = old.source_line_map[view.lnum]
  view.lnum, view.topline = row_at(view.lnum), row_at(view.topline)
  if position and view.col >= position.col then
    local byte = position.byte + view.col - position.col
    for row, point in pairs(new.heading_positions or {}) do
      if new.source_line_map[row] == source and byte >= point.byte and byte < point.byte + point.length then
        view.lnum, view.col = row, point.col + byte - point.byte
        break
      end
    end
  end
  view.col = math.min(view.col, #(new.lines[view.lnum] or ""))
  return view
end

-- Links supply the base color. A tag or formula inside the label keeps
-- its own colors, just like a mark or code span.
local container_layer = { MdRenderTag = 2, MdRenderMath = 3, MdRenderHighlight = 4, MdRenderInlineCode = 5 }
function M.container_heading_styles(groups)
  local layers = { {}, {}, {}, {}, {} }
  for _, group in ipairs(groups) do
    local layer = layers[container_layer[group.hl] or 1]
    layer[#layer + 1] = group
  end
  for i = 2, #layers do
    vim.list_extend(layers[1], layers[i])
  end
  return layers[1]
end

-- :hi! link can retain default=true. Remember the targets we requested,
-- not the links already present when a preview is reopened.
local default_links = {}
function M.set_inline_default(name, style)
  default_links[name:lower()] = style.link and style.link:lower()
  style.default = true
  vim.api.nvim_set_hl(0, name, style)
end

-- Cache resolved colors only for one redraw.
function M.container_colors()
  return vim.defaulttable(function(name)
    local source = vim.api.nvim_get_hl(0, { name = name, create = false })
    local hl = source.link and vim.api.nvim_get_hl(0, { name = name, link = false }) or source
    -- Extmarks use the spelling from the first definition. Names are case-insensitive.
    local key = name:lower()
    local default = source.default and (not source.link or source.link:lower() == default_links[key])
    local heading = key:match "^mdrenderh%d$" ~= nil
    local link = key:match "^mdrenderlink" ~= nil
    local label = key == "mdrendermath" or key == "mdrendertag"
    return {
      style = hl,
      heading = heading,
      link = link,
      label = label,
      paired = hl.fg and hl.bg and (heading or link or not default),
      inherits = not hl.bg and default and (heading or link or label),
    }
  end)
end

-- Apply the link cue last so a nested style inheriting a nocombine pair
-- cannot erase it. Explicit link styles keep their own underline setting.
function M.inherited_style(colors, block, heading, name, link)
  local target = colors[name]
  local parent = (target.label and link) or (heading and colors[heading].paired and heading) or block
  if not colors[parent].paired then return end
  -- The URL supplies the color in body text. Heading footnotes use Special.
  local inherits = target.inherits or (heading and name:lower() == "special" and not target.style.bg)
  local underline = target.link and (inherits or target.style.underline)
  return inherits and parent, underline and "MdRenderLinkUnderline"
end

-- Unlike OSC runs, a paragraph's link and label can have different extents.
local function enclosing_link(links, mark)
  if not links then return end
  for _, link in ipairs(links) do
    if link[3] <= mark[3] and mark[4].end_col <= link[4].end_col then return link[4].hl_group end
  end
end

local ns_color = vim.api.nvim_create_namespace "md_render_container_color"
local function overlay(buf, mark, name, priority)
  vim.api.nvim_buf_set_extmark(buf, ns_color, mark[2], mark[3], {
    hl_group = name,
    ephemeral = true,
    end_col = mark[4].end_col,
    priority = priority,
  })
end

-- Only inspect visible marks when the document actually uses a color pair.
-- The ordinary preview and OSC 66 both consult the same group names.
local colors
vim.api.nvim_set_decoration_provider(ns_color, {
  on_win = function(_, _, buf)
    local groups = vim.b[buf].md_render_color_groups
    if not groups then return false end
    colors = M.container_colors()
    for name in pairs(groups) do
      if colors[name].paired then return true end
    end
    return false
  end,
  on_range = function(_, _, buf, first, _, last, col)
    if col == 0 then last = last - 1 end
    if last < first then return end
    local marks = vim.api.nvim_buf_get_extmarks(
      buf,
      vim.b[buf].md_render_box_ns,
      { first, 0 },
      { last, -1 },
      { details = true, type = "highlight" }
    )
    local blocks, headings, links = {}, {}, {}
    for _, mark in ipairs(marks) do
      local row, style = mark[2], mark[4]
      if style.hl_eol then blocks[row] = style.hl_group end
      if type(style.hl_group) == "string" then
        local color = colors[style.hl_group]
        if color.heading then headings[row] = style.hl_group end
        if color.link and color.paired then
          links[row] = links[row] or {}
          table.insert(links[row], mark)
        end
      end
    end
    for _, mark in ipairs(marks) do
      local row, style = mark[2], mark[4]
      if blocks[row] and type(style.hl_group) == "string" then
        local link = colors[style.hl_group].label and enclosing_link(links[row], mark)
        local parent, underline = M.inherited_style(colors, blocks[row], headings[row], style.hl_group, link)
        if parent then overlay(buf, mark, parent, style.priority + 1) end
        if underline then overlay(buf, mark, underline, vim.hl.priorities.user - 1) end
      end
    end
  end,
})

-- Leave one priority for the inherited color before the next inline layer.
local function boxed_priority(layer)
  return vim.hl.priorities.treesitter + 2 * layer
end

--- Stack overlapping heading styles in document order, below user highlights.
local function apply_heading_highlights(buf, ns, row, groups, length, block)
  local boundaries = {}
  for _, group in ipairs(groups) do
    boundaries[#boundaries + 1] = group.col
    boundaries[#boundaries + 1] = group.end_col == -1 and length or math.min(group.end_col, length)
  end
  table.sort(boundaries)
  for i = 2, #boundaries do
    local first, last = boundaries[i - 1], boundaries[i]
    if first < last then
      local stack, seen = {}, {}
      for index = #groups, 1, -1 do
        local group = groups[index]
        local key = group.hl
        if not seen[key] and group.col <= first and (group.end_col == -1 or group.end_col >= last) then
          table.insert(stack, 1, group)
          seen[key] = true
        end
      end
      -- Give every layer its own priority below user feedback.
      for layer, group in ipairs(stack) do
        vim.api.nvim_buf_set_extmark(buf, ns, row, first, {
          end_col = last,
          hl_group = group.hl,
          priority = block and boxed_priority(layer) or vim.hl.priorities.treesitter + layer,
        })
      end
    end
  end
end

-- Both full rebuilds and single-row edits install the same extmarks.
function M.apply_inline_marks(buf, ns, content, offset, only)
  local blocks, groups = {}, {}
  for _, info in ipairs(content.highlights) do
    local line = info.line
    local text = content.lines[line + 1]
    if text and (not only or only == line) then
      local last = info.groups[#info.groups]
      local block = last and last.hl_eol and last.hl
      if block then
        blocks[line] = block
        groups[block] = true
      end
      local stack = content.heading_lines and content.heading_lines[line] and {}
      for _, group in ipairs(info.groups) do
        if block and (group.hl:match "^MdRenderLink" or group.hl:match "^MdRenderH%d$") then groups[group.hl] = true end
        -- Keep whole-line backgrounds intact, including nested borders.
        if stack and not group.hl_eol then
          stack[#stack + 1] = group
        else
          local priority
          if group.hl_eol or group.hl == "MdRenderDetailsBg" then
            priority = vim.hl.priorities.syntax
          elseif block then
            priority = boxed_priority(container_layer[group.hl] or 0)
          end
          vim.api.nvim_buf_set_extmark(buf, ns, line + offset, group.col, {
            end_col = group.end_col == -1 and #text or math.min(group.end_col, #text),
            hl_group = group.hl,
            hl_eol = group.hl_eol,
            priority = priority,
          })
        end
      end
      if stack then apply_heading_highlights(buf, ns, line + offset, stack, #text, block) end
    end
  end

  if not only then
    vim.b[buf].md_render_color_groups = next(groups) and groups or nil
    vim.b[buf].md_render_box_ns = ns
  end
  for _, link in ipairs(content.link_metadata) do
    local line_text = content.lines[link.line + 1]
    if line_text and (not only or only == link.line) then
      local col_start = link.col_start
      local col_end = link.col_end
      if col_start > #line_text then goto next_link end
      if col_end > #line_text then col_end = #line_text end
      -- Footnotes may rely on the URL for color. Keep it below marks and code.
      local block = blocks[link.line]
      vim.api.nvim_buf_set_extmark(buf, ns, link.line + offset, col_start, {
        end_col = col_end,
        hl_group = not (content.heading_lines and content.heading_lines[link.line]) and Links.highlight(link.url)
          or nil,
        priority = block and boxed_priority(1) or nil,
        url = link.url,
      })
    end
    ::next_link::
  end
end

--- Apply highlights, link extmarks, and optional title extmark to a buffer
---@param buf integer
---@param ns integer
---@param content MdRender.Content
---@param opts? { title_url?: string }
---@return integer[] syntax_marks
function M.apply_content_to_buffer(buf, ns, content, opts)
  opts = opts or {}
  local was_modified = vim.bo[buf].modified
  content.highlight_ns = ns
  vim.b[buf].md_render_heading_fallback = content.heading_fallback
  -- Cached native tag commands resolve fragments after the destination reflows.
  local anchors = vim.tbl_extend("force", {}, content.heading_anchors or {}, content.footnote_anchors or {})
  anchors[""] = 0
  vim.b[buf].md_render_anchors = anchors
  -- Replacing unchanged rows would collapse native jump/mark positions into
  -- the replaced range. Let Neovim adjust only the rows that actually changed.
  local old = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local hunks = vim.text.diff(table.concat(old, "\n") .. "\n", table.concat(content.lines, "\n") .. "\n", {
    result_type = "indices",
  })
  for i = #hunks, 1, -1 do
    local first, removed, from, added = unpack(hunks[i])
    local start = removed == 0 and first or first - 1
    local replacement = added == 0 and {} or vim.list_slice(content.lines, from, from + added - 1)
    vim.api.nvim_buf_set_lines(buf, start, start + removed, false, replacement)
  end
  -- Drawing must preserve the source's unsaved state without dirtying a clean
  -- preview buffer.
  vim.bo[buf].modified = was_modified

  M.apply_inline_marks(buf, ns, content, 0)

  if opts.title_url and content.title_line and content.title_text then
    vim.api.nvim_buf_set_extmark(buf, ns, content.title_line, 0, {
      end_col = #content.title_text,
      url = opts.title_url,
    })
  end

  return M.apply_treesitter_highlights(buf, ns, content)
end

--- Separator placed between footer segments.  Two spaces rather than a
--- punctuation glyph: East Asian ambiguous-width characters (·, │, ...) are
--- rendered at different widths depending on the terminal, which would make
--- the fit calculation in `build_footer_chunks` unreliable.
local FOOTER_SEP = "  "

--- Progress bar drawn from box-drawing pieces: a heavy line for the part
--- already scrolled past, a light line for the rest.  The light half is the
--- same glyph the "rounded" border is made of, so the unfilled part reads as
--- a continuation of the bottom border rather than as a separate widget, and
--- `BAR_HALF` (heavy left, light right) keeps the line unbroken where the two
--- meet — which also buys half-cell resolution.
local BAR_FULL = "━"
local BAR_HALF = "╾"
local BAR_EMPTY = "─"
local BAR_CELLS = 10
--- Narrowest bar still worth drawing; below this the bar is dropped instead.
local BAR_MIN_CELLS = 4

--- Render `ratio` (0.0-1.0) as a `cells`-wide bar.
---@param ratio number
---@param cells integer
---@return table[] chunks
local function progress_bar(ratio, cells)
  local halves = math.max(0, math.min(math.floor(ratio * cells * 2 + 0.5), cells * 2))
  local full = math.floor(halves / 2)
  local half = halves % 2
  local filled = string.rep(BAR_FULL, full) .. (half == 1 and BAR_HALF or "")
  local empty = string.rep(BAR_EMPTY, cells - full - half)

  local chunks = {}
  if filled ~= "" then table.insert(chunks, { filled, "MdRenderFooterBar" }) end
  if empty ~= "" then table.insert(chunks, { empty, "MdRenderFooterBarEmpty" }) end
  return chunks
end

--- Build the chunk list for a floating window's footer.
---
--- Floats can't rely on a statusline: Neovim only draws one inside a float
--- when 'laststatus' is 1 or 2, and with 'laststatus' = 3 (what lualine's
--- `globalstatus` sets) a float's window-local 'statusline' is used for the
--- global bar at the bottom of the screen instead — so the info would not
--- only be invisible, it would overwrite the user's statusline.  The border
--- footer is drawn unconditionally and costs no content row, so status info
--- goes there.
---
--- The layout is `<name>  <line>/<total>  <bar>`.  When it doesn't fit
--- `width` the bar shrinks first, then segments are dropped from the right
--- (bar, then position, then name).
---@param info { name?: string, line?: integer, total?: integer }
---@param width integer inner width of the float
---@return table[] chunks  {text, hl_group} pairs for `footer`
function M.build_footer_chunks(info, width)
  local name = (info.name and info.name ~= "") and info.name or nil
  local line, total
  if info.line and info.total and info.total > 0 then
    total = info.total
    line = math.max(1, math.min(info.line, total))
  end

  --- Segments, each a chunk list of its own (the bar needs two chunks).
  ---@param bar_cells integer  0 omits the bar
  ---@param drop integer  how many trailing segments to leave out
  local function segments_for(bar_cells, drop)
    local segments = {}
    if name then table.insert(segments, { { name, "MdRenderFooterName" } }) end
    if line then
      -- Right-align the line number to the width of `total`.  Unpadded, the
      -- footer would grow as the cursor crosses a power of ten, shifting the
      -- file name and resizing the bar while you scroll.
      local position = string.format("%" .. #tostring(total) .. "d/%d", line, total)
      table.insert(segments, { { position, "MdRenderFooter" } })
      if bar_cells > 0 then table.insert(segments, progress_bar(line / total, bar_cells)) end
    end
    for _ = 1, drop do
      table.remove(segments)
    end
    return segments
  end

  local bar_cells = BAR_CELLS
  local drop = 0
  while true do
    local segments = segments_for(bar_cells, drop)
    if #segments == 0 then return {} end

    local chunks = { { " ", "MdRenderFooter" } }
    -- One padding space on each side of the text.
    local text_width = 2
    for i, segment in ipairs(segments) do
      if i > 1 then
        table.insert(chunks, { FOOTER_SEP, "MdRenderFooter" })
        text_width = text_width + vim.api.nvim_strwidth(FOOTER_SEP)
      end
      for _, chunk in ipairs(segment) do
        table.insert(chunks, chunk)
        text_width = text_width + vim.api.nvim_strwidth(chunk[1])
      end
    end
    if text_width <= width then
      table.insert(chunks, { " ", "MdRenderFooter" })
      return chunks
    end

    if bar_cells > BAR_MIN_CELLS then
      bar_cells = bar_cells - 1
    elseif bar_cells > 0 then
      bar_cells = 0
    else
      drop = drop + 1
    end
  end
end

--- Apply a footer to a floating window.  No-op for dead or non-floating
--- windows, so callers can share code with the tab/split presentations.
---@param win integer
---@param chunks table[] chunk list from |build_footer_chunks|
---@param pos? "left"|"center"|"right" defaults to "right"
function M.set_float_footer(win, chunks, pos)
  if not win or not vim.api.nvim_win_is_valid(win) then return end
  local config = vim.api.nvim_win_get_config(win)
  if config.relative == "" then return end
  -- Partial configs are merged for floats, so size/position/title survive.
  pcall(vim.api.nvim_win_set_config, win, {
    footer = #chunks > 0 and chunks or "",
    footer_pos = #chunks > 0 and (pos or "right") or nil,
  })
end

--- Calculate window size and position, open the floating window
---@param buf integer
---@param content MdRender.Content
---@param float_win MdRender.FloatWin
---@param opts? { title?: string, position?: "mouse"|"center", enter?: boolean, footer?: table[] }
---@return integer win
function M.open_float_window(buf, content, float_win, opts)
  opts = opts or {}
  local title = opts.title or " Markdown "
  local position = opts.position or "mouse"
  local enter = opts.enter or false

  local width = 0
  for _, line in ipairs(content.lines) do
    width = math.max(width, vim.api.nvim_strwidth(line))
  end
  width = math.min(width + 2, math.floor(vim.o.columns * 0.8))
  local height = math.min(#content.lines, math.floor(vim.o.lines * 0.8))

  local row, col
  if position == "center" then
    row = math.floor((vim.o.lines - height) / 2) - 1
    col = math.floor((vim.o.columns - width) / 2)
  else
    local mouse_pos = vim.fn.getmousepos()
    row = mouse_pos.screenrow
    col = mouse_pos.screencol
  end

  local total_height = height + 2
  local max_row = vim.o.lines - vim.o.cmdheight - 1

  if row + total_height > max_row then row = math.max(0, max_row - total_height) end
  if col + width > vim.o.columns then col = math.max(0, vim.o.columns - width) end

  local win = vim.api.nvim_open_win(buf, enter, {
    relative = "editor",
    width = width,
    height = height,
    row = row,
    col = col,
    style = "minimal",
    border = "rounded",
    title = title,
    title_pos = "center",
    footer = opts.footer,
    footer_pos = opts.footer and "right" or nil,
  })

  float_win:setup(win, { auto_close = not enter })

  vim.api.nvim_set_option_value("wrap", true, { win = win })
  vim.api.nvim_set_option_value("cursorline", true, { win = win })
  -- Deliberately no window-local 'statusline' here: see the comment on
  -- `build_footer_chunks`.  With 'laststatus' = 3 it would blank out the
  -- global statusline while the float is focused.
  vim.api.nvim_buf_set_option(buf, "modifiable", false)
  vim.api.nvim_buf_set_option(buf, "bufhidden", "wipe")

  return win
end

--- Set up keymaps and mouse click handlers for the floating window.
--- When `opts.close_keys` is an empty list and `close_handle` is nil, no
--- close behavior is installed — useful for toggle-mode render buffers
--- that should not close themselves.
---@param buf integer
---@param ns integer
---@param win integer
---@param content MdRender.Content
---@param close_handle MdRender.FloatWin|MdRender.TabWin|nil
---@param opts? { close_line_idx?: integer, close_keys?: string[], on_fold_toggle?: fun(source_line: integer, collapsed: boolean), on_expand_toggle?: fun(block_id: integer, expanded: boolean), on_blocks_set?: fun(open: boolean, scope?: {source_line: integer, end_source_line: integer}), on_image_open?: fun(row: integer): boolean, get_content?: fun(): MdRender.Content }
---@return fun(win: integer, close_handle?: table, opts?: table) rebind Update context without replacing user mappings.
function M.setup_float_keymaps(buf, ns, win, content, close_handle, opts)
  opts = opts or {}
  local function get_content()
    return opts.get_content and opts.get_content() or content
  end
  local close_maps, cr_is_close = {}, false
  local function close_current()
    vim.cmd.close()
  end
  local function update_close_maps()
    local wanted = {}
    for _, key in ipairs(opts.close_keys or { "q", "<Esc>", "<C-c>" }) do
      wanted[key] = true
    end
    cr_is_close = wanted["<CR>"] or false
    wanted["<CR>"] = nil
    local maps = {}
    for _, map in ipairs(vim.api.nvim_buf_get_keymap(buf, "n")) do
      maps[vim.keycode(map.lhs)] = map
    end
    for key, active in pairs(close_maps) do
      local map = maps[vim.keycode(key)]
      if active and (not map or map.callback ~= close_current) then
        close_maps[key] = "user"
      elseif not wanted[key] and active == true then
        vim.keymap.del("n", key, { buffer = buf })
        close_maps[key] = false
      end
    end
    for key in pairs(wanted) do
      if close_maps[key] == nil and maps[vim.keycode(key)] then
        close_maps[key] = "user"
      elseif close_maps[key] ~= "user" and not maps[vim.keycode(key)] then
        vim.keymap.set("n", key, close_current, { buffer = buf, silent = true })
        close_maps[key] = true
      end
    end
  end
  update_close_maps()

  UrlHover.attach(buf, ns, win)

  -- Return the foldable callout header at the given 0-indexed rendered line, or nil.
  ---@param line integer
  ---@return MdRender.CalloutFold?
  local function fold_at(line)
    local cur_content = get_content()
    if opts.on_fold_toggle and cur_content.callout_folds then
      for _, fold in ipairs(cur_content.callout_folds) do
        if line >= fold.header_line and line <= (fold.header_end_line or fold.header_line) then return fold end
      end
    end
  end

  -- Return the expandable region containing the given 0-indexed rendered line, or nil.
  ---@param line integer
  ---@return MdRender.ExpandableRegion?
  local function region_at(line)
    local cur_content = get_content()
    if opts.on_expand_toggle and cur_content.expandable_regions then
      for _, region in ipairs(cur_content.expandable_regions) do
        if line >= region.start_line and line <= region.end_line then return region end
      end
    end
  end

  -- Toggle the foldable callout or expandable region under the cursor.
  -- Returns true if something was toggled.
  ---@return boolean
  local function toggle_at_cursor()
    local line = vim.api.nvim_win_get_cursor(0)[1] - 1
    local fold = fold_at(line)
    if fold then
      opts.on_fold_toggle(fold.source_line, not fold.collapsed)
      return true
    end
    local region = region_at(line)
    if region then
      opts.on_expand_toggle(region.block_id, not region.expanded)
      return true
    end
    return false
  end

  local existing_maps = { n = {}, x = {} }
  for mode, maps in pairs(existing_maps) do
    for _, map in ipairs(vim.api.nvim_buf_get_keymap(buf, mode)) do
      maps[vim.keycode(map.lhs)] = true
    end
  end
  local function map_default(key, callback, desc, mode)
    mode = mode or "n"
    if not existing_maps[mode][vim.keycode(key)] then
      vim.keymap.set(mode, key, callback, { buffer = buf, silent = true, desc = desc })
    end
  end

  local function folds_at(line)
    local current = get_content()
    local folds = {}
    for _, candidate in ipairs(current.callout_folds or {}) do
      local inside = line >= candidate.header_line and line <= (candidate.end_line or candidate.header_line)
      if opts.on_fold_toggle and (candidate.header_line == line or inside) then folds[#folds + 1] = candidate end
    end
    table.sort(folds, function(a, b)
      return a.header_line > b.header_line
    end)
    return folds
  end

  local function restore_fold_cursor(folds)
    for _, current in ipairs(get_content().callout_folds or {}) do
      if current.collapsed then
        for _, previous in ipairs(folds) do
          if current.source_line == previous.source_line then
            vim.api.nvim_win_set_cursor(0, { current.header_line + 1, 0 })
            return
          end
        end
      end
    end
  end

  local function set_block(open, recursive)
    local line = vim.api.nvim_win_get_cursor(0)[1] - 1
    local folds = folds_at(line)
    local fold = folds[1]
    local region = region_at(line)
    local selected_region = region and (not fold or line ~= fold.header_line)
    local count = recursive and math.huge or vim.v.count1
    if open == nil then
      if selected_region then
        open = not region.expanded
      elseif fold then
        open = fold.collapsed
      else
        return
      end
    end
    if selected_region then
      if region.expanded ~= open then
        opts.on_expand_toggle(region.block_id, open)
        count = count - 1
      end
      if recursive and open then return end
    elseif recursive and open then
      if fold and fold.collapsed then
        if opts.on_blocks_set and fold.start_source_line then
          opts.on_blocks_set(true, { source_line = fold.start_source_line, end_source_line = fold.end_source_line })
        else
          opts.on_fold_toggle(fold.source_line, false)
        end
      end
      return
    end
    for _, current in ipairs(folds) do
      if count == 0 then break end
      if current.collapsed == open then
        opts.on_fold_toggle(current.source_line, not open)
        count = count - 1
      end
    end
    if not open then restore_fold_cursor(folds) end
  end

  for key, action in pairs {
    za = { nil, false },
    zo = { true, false },
    zc = { false, false },
    zO = { true, true },
    zC = { false, true },
    zA = { nil, true },
  } do
    map_default(key, function()
      set_block(action[1], action[2])
    end, "Set Markdown block folding")
  end
  for key, open in pairs { zR = true, zM = false } do
    map_default(key, function()
      if opts.on_blocks_set then
        local folds = folds_at(vim.api.nvim_win_get_cursor(0)[1] - 1)
        opts.on_blocks_set(open)
        if not open then restore_fold_cursor(folds) end
      end
    end, "Set all Markdown block folding")
  end

  local function heading_rows()
    local rows = vim.tbl_keys(get_content().heading_starts or {})
    table.sort(rows)
    return rows
  end
  local function fold_rows(ends)
    local seen = {}
    for _, fold in ipairs(get_content().callout_folds or {}) do
      seen[ends and not fold.collapsed and fold.end_line or fold.header_line] = true
    end
    local rows = vim.tbl_keys(seen)
    table.sort(rows)
    return rows
  end
  local function jump_rows(rows, forward)
    local line, targets = vim.api.nvim_win_get_cursor(0)[1] - 1, {}
    for _, row in ipairs(rows) do
      if (forward and row > line) or (not forward and row < line) then targets[#targets + 1] = row end
    end
    local index = math.min(vim.v.count1, #targets)
    local row = forward and targets[index] or targets[#targets - index + 1]
    if row then Links.jump(vim.api.nvim_get_current_win(), row, 0) end
  end
  for key, motion in pairs {
    ["[["] = { false, heading_rows },
    ["]]"] = { true, heading_rows },
    zj = {
      true,
      function()
        return fold_rows(false)
      end,
    },
    zk = {
      false,
      function()
        return fold_rows(true)
      end,
    },
  } do
    local callback = function()
      jump_rows(motion[2](), motion[1])
    end
    map_default(key, callback, "Go to Markdown heading or fold")
    if key == "[[" or key == "]]" then map_default(key, callback, "Go to Markdown heading", "x") end
  end
  map_default("gO", function()
    local current, items = get_content(), {}
    for _, row in ipairs(heading_rows()) do
      local label = current.heading_labels and current.heading_labels[row]
      items[#items + 1] = { bufnr = buf, lnum = row + 1, text = label or vim.trim(current.lines[row + 1] or "") }
    end
    if #items == 0 then return end
    vim.fn.setloclist(0, {}, " ", { title = "Markdown headings", items = items })
    vim.cmd.lopen()
  end, "Show Markdown heading outline")

  -- `<CR>` opens an image or toggles a block and is otherwise a no-op: it is
  -- not a close key by default (closing on Enter is unintuitive — use q / <Esc>
  -- / <C-c>). It still falls back to closing when a caller opts <CR> into
  -- close_keys explicitly (cr_is_close).
  vim.keymap.set("n", "<CR>", function()
    local cursor = vim.api.nvim_win_get_cursor(0)
    if Links.follow_anchor(Links.at(buf, ns, cursor[1] - 1, cursor[2]), get_content()) then return end
    if opts.on_image_open and opts.on_image_open(cursor[1] - 1) then return end
    if toggle_at_cursor() then return end
    if cr_is_close then vim.cmd.close() end
  end, { buffer = buf, noremap = true, silent = true })

  vim.keymap.set("n", "<LeftRelease>", function()
    local mouse, projected = M.getmousepos(true)
    if mouse.winid == win and mouse.line > 0 then
      if projected then vim.api.nvim_win_set_cursor(win, { mouse.line, mouse.column - 1 }) end
      if opts.close_line_idx and close_handle and mouse.line == opts.close_line_idx + 1 then
        close_handle:close_if_valid()
        return
      end

      local click_line = mouse.line - 1 -- 0-indexed
      local click_col = mouse.column - 1

      -- Links take priority over folding, including links handled by OSC 8.
      local url = Links.at(buf, ns, click_line, click_col)
      if url then
        if Links.follow_anchor(url, get_content(), win) then return end
        if url:match "^obsidian://" or not M.supports_osc8() then
          vim.notify("Opening: " .. url, vim.log.levels.INFO)
          vim.ui.open(url)
        end
        return
      end

      -- Check for foldable callout header click
      local fold = fold_at(click_line)
      if fold then
        opts.on_fold_toggle(fold.source_line, not fold.collapsed)
        return
      end

      -- Check for expandable region click (code blocks / tables)
      local region = region_at(click_line)
      if region then
        opts.on_expand_toggle(region.block_id, not region.expanded)
        return
      end
    end
  end, { buffer = buf, noremap = true, silent = true })

  return function(new_win, new_close_handle, new_opts)
    win = new_win
    if new_opts then
      close_handle, opts = new_close_handle, new_opts
      update_close_maps()
    end
    UrlHover.attach(buf, ns, win)
  end
end

---@class MdRender.AnimState
---@field frame_ids integer[]  Kitty image IDs for each frame
---@field current integer  current frame index (1-based)
---@field timer any  uv timer for frame cycling
---@field tmp_dir string  temp directory to clean up

---@class MdRender.ImageState
---@field placements MdRender.ImagePlacement[]
---@field image_rects? MdRender.Rect[]  last on-screen bounds before cutting holes
---@field image_ids table<string, integer>  path -> Kitty image ID (transmitted)
---@field anims table<string, MdRender.AnimState>  path -> animation state
---@field tasks table<MdRender.ImagePlacement, vim.async.Task>  work started per placement
---@field win integer
---@field closed boolean
---@field redraw_timer any?
---@field autocmd_ids integer[]
---@field group? integer

--- Transmit all images and display them. Returns state for re-display and cleanup.
--- `User` event fired after a full-screen repaint, so that everything else
--- drawing straight to the terminal can put itself back.
---
--- Kitty graphics placements and the OSC 66 runs |md-render-text-size| paints
--- both live outside Neovim's grid, and both are destroyed by a full repaint —
--- `redraw!` here, `:mode` there. Whichever module repaints last used to erase
--- the other's work and leave it erased, because neither can observe a repaint
--- it did not perform. Announcing it turns that into a hand-off.
M.REPAINT_EVENT = "MdRenderRepaint"

--- Whether a placement's image still has to be produced — rendered from its
--- source or downloaded — before there is a file to transmit.
---
--- These are the placements that reach `process_placement` without a `path`,
--- and the reason the retry in `place_images` cannot be keyed on `path` alone.
---@param placement MdRender.ImagePlacement
---@return boolean
local function has_async_source(placement)
  return placement.mermaid_source ~= nil or placement.plantuml_source ~= nil or placement.src_url ~= nil
end

-- Only overlays in the owner's tab and over its frame can affect its images.
-- The frame itself can move without a WinScrolled or WinResized event.
local function cover_snapshot(win)
  local config = vim.api.nvim_win_get_config(win)
  if config.hide then return nil end
  local frame = cover.frame_rect(win, config)
  local rects = {}
  for _, r in ipairs(M.floating_rects(win)) do
    if r.top <= frame.bottom and r.bottom >= frame.top and r.left <= frame.right and r.right >= frame.left then
      rects[#rects + 1] = r
    end
  end
  return { frame = frame, rects = rects }
end

local float_watch_ns = vim.api.nvim_create_namespace "md_render_image_floats"
local watchers = {}
local pending, running, dirty = false, false, false

-- Ghostty can resend the entire PNG over SSH on a placement update.
-- Ignore moves outside the images, even if another overlay still covers one.
local function affects_images(previous, snapshot, bounds)
  if not bounds or not previous or not snapshot or not vim.deep_equal(previous.frame, snapshot.frame) then
    return true
  end
  local function hits_image(rect)
    return M.covered_by_float(rect, bounds)
  end
  return not vim.deep_equal(vim.tbl_filter(hits_image, previous.rects), vim.tbl_filter(hits_image, snapshot.rects))
end

local function refresh_overlays()
  local seen = {}
  for state, watch in pairs(watchers) do
    local win = state.win
    if not vim.api.nvim_win_is_valid(win) then
      -- WinClosed itself can be suppressed by 'eventignore'.
      watch.close(state)
    elseif vim.api.nvim_win_get_tabpage(win) ~= vim.api.nvim_get_current_tabpage() then
      watch.last = nil
    elseif not state.closed then
      local snapshot
      if vim.api.nvim_win_get_buf(win) == state.buf then
        snapshot = seen[win] or cover_snapshot(win)
        seen[win] = snapshot
      end
      if (snapshot and watch.damaged) or not vim.deep_equal(watch.last, snapshot) then
        local previous, damaged = watch.last, watch.damaged
        watch.last, watch.damaged = snapshot, nil
        if damaged or affects_images(previous, snapshot, state.image_rects) then
          watch.refresh(snapshot and snapshot.rects, previous == nil, damaged)
        end
      end
    end
  end
end

-- A float can move without firing any autocmd. Run after the grid flush and
-- coalesce nested redraws during a graphics write.
local function after_redraw()
  if running then
    dirty = true
    return
  end
  if pending or not next(watchers) then return end
  pending = true
  vim.schedule(function()
    pending, running = false, true
    local ok, err = pcall(refresh_overlays)
    running = false
    if dirty then
      dirty = false
      after_redraw()
    end
    if not ok then vim.notify("md-render: overlay redraw error: " .. tostring(err), vim.log.levels.WARN) end
  end)
end

--- Tell the other terminal-drawing modules that the screen was just repainted.
---@param source string who repainted, so the sender can ignore its own event
function M.announce_repaint(source)
  -- :mode erases placements even when 'eventignore' silences our User event.
  if source ~= "image" and vim.o.eventignore ~= "" then
    for _, event in ipairs(vim.opt.eventignore:get()) do
      if event:lower() == "all" or event:lower() == "user" then
        for _, watch in pairs(watchers) do
          watch.damaged = true
        end
        after_redraw()
        return
      end
    end
  end
  pcall(vim.api.nvim_exec_autocmds, "User", {
    pattern = M.REPAINT_EVENT,
    modeline = false,
    data = { source = source },
  })
end

-- Ordinary images and raster headings share a provider and a frame snapshot.
function M.watch_floats(state, refresh, close)
  if not refresh then
    watchers[state] = nil
    if not next(watchers) then
      vim.api.nvim_set_decoration_provider(float_watch_ns, {})
      vim.on_key(nil, float_watch_ns)
    end
    return
  end
  if not next(watchers) then
    vim.api.nvim_set_decoration_provider(float_watch_ns, { on_end = after_redraw })
    -- Command-line completion and popup dismissal can skip on_end.
    vim.on_key(function()
      if vim.fn.mode() == "c" or vim.fn.pumvisible() == 1 then after_redraw() end
    end, float_watch_ns)
  end
  watchers[state] = { last = cover_snapshot(state.win), refresh = refresh, close = close }
end

local function stop_timer(state, key)
  local timer = state[key]
  state[key] = nil
  if timer and not timer:is_closing() then
    timer:stop()
    timer:close()
  end
end

---@param win integer
---@param content MdRender.Content
---@param ns integer?
---@param opts? { buf?: integer, on_setup?: fun(state: MdRender.ImageState), on_ready?: fun(), build_content?: fun(): MdRender.Content, on_content_applied?: fun(content: MdRender.Content) }
---@return MdRender.ImageState?
function M.setup_images(win, content, ns, opts)
  if win == 0 then win = vim.api.nvim_get_current_win() end
  if not content.image_placements or #content.image_placements == 0 then return nil end

  local image = require "md-render.image"
  if image.config().backend == "snacks" then return require("md-render.snacks_image").setup(win, content, ns, opts) end
  if not image.supports_kitty() then return nil end

  -- Clear all stale images from terminal on first use per Neovim session.
  -- Previous sessions may have left image data in terminal memory (IDs persist
  -- across Neovim restarts but cleanup commands may not have been processed).
  image.clear_all()

  ---@type MdRender.ImageState
  local state = {
    placements = content.image_placements,
    image_ids = {},
    anims = {},
    tx_dims = {}, -- path → {w, h}: actual transmitted image dimensions
    win = win,
    buf = opts and opts.buf or vim.api.nvim_win_get_buf(win),
    revision = 1,
    owner = {},
    closed = false,
    redraw_timer = nil,
    autocmd_ids = {},
  }
  local function current(revision)
    return not state.closed
      and (revision == nil or revision == state.revision)
      and vim.api.nvim_win_is_valid(state.win)
      and vim.api.nvim_buf_is_valid(state.buf)
      and vim.api.nvim_win_get_buf(state.win) == state.buf
  end
  local function visible()
    return current()
      and vim.api.nvim_win_get_tabpage(state.win) == vim.api.nvim_get_current_tabpage()
      and not vim.api.nvim_win_get_config(state.win).hide
  end

  -- Let the owner publish new dimensions when native interactions are done.
  -- Picker integrations can still supply the legacy content builder instead.
  local on_download
  if opts and opts.buf and (opts.on_ready or opts.build_content) then
    on_download = function(revision)
      if not current(revision) then return end
      stop_timer(state, "_rebuild_timer")
      state._rebuild_timer = vim.defer_fn(function()
        state._rebuild_timer = nil
        if not current(revision) then return end
        local buf = opts.buf
        if not vim.api.nvim_buf_is_valid(buf) then return end
        if opts.on_ready then
          opts.on_ready()
          return
        end
        local new_content = opts.build_content()
        if not current(revision) then return end
        local was_modifiable = vim.bo[buf].modifiable
        vim.bo[buf].modifiable = true
        vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
        M.apply_content_to_buffer(buf, ns, new_content)
        vim.bo[buf].modifiable = was_modifiable
        M.update_images(state, win, new_content, ns, opts)
        -- A download changes how many rows an image occupies, so every line
        -- below it moves. Anything else anchored to rendered line numbers has
        -- to be told, or it keeps pointing at the pre-rebuild layout.
        if opts.on_content_applied then opts.on_content_applied(new_content) end
      end, 150)
    end
  end

  -- Forward declarations (these are defined after redraw_images but referenced
  -- from the retry logic inside it)
  local process_placement
  local in_flight

  --- Work started for a placement, so a scroll does not start it a second time
  --- and tearing the window down can stop it.
  ---
  --- Entries are kept after the task finishes: that a placement was *ever*
  --- asked for is what stops `place_images` from re-running a download that
  --- failed on every subsequent scroll. Weak keys, because a rebuild replaces
  --- every placement object and the old ones should not be held here.
  ---@type table<MdRender.ImagePlacement, vim.async.Task>
  local tasks = setmetatable({}, { __mode = "k" })
  state.tasks = tasks

  -- Redraw all images (called after redraw! to re-place all at once)
  local MAX_RETRIES = 3
  -- Placements whose buffer rows fall within ±LAZY_PADDING rows of the
  -- visible viewport are eagerly transmitted. Off-screen placements are
  -- skipped until the user scrolls them into view, which avoids flooding the
  -- terminal (WezTerm/Kitty) with PNG decode work for files that contain
  -- many images of which only a few are actually visible at once.
  local LAZY_PADDING = 10

  local function placement_near_viewport(placement)
    if not visible() then return false end
    local wininfo = vim.fn.getwininfo(state.win)[1]
    if not wininfo then return false end
    local topline = wininfo.topline - 1
    local win_height = wininfo.height -- excludes winbar; matches put_image()
    local p_start = placement.line or 0
    local p_end = p_start + (placement.rows or 1) - 1
    return p_end >= topline - LAZY_PADDING and p_start < topline + win_height + LAZY_PADDING
  end

  -- WezTerm needs every image placed again after TUI cell writes. Clear only
  -- this preview's IDs, including the old frame before advancing an animation.
  local function paint_images(advance, overlays, clear_only)
    if not next(state.image_ids) and not next(state.anims) then return end
    local sync = overlays ~= nil
    if not clear_only then overlays = overlays or M.floating_rects(state.win) end
    image.begin_batch()
    if sync then image.begin_sync_update() end
    local ok, err = pcall(function()
      for _, id in pairs(state.image_ids) do
        image.clear_placements(id)
      end
      for _, anim in pairs(state.anims) do
        local id = anim.frame_ids[anim.current]
        if id then image.clear_placements(id) end
        if advance then anim.current = anim.current % #anim.frame_ids + 1 end
      end
      state.image_rects = {}
      if clear_only then return end
      for _, placement in ipairs(state.placements) do
        local anim = state.anims[placement.path]
        local id = anim and anim.frame_ids[anim.current] or state.image_ids[placement.path]
        if id then
          state.image_rects[#state.image_rects + 1] = image.put_image(
            id,
            state.win,
            placement.line,
            placement.col,
            placement.cols,
            placement.rows,
            nil,
            placement.img_w,
            placement.img_h,
            overlays
          )
        end
      end
    end)
    if sync then image.end_sync_update() end
    image.flush_batch()
    if not ok then vim.notify("md-render: image redraw error: " .. tostring(err), vim.log.levels.WARN) end
  end

  local function place_images()
    if not visible() then return end

    -- Retry transmit for images that have a path but no ID (up to MAX_RETRIES).
    -- Skip placements whose conversion is already in flight to avoid spawning
    -- duplicate sips/ffmpeg processes when the user scrolls during conversion.
    -- Also skip placements far from the viewport: they will retry naturally
    -- when WinScrolled brings them within range, and skipping them here
    -- prevents bulk transmission of off-screen images.
    for _, placement in ipairs(state.placements) do
      if
        placement.path
        and not state.image_ids[placement.path]
        and not state.anims[placement.path]
        and not in_flight(placement)
        and (not placement._retries or placement._retries < MAX_RETRIES)
        and placement_near_viewport(placement)
      then
        placement._retries = (placement._retries or 0) + 1
        process_placement(placement)
      elseif has_async_source(placement) and not tasks[placement] and placement_near_viewport(placement) then
        -- A diagram or a remote image that was off-screen when the
        -- window opened has no `path` yet, so the branch above can never pick
        -- it up and it would sit on its placeholder forever. Scrolling it into
        -- view is what asks for it — the same laziness static images get,
        -- rather than rendering and downloading everything up front.
        process_placement(placement)
      end
    end

    paint_images(false)
  end

  -- Single shared animation timer for all animated images.
  -- Having one timer (instead of per-animation timers) avoids redundant
  -- place_images() calls that cause flickering when multiple animations
  -- are visible at the same time.
  local anim_timer = (vim.uv or vim.loop).new_timer()
  state.anim_timer = anim_timer

  local function start_anim_timer()
    if state.closed then return end
    -- Check if any animation has multiple frames
    local has_multi = false
    for _, anim in pairs(state.anims) do
      if #anim.frame_ids > 1 then
        has_multi = true
        break
      end
    end
    if image.config().autoplay == false then
      for _, anim in pairs(state.anims) do
        anim.current = 1
      end
    end
    if not has_multi or not visible() or image.config().autoplay == false then
      anim_timer:stop()
      return
    end
    if anim_timer:is_active() then return end
    anim_timer:start(
      200,
      200,
      vim.schedule_wrap(function()
        if state.closed then return end
        if not visible() or image.config().autoplay == false then
          anim_timer:stop()
          return
        end
        paint_images(true)
      end)
    )
  end

  -- Pause all animation timers (during scroll/redraw to avoid racing with redraw!)
  local function pause_anim_timers()
    anim_timer:stop()
  end

  -- Resume all animation timers
  local function resume_anim_timers()
    start_anim_timer()
  end

  local function redraw_images()
    state.redraw_timer = nil
    if not visible() then return end
    -- Pause animation during redraw! to prevent concurrent placement writes
    pause_anim_timers()
    if is_wezterm() then
      -- WezTerm clears all Kitty Graphics placements on redraw!.
      -- Skip redraw! (screen is already up-to-date after WinScrolled)
      -- and wrap clear+place in a synchronized update (DEC mode 2026)
      -- so the terminal renders the transition atomically — no flash.
      -- Note: we cannot wrap redraw! itself because Neovim's TUI uses
      -- its own ?2026 sequences that would end our sync block prematurely.
      image.begin_sync_update()
      place_images()
      image.end_sync_update()
      resume_anim_timers()
    else
      vim.cmd "redraw!"
      vim.schedule(function()
        if state.closed then return end
        place_images()
        resume_anim_timers()
        M.announce_repaint "image"
      end)
    end
  end

  local function schedule_redraw()
    if state.closed then return end
    stop_timer(state, "redraw_timer")
    -- Pause animations immediately on scroll to stop terminal writes
    pause_anim_timers()
    state.redraw_timer = vim.defer_fn(function()
      redraw_images()
    end, 50)
  end

  --- Clear placeholder text from buffer lines for a given placement.
  --- Replaces the image area lines with spaces so the text doesn't show through
  --- the Kitty graphics overlay.
  ---@param placement MdRender.ImagePlacement
  local function clear_placeholder_text(placement, num_rows)
    if not ns then return end
    if not current() then return end
    local buf = state.buf
    local line_count = vim.api.nvim_buf_line_count(buf)
    local start_line = placement.line
    local end_line = math.min(placement.line + num_rows - 1, line_count - 1)
    if start_line > end_line then return end
    -- Find lines that have MdRenderImagePlaceholder extmarks
    local placeholder_lines = {}
    local marks = vim.api.nvim_buf_get_extmarks(buf, ns, { start_line, 0 }, { end_line, -1 }, { details = true })
    for _, mark in ipairs(marks) do
      if mark[4] and mark[4].hl_group == "MdRenderImagePlaceholder" then
        placeholder_lines[mark[2]] = true -- mark[2] is the line number
        vim.api.nvim_buf_del_extmark(buf, ns, mark[1])
      end
    end
    -- Only replace text on lines that had placeholder extmarks
    if next(placeholder_lines) then
      local was_modified = vim.bo[buf].modified
      local was_modifiable = vim.bo[buf].modifiable
      vim.bo[buf].modifiable = true
      for line_idx in pairs(placeholder_lines) do
        if line_idx < line_count then
          local old_line = vim.api.nvim_buf_get_lines(buf, line_idx, line_idx + 1, false)[1]
          if old_line then
            local replacement = string.rep(" ", #old_line)
            vim.api.nvim_buf_set_lines(buf, line_idx, line_idx + 1, false, { replacement })
          end
        end
      end
      vim.bo[buf].modifiable = was_modifiable
      -- An asynchronous image redraw must retain the source's unsaved state.
      vim.bo[buf].modified = was_modified
    end
  end

  --- Transmit animated frames and set up animation timer.
  --- Shared by both animated GIF and video processing paths.
  --- If the same path was already transmitted, reuses frame IDs and
  --- animation state (avoids duplicate frame transmission).
  --- Show `placement` as an animation, extracting and transmitting the frames
  --- if this is the first placement to ask for them.
  ---
  --- The same file is routinely placed more than once — the same video in the
  --- English and Japanese sections of a README — and `transmit_animated_async`
  --- deduplicates the runs within this state, so every placement here can ask.
  ---@async
  ---@param path string
  ---@param placement MdRender.ImagePlacement
  ---@param placeholder_rows integer
  local function setup_animation(path, placement, placeholder_rows, revision, owner)
    --- Point a placement at frames that exist, and take their real size.
    ---@param frame_w integer?
    ---@param frame_h integer?
    local function adopt(frame_w, frame_h)
      if frame_w and frame_h then
        placement.img_w = frame_w
        placement.img_h = frame_h
      end
      clear_placeholder_text(placement, placeholder_rows)
      schedule_redraw()
    end

    -- Frames for this file are already in the terminal
    local existing = state.anims[path]
    if existing then
      adopt(existing.frame_w, existing.frame_h)
      return true
    end

    local frame_ids, tmp_dir, frame_w, frame_h = async.await(function(callback)
      image.transmit_animated_async(path, function(ids, ...)
        -- A cancelled await discards its result; release late IDs here.
        if not current(revision) then
          if ids then image.delete_images(ids) end
          callback(nil)
          return
        end
        callback(ids, ...)
      end, owner)
    end)
    if not frame_ids then return false end
    if not current(revision) then
      image.delete_images(frame_ids)
      return
    end
    state.anims[path] = {
      frame_ids = frame_ids,
      current = 1,
      tmp_dir = tmp_dir,
      frame_w = frame_w,
      frame_h = frame_h,
    }
    adopt(frame_w, frame_h)
    -- Only a multi-frame sequence needs the timer; a single frame is a
    -- static image that happens to have arrived this way.
    if #frame_ids > 1 then start_anim_timer() end
    return true
  end

  --- Size the placement from the file, then transmit it and clear the
  --- placeholder rows it was standing on.
  ---@async
  ---@param placement MdRender.ImagePlacement
  ---@param path string
  local function show(placement, path, revision, owner)
    if not current(revision) then return end

    placement.path = path

    -- Save original placeholder row count before recalculation
    local placeholder_rows = placement.rows

    -- Auto-detect video content when not already flagged (e.g. URL without extension)
    if not placement.video and image.is_video_content(path) then placement.video = true end

    --- Take the file's real size, unless the table renderer already computed a
    --- size for us — recalculating would undo its symmetric centering.
    ---@param img_w integer?
    ---@param img_h integer?
    local function size_from(img_w, img_h)
      if not (img_w and img_h) then return end
      if not placement.img_w then
        placement.cols, placement.rows = image.calc_display_size(img_w, img_h, placement.cols, placement.rows)
      end
      placement.img_w = img_w
      placement.img_h = img_h
    end

    if placement.video then
      -- Video: always animated, and only ffprobe knows how big it is
      placement.animated = true
      local missing_size = not placement.img_w
      local width, height = async.await(2, image.video_dimensions_async, path)
      if not current(revision) then return end
      size_from(width, height)
      if missing_size and width and height and on_download then on_download(revision) end
      return setup_animation(path, placement, placeholder_rows, revision, owner)
    end

    placement.animated = image.is_animated_gif(path)
    size_from(image.image_dimensions(path))

    if placement.animated then return setup_animation(path, placement, placeholder_rows, revision, owner) end

    local id, tx_w, tx_h = async.await(function(callback)
      image.transmit_image_async(path, function(id, ...)
        if not current(revision) then
          if id then image.delete_image(id) end
          callback(nil)
          return
        end
        callback(id, ...)
      end)
    end)
    if not id then return false end
    if not current(revision) then
      image.delete_image(id)
      return
    end
    -- Concurrent placements of one file share the state's first image ID.
    -- Release a duplicate transmission instead of losing its ownership.
    if state.image_ids[path] then
      image.delete_image(id)
    else
      state.image_ids[path] = id
    end
    -- Update dimensions to match the actually transmitted image
    -- (conversion may have resized it, e.g. large JPEG → 2000px PNG)
    if tx_w and tx_h then
      placement.img_w = tx_w
      placement.img_h = tx_h
    end
    -- Persist transmitted dimensions so rebuilds can restore them
    -- on fresh placement objects (avoids JPEG→PNG dimension mismatch).
    state.tx_dims[path] = { placement.img_w, placement.img_h }
    -- Clear all placeholder lines (using original count before recalculation)
    clear_placeholder_text(placement, placeholder_rows)
    -- Use schedule_redraw to re-place ALL images together after redraw!
    schedule_redraw()
    return true
  end

  --- Produce the placement's file, if it does not have one yet.
  ---@async
  ---@param placement MdRender.ImagePlacement
  ---@return string? path
  ---@return string? download_reason
  local function produce(placement)
    if placement.mermaid_source then
      local path = async.await(2, image.render_mermaid_async, placement.mermaid_source)
      if path then placement.mermaid_source = nil end
      return path
    elseif placement.plantuml_source then
      local path = async.await(2, image.render_plantuml_async, placement.plantuml_source)
      if path then placement.plantuml_source = nil end
      return path
    elseif placement.src_url then
      local download = placement.video and image.download_video_async or image.download_async
      return async.await(2, download, placement.src_url)
    end
    return nil
  end

  --- Download or render the placement's image if needed, then display it.
  ---@async
  ---@param placement MdRender.ImagePlacement
  local function process_placement_async(placement, revision, owner)
    if placement.path then return show(placement, placement.path, revision, owner) end

    local path, reason = produce(placement)
    if not path then return false, reason end
    if not current(revision) then return end
    -- A file that did not exist when the content was built changes how many
    -- rows it needs, so everything below it moves. Rebuilding is what puts it
    -- in the right place; the rebuild comes back around through
    -- `update_images` with a placement sized for the real image.
    if on_download then
      on_download(revision)
    else
      return show(placement, path, revision, owner)
    end
    return true
  end

  -- The initial paint asks for every placement near the viewport at once, and
  -- sending a screenful of large PNGs in one burst makes the terminal
  -- (WezTerm/Kitty) block its UI thread while it reads and decodes them all —
  -- a multi-second freeze of the whole terminal. Bound how many placements are
  -- in flight instead of how fast they are started, so the pacing survives
  -- scrolling, rebuilds, and retries rather than applying only to the first
  -- pass. Downloads are the other side of the trade: too low a limit and a page
  -- of remote images fetches them almost one at a time.
  local MAX_IN_FLIGHT = 4
  local permits = async.semaphore(MAX_IN_FLIGHT)

  --- Whether a placement's work is still running.
  ---@param placement MdRender.ImagePlacement
  ---@return boolean
  in_flight = function(placement)
    local task = tasks[placement]
    return task ~= nil and task:status() ~= "completed"
  end

  ---@param placement MdRender.ImagePlacement
  process_placement = function(placement)
    if not current() or in_flight(placement) then return end
    local revision, owner = state.revision, state.owner
    -- show() can resize the terminal placement; the buffer still owns the original rectangle.
    local reserved = vim.tbl_extend("force", {}, placement)
    tasks[placement] = async.run(function()
      permits:with(function()
        -- The window can go, and the placement can scroll away, while this is
        -- queued behind a permit.
        if not current(revision) then return end
        local ok, shown, reason = pcall(process_placement_async, placement, revision, owner)
        if current(revision) and (not ok or shown == false) then
          placement._retries = MAX_RETRIES
          if ns and placement.line < vim.api.nvim_buf_line_count(state.buf) then
            M.show_image_error(state.buf, ns, reserved, reason)
          end
        end
      end)
    end)
  end

  -- Expose internal functions so update_images can reuse transmitted data
  -- instead of tearing down and re-transmitting everything.
  state.schedule_redraw = schedule_redraw
  state.process_placement = process_placement
  state.clear_placeholder_text = clear_placeholder_text
  state.start_anim_timer = start_anim_timer
  state.placement_near_viewport = placement_near_viewport

  -- Reuse retained IDs. A moving float must not retry a failed download,
  -- advance an animation or trigger a full redraw.
  M.watch_floats(state, function(overlays, restored)
    if not overlays then
      pause_anim_timers()
      paint_images(false, nil, true)
    elseif visible() then
      if restored and not state.redraw_timer then
        -- A hidden owner may have had no visible placements at setup.
        place_images()
        resume_anim_timers()
      else
        paint_images(false, overlays)
      end
    end
  end, M.cleanup_images)

  -- A terminal probe during the first upload can process a picker reset.
  if opts and opts.on_setup then opts.on_setup(state) end

  -- Ask for everything near the viewport; the semaphore decides how much of it
  -- happens at once. Off-screen placements are skipped entirely on this pass
  -- and only transmitted later via the WinScrolled-driven retry in
  -- place_images, so the user's first paint costs what is actually visible
  -- (typically 1-2 images) rather than the file's total image count.
  for _, placement in ipairs(state.placements) do
    if placement_near_viewport(placement) then process_placement(placement) end
  end
  if state.closed then return nil end
  schedule_redraw()

  -- Re-display on scroll and cursor movement; clean up on window close
  local augroup = vim.api.nvim_create_augroup("md_render_images_" .. win, { clear = true })
  state.group = augroup
  for _, event in ipairs { "WinScrolled", "CursorMoved", "CursorMovedI" } do
    local id = vim.api.nvim_create_autocmd(event, {
      group = augroup,
      callback = function()
        -- WinScrolled reports only the first scrolled window; paired previews
        -- can scroll in the same event, so all visible states must refresh.
        if event ~= "WinScrolled" then
          -- CursorMoved: check if cursor is in our window
          if vim.api.nvim_get_current_win() ~= state.win then return end
        end
        schedule_redraw()
      end,
    })
    table.insert(state.autocmd_ids, id)
  end

  vim.api.nvim_create_autocmd({ "TabEnter", "BufWinEnter" }, {
    group = augroup,
    callback = function()
      if visible() then schedule_redraw() end
    end,
  })
  vim.api.nvim_create_autocmd({ "TabLeave", "BufWinLeave" }, {
    group = augroup,
    callback = function(event)
      if event.event == "TabLeave" or event.buf == state.buf then
        pause_anim_timers()
        stop_timer(state, "redraw_timer")
      end
    end,
  })

  -- Somebody else repainted the screen, which dropped our placements with it.
  -- Not filtered by window: a full repaint clears the whole screen, so every
  -- image state has to put itself back, not just the one that was scrolled.
  table.insert(
    state.autocmd_ids,
    vim.api.nvim_create_autocmd("User", {
      group = augroup,
      pattern = M.REPAINT_EVENT,
      callback = function(ev)
        if type(ev.data) == "table" and ev.data.source == "image" then return end
        if visible() then paint_images(false) end
      end,
    })
  )

  vim.api.nvim_create_autocmd("WinClosed", {
    group = augroup,
    pattern = tostring(win),
    once = true,
    callback = function()
      M.cleanup_images(state)
    end,
  })

  return state
end

--- Update image state with new content (after fold/expand toggle).
--- Preserves already-transmitted images to avoid flickering; only updates
--- placement positions and transmits genuinely new images.
---@param state MdRender.ImageState?
---@param win integer
---@param content MdRender.Content
---@return MdRender.ImageState?
function M.update_images(state, win, content, ns, opts)
  if
    state
    and (
      state.closed
      or state.win ~= win
      or not vim.api.nvim_win_is_valid(win)
      or vim.api.nvim_win_get_buf(win) ~= state.buf
    )
  then
    M.cleanup_images(state)
    state = nil
  end
  if not vim.api.nvim_win_is_valid(win) then return nil end
  if state and state.snacks then return require("md-render.snacks_image").update(state, content) end
  -- No previous state: full setup from scratch
  if not state then return M.setup_images(win, content, ns, opts) end

  -- No images in new content: full cleanup
  if not content.image_placements or #content.image_placements == 0 then
    M.cleanup_images(state)
    return nil
  end

  local image = require "md-render.image"
  -- Keep shared producers running under their permits, but retire their targets.
  state.revision = state.revision + 1
  state.owner = {}
  stop_timer(state, "_rebuild_timer")

  -- Build set of paths present in new placements
  local new_paths = {}
  for _, p in ipairs(content.image_placements) do
    if p.path then new_paths[p.path] = true end
  end

  -- Remove images no longer in placements
  for path, id in pairs(state.image_ids) do
    if not new_paths[path] then
      image.delete_image(id)
      state.image_ids[path] = nil
    end
  end
  for path, anim in pairs(state.anims) do
    if not new_paths[path] then
      for _, fid in ipairs(anim.frame_ids) do
        image.delete_image(fid)
      end
      if anim.tmp_dir then vim.fn.delete(anim.tmp_dir, "rf") end
      state.anims[path] = nil
    end
  end
  -- Restart or stop shared timer based on remaining animations
  state.start_anim_timer()

  -- Update placements to new positions
  state.placements = content.image_placements

  -- For each placement: clear placeholder text for already-transmitted images,
  -- transmit genuinely new images via the original process_placement closure.
  -- Nothing here writes to the terminal — `clear_placeholder_text` is buffer
  -- work and `process_placement` only starts a task — so there is nothing to
  -- batch; the writes are grouped where they happen, in `place_images` and in
  -- the frame transmit.
  for _, placement in ipairs(state.placements) do
    if placement.path then
      if state.image_ids[placement.path] or state.anims[placement.path] then
        -- Restore transmitted dimensions on fresh placement objects so that
        -- cropping calculations in put_image use the actual image size (JPEG→PNG
        -- conversion may have changed dimensions, e.g. EXIF rotation applied).
        local dims = state.tx_dims[placement.path]
        if dims then
          placement.img_w = dims[1]
          placement.img_h = dims[2]
        end
        local anim = state.anims[placement.path]
        if anim then
          if anim.frame_w then placement.img_w = anim.frame_w end
          if anim.frame_h then placement.img_h = anim.frame_h end
        end
        -- Already transmitted — just clear placeholder text so it doesn't
        -- show through the graphics overlay.
        state.clear_placeholder_text(placement, placement.rows)
      elseif state.placement_near_viewport(placement) then
        -- New image: transmit, clear placeholder, and register in state
        state.process_placement(placement)
      end
    elseif has_async_source(placement) and state.placement_near_viewport(placement) then
      state.process_placement(placement)
    end
  end

  -- Re-place all images at their updated positions
  state.schedule_redraw()

  return state
end

--- Clean up all images and autocmds
---@param state MdRender.ImageState?
function M.cleanup_images(state)
  if state and state.snacks then return require("md-render.snacks_image").cleanup(state) end
  if not state or state.closed then return end
  state.closed = true
  M.watch_floats(state, nil)
  local image = require "md-render.image"

  -- Stop placement tasks. Shared producers may still finish; their completion
  -- callbacks release any image IDs that arrive after this state is closed.
  for _, task in pairs(state.tasks or {}) do
    task:close()
  end

  -- Stop download-rebuild timer
  stop_timer(state, "_rebuild_timer")

  -- Delete static images from terminal
  local ids = {}
  for _, id in pairs(state.image_ids) do
    table.insert(ids, id)
  end

  -- Stop shared animation timer, delete frame images, clean up temp dirs
  if state.anim_timer then
    state.anim_timer:stop()
    if not state.anim_timer:is_closing() then state.anim_timer:close() end
  end
  for _, anim in pairs(state.anims or {}) do
    for _, fid in ipairs(anim.frame_ids) do
      table.insert(ids, fid)
    end
    if anim.tmp_dir then vim.fn.delete(anim.tmp_dir, "rf") end
  end

  image.delete_images(ids)

  -- Stop redraw timer
  stop_timer(state, "redraw_timer")

  -- Remove autocmds
  if state.group then pcall(vim.api.nvim_del_augroup_by_id, state.group) end
end

return M
