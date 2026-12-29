local M = {}

--- Alert type definitions: base highlight group for each alert type
local ALERT_HL_BASES = {
  Note = "DiagnosticInfo",
  Tip = "DiagnosticOk",
  Important = "Special",
  Warning = "DiagnosticWarn",
  Caution = "DiagnosticError",
  -- Obsidian additional types
  Abstract = "DiagnosticHint",
  Todo = "DiagnosticInfo",
  Success = "DiagnosticOk",
  Question = "DiagnosticWarn",
  Failure = "DiagnosticError",
  Danger = "DiagnosticError",
  Bug = "DiagnosticError",
  Example = "Special",
  Quote = "Comment",
}

--- Blend two colors by alpha (0.0 = bg, 1.0 = fg)
---@param fg integer foreground color (0xRRGGBB)
---@param bg integer background color (0xRRGGBB)
---@param alpha number blend factor (0.0-1.0)
---@return integer blended color
local function blend_color(fg, bg, alpha)
  local r = math.floor(bit.rshift(fg, 16) * alpha + bit.rshift(bg, 16) * (1 - alpha) + 0.5)
  local g =
    math.floor(bit.band(bit.rshift(fg, 8), 0xFF) * alpha + bit.band(bit.rshift(bg, 8), 0xFF) * (1 - alpha) + 0.5)
  local b = math.floor(bit.band(fg, 0xFF) * alpha + bit.band(bg, 0xFF) * (1 - alpha) + 0.5)
  return bit.lshift(r, 16) + bit.lshift(g, 8) + b
end

local ALERT_TINT = 0.1

local function luminance(rgb)
  local function linear(shift)
    local channel = bit.band(bit.rshift(rgb, shift), 0xff) / 255
    return channel <= 0.04045 and channel / 12.92 or ((channel + 0.055) / 1.055) ^ 2.4
  end
  return 0.2126 * linear(16) + 0.7152 * linear(8) + 0.0722 * linear(0)
end

local function contrast(fg, bg)
  local ink, paper = luminance(fg), luminance(bg)
  return (math.max(ink, paper) + 0.05) / (math.min(ink, paper) + 0.05)
end

local function alert_purple(normal_bg, override_bg, previous_fg)
  -- Each candidate changes its own tinted background unless the theme supplied one.
  local function ratio(fg)
    return contrast(fg, override_bg or blend_color(fg, normal_bg, ALERT_TINT))
  end
  -- Light and dark foregrounds from Primer's purple palette.
  local light, dark = 0xe2c5ff, 0x3e1f79
  local light_ratio, dark_ratio = ratio(light), ratio(dark)
  local best_ratio = math.max(light_ratio, dark_ratio)
  if best_ratio < 4.5 and ratio(previous_fg) > best_ratio then return previous_fg end
  return light_ratio >= dark_ratio and light or dark
end

-- Resolving links with link=false can pick up the current window's winhighlight.
local function global_highlights()
  local captures
  return function(group)
    local name, seen = group, {}
    while name and not seen[name] do
      seen[name] = true
      local hl = vim.api.nvim_get_hl(0, { name = name, create = false })
      if hl.link then
        name = hl.link
      elseif name:sub(1, 1) == "@" and not next(hl) then
        -- Completion omits stale links left by a previous colorscheme but
        -- includes a deliberately empty capture, which stops inheritance.
        if not captures then
          captures = {}
          for _, key in ipairs(vim.fn.getcompletion("@", "highlight")) do
            captures[key:lower()] = true
          end
        end
        if captures[name:lower()] then return hl end
        name = name:match "^(.+)%.[^.]+$"
      elseif name ~= group and name:lower():match "^mdrender" and not next(hl) then
        return { link = name } -- the target has yet to be defined
      else
        return hl
      end
    end
    return name and { link = name } or {}
  end
end

--- What `set_derived` last gave each group, as `nvim_get_hl` returns it.
---@type table<string, vim.api.keyset.get_hl_info>
local derived = {}

--- Remember only defaults that we installed. A pre-existing definition wins.
---@param name string
---@param hl vim.api.keyset.highlight
local function set_derived(name, hl)
  local before = vim.api.nvim_get_hl(0, { name = name, create = false })
  M.display_utils.set_inline_default(name, hl)
  local current = vim.api.nvim_get_hl(0, { name = name, create = false })
  if not vim.deep_equal(before, current) then derived[name] = current end
end

-- Clear the old palette together so dependent colors cannot mistake a stale
-- tint for an explicit background. A default link can survive :highlight clear.
local function clear_derived(background)
  for name, previous in pairs(derived) do
    local current = vim.api.nvim_get_hl(0, { name = name, create = false })
    -- Changing 'background' can strip the default flag without changing colors.
    if background then
      current.default, previous.default = nil, nil
    end
    if vim.deep_equal(current, previous) then vim.cmd.highlight("clear", name) end
  end
  derived = {}
end

--- Set up heading highlight groups (MdRenderH1..MdRenderH6).
--- All attributes from `@markup.heading.<level>.markdown` are carried over
--- (including `bg`, `italic`, `underline`, etc.) so colorschemes that paint
--- a heading background (e.g. tokyonight) render the same way in the
--- preview buffer as in the source buffer. `bold` is forced as a fallback
--- for colorschemes that omit it.
local function setup_heading_highlights(highlight)
  for level = 1, 6 do
    local hl_name = "MdRenderH" .. level
    local ts_name = "@markup.heading." .. level .. ".markdown"
    local ts_hl = highlight(ts_name)
    if ts_hl.fg or ts_hl.bg then
      ts_hl.bold = true
      set_derived(hl_name, ts_hl)
    else
      set_derived(hl_name, { link = "Title" })
    end
  end
end

-- Preview windows share the same callout and details groups.
local function container_palette(highlight)
  local normal, float = highlight "Normal", highlight "NormalFloat"
  local palette = { base = float.bg or normal.bg or 0x1e1e2e, normal = normal, float = float }
  if not (normal.fg and normal.bg and float.fg and float.bg) then return palette end
  local styles = {}
  for _, name in ipairs {
    "MdRenderH1",
    "MdRenderH2",
    "MdRenderH3",
    "MdRenderH4",
    "MdRenderH5",
    "MdRenderH6",
    "MdRenderLink",
    "MdRenderLinkAnchor",
    "MdRenderLinkObsidian",
    "MdRenderTag",
    "MdRenderMath",
    "MdRenderHighlight",
    "MdRenderInlineCode",
  } do
    local style = highlight(name)
    if style.link then return palette end
    styles[#styles + 1] = style
  end
  palette.styles = styles
  return palette
end

-- A shared preview buffer can move between a float and a normal window.
-- Switch both colors together only if neither window loses readable text.
local function container_colors(palette, label, override, tint, purple)
  local function candidate(base)
    local accent = purple and alert_purple(base, override.bg, tint) or tint
    return accent, blend_color(accent, base, ALERT_TINT)
  end
  local fg, bg = candidate(palette.base)
  local normal = palette.normal
  local original = { bg = bg }
  if not palette.styles or next(override) or contrast(normal.fg, bg) >= 3 then return fg, original end

  local new_fg, new_bg = candidate(normal.bg)
  if contrast(normal.fg, new_bg) < 4.5 then return fg, original end
  local function preserved(style)
    local old = contrast(style.fg or palette.float.fg, style.bg or bg)
    local new = contrast(style.fg or normal.fg, style.bg or new_bg)
    return new >= math.min(old, 4.5)
  end
  for _, style in ipairs(palette.styles) do
    if not preserved(style) then return fg, original end
  end
  if next(label) then
    if not preserved(label) then return fg, original end
  elseif contrast(new_fg, new_bg) < math.min(contrast(fg, bg), 4.5) then
    return fg, original
  end
  return new_fg, { fg = normal.fg, bg = new_bg }
end

-- Set fixed label colors first. Only IMPORTANT and EXAMPLE depend on their
-- final background, which may in turn come from another block.
local function setup_container_highlights(highlight, only)
  local pending, purple_tints = {}, {}
  local function add(name, base)
    local bar = name == "Details"
    local group = bar and "MdRenderDetailsBar" or "MdRenderAlert" .. name
    local background = bar and "MdRenderDetailsBg" or group .. "Bg"
    local purple = name == "Important" or name == "Example"
    local tint = highlight(base).fg
    if name == "Tip" and not tint then tint = highlight("DiagnosticHint").fg end
    tint = tint or (bar and 0x888888 or 0xffffff)
    if purple then
      -- An explicit background fixes the label before inline styles borrow it.
      local bg = highlight(background).bg
      if bg then
        set_derived(group, { fg = alert_purple(nil, bg, tint), bold = true })
        return
      end
      purple_tints[group:lower()] = tint
    else
      set_derived(group, { fg = tint, bold = not bar })
    end

    pending[#pending + 1] = function(palette, mode)
      local label, override = highlight(group), highlight(background)
      if override.link and mode ~= "fallback" then return false end
      if label.link and mode == "ready" then return false end

      -- TIP and the purple alerts use their label color for the tint too.
      local accent, choose_purple = tint, purple
      if name == "Tip" or purple then
        local linked = label.link and purple_tints[label.link:lower()]
        if label.fg then
          accent, choose_purple = label.fg, false
        elseif linked then
          accent, choose_purple = linked, true
        end
      end
      local fg, bg = container_colors(palette, label, override, accent, choose_purple)
      if purple then set_derived(group, { fg = fg, bold = true }) end
      set_derived(background, bg)
      return true
    end
  end
  if only ~= "details" then
    for name, base in pairs(ALERT_HL_BASES) do
      add(name, base)
    end
  end
  if only ~= "alerts" then add("Details", "FloatBorder") end

  local palette = container_palette(highlight)
  local function resolve(mode)
    local count = #pending
    for i = count, 1, -1 do
      if pending[i](palette, mode) then table.remove(pending, i) end
    end
    return #pending < count
  end
  -- When two blocks share a label and a tint in opposite directions, settle
  -- the tint first. Only broken or cyclic links still lack a color after that.
  while #pending > 0 do
    if not resolve "ready" and not resolve "tints" then resolve "fallback" end
  end
end

function M.setup_heading_highlights()
  setup_heading_highlights(global_highlights())
end

function M.setup_alert_highlights()
  setup_container_highlights(global_highlights(), "alerts")
end

function M.setup_details_highlights()
  setup_container_highlights(global_highlights(), "details")
end

--- Set up all highlight groups used by md-render
function M.setup_highlights()
  -- Inline formatting fallbacks (many colorschemes define Bold but not Italic)
  vim.api.nvim_set_hl(0, "Bold", { bold = true, default = true })
  vim.api.nvim_set_hl(0, "Italic", { italic = true, default = true })
  -- Even fixed links and marks need their default flag for container inheritance.
  set_derived("MdRenderHighlight", { bg = "#3b3600", fg = "#ffec80" })
  set_derived("MdRenderTag", { link = "Label" })
  set_derived("MdRenderMath", { link = "Special" })
  -- Keep the theme's link style, supplying only its missing foreground colors.
  local highlight = global_highlights()
  local link_hl = highlight "Underlined"
  local fallback = highlight "DiagnosticInfo"
  link_hl.fg, link_hl.ctermfg = link_hl.fg or fallback.fg, link_hl.ctermfg or fallback.ctermfg
  link_hl.link = nil
  set_derived("MdRenderLink", link_hl)
  vim.api.nvim_set_hl(0, "MdRenderLinkUnderline", { underline = true, default = true })
  set_derived("MdRenderLinkAnchor", { link = "DiagnosticHint" })
  set_derived("MdRenderLinkObsidian", { link = "Special" })
  -- MdRenderSplit shadow cursor (marks the unfocused side's matching line)
  vim.api.nvim_set_hl(0, "MdRenderShadowCursor", { link = "CursorLine", default = true })
  -- Preview float footer (status info drawn on the bottom border).
  -- The unfilled part of the progress bar follows FloatBorder so it blends
  -- into the border it is drawn on.
  vim.api.nvim_set_hl(0, "MdRenderFooter", { link = "FloatFooter", default = true })
  vim.api.nvim_set_hl(0, "MdRenderFooterName", { link = "FloatTitle", default = true })
  vim.api.nvim_set_hl(0, "MdRenderFooterBar", { link = "FloatTitle", default = true })
  vim.api.nvim_set_hl(0, "MdRenderFooterBarEmpty", { link = "FloatBorder", default = true })
  setup_heading_highlights(highlight)
  M.setup_inline_code_highlight()
  M.setup_image_placeholder_highlight()
  setup_container_highlights(highlight)
end

--- Set up image placeholder highlight group (MdRenderImagePlaceholder)
function M.setup_image_placeholder_highlight()
  local highlight = global_highlights()
  local normal_bg = highlight("NormalFloat").bg or highlight("Normal").bg or 0x1e1e2e
  local fg = highlight("Comment").fg or 0x888888
  local bg = blend_color(fg, normal_bg, 0.12)
  set_derived("MdRenderImagePlaceholder", { fg = fg, bg = bg })
end

--- Keep String's color and a distinct background even inside a heading.
function M.setup_inline_code_highlight()
  local highlight = global_highlights()
  local fg = highlight("String").fg
  local tint = highlight("Comment").fg or 0x888888
  local normal = highlight("Normal").bg
  local bg = blend_color(tint, highlight("NormalFloat").bg or normal or 0x1e1e2e, 0.3)
  if fg and normal and contrast(fg, bg) < 3 then
    -- String was chosen for Normal. Halve the tint to stay closer to that base.
    local candidate = blend_color(tint, normal, 0.15)
    if contrast(fg, candidate) >= 3 then bg = candidate end
  end
  set_derived("MdRenderInlineCode", { fg = fg, bg = bg })
end

-- A background change can also reload the colorscheme. Rebuild once after both.
local pending_theme
local function refresh_theme(event)
  -- Drop our defaults before a scheme or a later handler can explicitly set
  -- the same colors. A failed :colorscheme fires only ColorSchemePre.
  clear_derived(event.event == "OptionSet")
  if pending_theme then return end
  pending_theme = true
  vim.schedule(function()
    pending_theme = false
    -- A preview can set up interim defaults while the scheme is loading.
    clear_derived()
    M.setup_highlights()
    local size = package.loaded["md-render.text_size"]
    if size then size.reset_sgr_cache() end
    local preview = package.loaded["md-render.preview"]
    if preview then preview.rebuild_visible() end
  end)
end

vim.api.nvim_create_autocmd({ "ColorSchemePre", "ColorScheme" }, { callback = refresh_theme })
vim.api.nvim_create_autocmd("OptionSet", {
  pattern = "background",
  callback = function(event)
    if vim.v.option_new ~= vim.v.option_old then refresh_theme(event) end
  end,
})

-- Re-export submodules (preview is lazy-loaded to avoid circular dependency)
M.ContentBuilder = require("md-render.content_builder").ContentBuilder
M.Markdown = require "md-render.markdown"
M.MarkdownTable = require "md-render.markdown_table"
M.FloatWin = require "md-render.float_win"
M.TabWin = require "md-render.tab_win"
M.display_utils = require "md-render.display_utils"

-- Expose for testing
M._blend_color = blend_color

return setmetatable(M, {
  __index = function(t, k)
    if k == "preview" then
      t.preview = require "md-render.preview"
      return t.preview
    end
  end,
})
