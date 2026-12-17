vim.opt.rtp:prepend(vim.fn.getcwd())
vim.o.termguicolors = true
local render = require "md-render"
local checked, failures = 0, {}

local function check(ok, message)
  checked = checked + 1
  if not ok then table.insert(failures, message) end
end

local function hl(group)
  return vim.api.nvim_get_hl(0, { name = group, link = false })
end

local function colorscheme(groups, name)
  vim.api.nvim_create_autocmd("ColorScheme", {
    once = true,
    callback = function()
      for group, style in pairs(groups) do
        vim.api.nvim_set_hl(0, group, style)
      end
    end,
  })
  vim.cmd.colorscheme(name or "default")
  -- A custom NOTE can already have a foreground before the scheduled setup.
  local done = false
  vim.schedule(function()
    done = true
  end)
  assert(
    vim.wait(1000, function()
      return done
    end),
    "ColorScheme callbacks did not finish"
  )
end

local function channel(rgb, shift)
  return bit.band(bit.rshift(rgb, shift), 0xff)
end

local function luminance(rgb)
  local function linear(shift)
    local c = channel(rgb, shift) / 255
    return c <= 0.04045 and c / 12.92 or ((c + 0.055) / 1.055) ^ 2.4
  end
  return 0.2126 * linear(16) + 0.7152 * linear(8) + 0.0722 * linear(0)
end

local function readable_purple(group, message)
  local fg, bg = hl(group).fg, hl(group .. "Bg").bg
  local r, g, b = channel(fg, 16), channel(fg, 8), channel(fg, 0)
  check(b > r and r > g, ("%s: expected purple, got #%06x"):format(message, fg))
  local a, z = luminance(fg) + 0.05, luminance(bg) + 0.05
  local ratio = math.max(a, z) / math.min(a, z)
  check(ratio >= 4.5, ("%s: #%06x on #%06x gives %.2f:1"):format(message, fg, bg, ratio))
  return fg
end

-- Tokyo Night Storm's distinct Info, Hint and Special all sit near cyan.
colorscheme {
  NormalFloat = { bg = 0x1f2335 },
  DiagnosticInfo = { fg = 0x0db9d7 },
  DiagnosticHint = { fg = 0x1abc9c },
  DiagnosticOk = { fg = 0xb3f6c0 },
  DiagnosticError = { fg = 0xdb4b4b },
  Special = { fg = 0x2ac3de },
}
check(hl("MdRenderAlertNote").fg == 0x0db9d7, "NOTE keeps DiagnosticInfo")
check(hl("MdRenderAlertTip").fg == 0xb3f6c0, "TIP takes DiagnosticOk")
local pale = readable_purple("MdRenderAlertImportant", "Tokyo Night IMPORTANT")
check(hl("MdRenderAlertExample").fg == pale, "EXAMPLE uses the same purple on the same background")

-- quiet/light uses this gray float and a black Special. A cterm-only Ok has no RGB foreground to copy.
colorscheme {
  NormalFloat = { bg = 0xa8a8a8 },
  DiagnosticInfo = { fg = 0xadd8e6 },
  DiagnosticOk = { ctermfg = 2 },
  DiagnosticHint = { fg = 0xd3d3d3 },
  DiagnosticError = { fg = 0xff0000 },
  Special = { fg = 0x000000 },
}
check(hl("MdRenderAlertTip").fg == 0xd3d3d3, "TIP retains the theme's Hint when Ok has no RGB foreground")
local dark = readable_purple("MdRenderAlertImportant", "quiet IMPORTANT")
check(dark ~= pale and hl("MdRenderAlertExample").fg == dark, "changing the theme rebuilds both purple headers")

-- Neither purple reaches 4.5:1 on desert's float. Keep the more legible original foreground and tint.
local function check_fallback(special, fg, bg, message)
  colorscheme { Normal = { bg = 0x333333 }, NormalFloat = { bg = 0x666666 }, Special = special }
  for _, group in ipairs { "MdRenderAlertImportant", "MdRenderAlertExample" } do
    check(hl(group).fg == fg and hl(group .. "Bg").bg == bg, group .. " " .. message)
  end
end
check_fallback({ fg = 0xffde9b }, 0xffde9b, 0x75726b, "retains desert's 3.70:1 Special")
check_fallback({ ctermfg = 3 }, 0xffffff, 0x757575, "retains 4.61:1 white when Special has no RGB foreground")

-- On this float, the light purple reaches 4.5:1 only before its own tint is applied.
colorscheme {
  NormalFloat = { bg = 0x505050 },
  Special = { fg = 0xffffff },
  MdRenderAlertExample = { fg = 0xff0000 },
}
check(hl("MdRenderAlertImportant").fg == 0xffffff, "IMPORTANT evaluates contrast on its final tinted background")
check(hl("MdRenderAlertExampleBg").bg == 0x624848, "EXAMPLE tints its background with its explicit red foreground")

-- Model default's exact NOTE/IMPORTANT collision on a mid-gray background that can support a pale purple.
colorscheme {
  Normal = { bg = 0x4a4a4a },
  NormalFloat = {},
  Special = { link = "DiagnosticInfo" },
  Pmenu = { bg = 0xffffff },
  MdRenderAlertImportantBg = { link = "Pmenu" },
  MdRenderAlertTip = { fg = 0xff0000, italic = true },
}
render.setup_alert_highlights()
check(hl("MdRenderAlertImportantBg").bg == 0xffffff, "a linked explicit alert background wins")
check(
  readable_purple("MdRenderAlertImportant", "IMPORTANT on a white override") ~= hl("MdRenderAlertNote").fg,
  "IMPORTANT separates from NOTE when Special links to DiagnosticInfo"
)
check(
  readable_purple("MdRenderAlertExample", "EXAMPLE on the dark float") ~= hl("MdRenderAlertImportant").fg,
  "one alert background override does not change the other type"
)
local tip = hl "MdRenderAlertTip"
check(tip.fg == 0xff0000 and tip.italic, "an explicit header survives setup")
check(hl("MdRenderAlertTipBg").bg == 0x5c4343, "the automatic tint follows the explicit red foreground")

-- zaibatsu reverses the window and float palettes. Both kinds of preview
-- share these groups, so changing only the background loses the float text.
local function check_pair(group, fg, bg)
  local actual = hl(group)
  check(actual.fg == fg and actual.bg == bg, group .. " got " .. vim.inspect(actual))
end
colorscheme({}, "zaibatsu")
check_pair("MdRenderAlertNoteBg", 0xffffff, 0x1e1637)
check_pair("MdRenderDetailsBg", 0xffffff, 0x1e123a)
check_pair("MdRenderAlertImportantBg", 0xffffff, 0x23143a)
check(readable_purple("MdRenderAlertImportant", "zaibatsu IMPORTANT") == pale, "purple follows the new tint")

colorscheme({ MdRenderAlertImportantBg = { link = "MdRenderAlertNoteBg" } }, "zaibatsu")
readable_purple("MdRenderAlertImportant", "IMPORTANT on the NOTE background")
colorscheme({ MdRenderAlertNote = { link = "MdRenderAlertImportant" } }, "zaibatsu")
readable_purple("MdRenderAlertNote", "NOTE with the IMPORTANT label")

-- Inline styles can borrow a label whose color is already determined.
colorscheme({
  MdRenderLink = { link = "MdRenderAlertImportant" },
  MdRenderAlertImportantBg = { bg = 0x101010 },
}, "zaibatsu")
check_pair("MdRenderAlertNoteBg", 0xffffff, 0x1e1637)
check_pair("MdRenderDetailsBg", 0xffffff, 0x1e123a)
colorscheme({ MdRenderAlertTip = { link = "MdRenderImagePlaceholder" } }, "zaibatsu")
check_pair("MdRenderAlertTipBg", 0xffffff, render._blend_color(hl("MdRenderImagePlaceholder").fg, hl("Normal").bg, 0.1))

-- These links cross three containers. A light border permits a dark details
-- tint, while a dark border needs the original light tint.
for _, border in ipairs { 0xafafff, 0x182039 } do
  colorscheme({
    FloatBorder = { fg = border },
    MdRenderAlertImportantBg = { link = "mdrenderalertnotebg" },
    MdRenderAlertNote = { link = "MdRenderAlertExample" },
    MdRenderAlertExampleBg = { link = "MdRenderDetailsBg" },
  }, "zaibatsu")
  for _, group in ipairs { "MdRenderAlertImportant", "MdRenderAlertNote", "MdRenderAlertExample" } do
    readable_purple(group, group .. " with linked colors")
  end
  check(hl("MdRenderAlertNoteBg").fg == (border == 0xafafff and 0xffffff or nil), "NOTE follows the linked label")
end

-- Sharing a label one way and a background the other way is a valid pair.
colorscheme({
  MdRenderAlertNote = { link = "MdRenderAlertImportant" },
  MdRenderAlertImportantBg = { link = "MdRenderAlertNoteBg" },
  MdRenderAlertTip = { link = "MdRenderAlertWarning" },
}, "zaibatsu")
check_pair("MdRenderAlertNoteBg", 0xffffff, 0x1e1637)
readable_purple("MdRenderAlertImportant", "shared label and background")
check(hl("MdRenderAlertTipBg").bg == hl("MdRenderAlertWarningBg").bg, "TIP tints with its linked foreground")
check(vim.api.nvim_get_hl(0, { name = "MdRenderAlertNote" }).link == "MdRenderAlertImportant", "keep the label link")

colorscheme({
  FloatBorder = { fg = 0x182039 },
  MdRenderAlertNote = { link = "MdRenderDetailsBar" },
  MdRenderDetailsBg = { link = "MdRenderAlertNoteBg" },
  MdRenderAlertTip = { link = "MdRenderAlertImportant" },
  MdRenderAlertImportantBg = { link = "MdRenderAlertTipBg" },
}, "zaibatsu")
check_pair("MdRenderAlertNoteBg", nil, 0xf7fbfd)
check_pair("MdRenderAlertTipBg", 0xffffff, 0x23143a)

-- An actual link cycle has no color to borrow. Leave both links in place
-- and still set up unrelated blocks.
colorscheme({
  MdRenderAlertNote = { link = "MdRenderAlertTip" },
  MdRenderAlertTip = { link = "MdRenderAlertNote" },
}, "zaibatsu")
check(vim.api.nvim_get_hl(0, { name = "MdRenderAlertNote" }).link == "MdRenderAlertTip", "keep NOTE link")
check(vim.api.nvim_get_hl(0, { name = "MdRenderAlertTip" }).link == "MdRenderAlertNote", "keep TIP link")
check_pair("MdRenderAlertImportantBg", 0xffffff, 0x23143a)

-- Emphasis is a local style. Its foreground must not disable the tint for
-- ordinary text elsewhere, or acquire an extra background like a mark.
colorscheme({ Bold = { fg = 0x182039, bold = true }, Italic = { fg = 0x182039, italic = true } }, "zaibatsu")
check_pair("Bold", 0x182039, nil)
check_pair("Italic", 0x182039, nil)
check_pair("MdRenderAlertNoteBg", 0xffffff, 0x1e1637)
check_pair("MdRenderDetailsBg", 0xffffff, 0x1e123a)

-- Partial styles inherit a color from the block or window. Check that a
-- replacement preserves both inherited and explicit foregrounds.
for _, groups in ipairs {
  { MdRenderH1 = { bg = 0xffffff } },
  { MdRenderLink = { fg = 0x182039 } },
  { MdRenderTag = { fg = 0x182039 } },
  { MdRenderMath = { fg = 0x182039 } },
  { MdRenderInlineCode = { bg = 0xffffff } },
  { String = {} },
  { MdRenderLink = { link = "mdrenderalertimportant" }, MdRenderAlertImportantBg = { bg = 0xffffff } },
  {
    MdRenderLink = { link = "@markup.link.markdown" },
    ["@markup.link"] = { link = "MdRenderAlertImportant" },
    MdRenderAlertImportantBg = { bg = 0xffffff },
  },
  { MdRenderAlertNote = { link = "MdRenderDetailsBar" }, FloatBorder = { fg = 0x182039 } },
} do
  colorscheme(groups, "zaibatsu")
  check_pair("MdRenderAlertNoteBg", nil, 0xf7fbfd)
end

-- Global defaults must not depend on the window that happened to reload the theme.
vim.wo.winhighlight = "MdRenderH1:DiagnosticInfo"
vim.cmd "redraw!"
colorscheme({ MdRenderH1 = { fg = 0x182039 }, MdRenderDetailsBg = { bg = 0xabcdef } }, "zaibatsu")
vim.wo.winhighlight = ""
vim.cmd "redraw!"
check_pair("MdRenderAlertNoteBg", nil, 0xf7fbfd)
check_pair("MdRenderDetailsBg", nil, 0xabcdef)
colorscheme({ NormalFloat = { bg = 0xffffff } }, "zaibatsu")
check_pair("MdRenderAlertNoteBg", nil, 0xf7fbfd)

-- A theme change can clear a link but leave its name in nvim_get_hl().
-- Even in a mapped window, only an explicit empty capture stops inheritance.
vim.wo.winhighlight = "@markup.heading.1.markdown:DiagnosticInfo"
vim.cmd "redraw!"
colorscheme({ ["@markup.heading.1.markdown"] = { link = "Title" } }, "zaibatsu")
colorscheme({ ["@markup.heading.1"] = { fg = 0x556677, bg = 0xeeddcc } }, "zaibatsu")
check_pair("MdRenderH1", 0x556677, 0xeeddcc)
colorscheme({ ["@markup.heading"] = { fg = 0x182039 }, ["@markup.heading.1.markdown"] = {} }, "zaibatsu")
check(hl("MdRenderH1").fg == hl("Title").fg, "an explicitly cleared heading falls back to Title")
check(hl("MdRenderH2").fg == 0x182039, "a missing capture still inherits its parent")
vim.wo.winhighlight = ""

-- Code keeps String's foreground. Only replace an unreadable default tint
-- when the alternative clears the contrast threshold.
vim.wo.winhighlight = "String:ErrorMsg,NormalFloat:Normal"
vim.cmd "redraw!"
colorscheme({}, "evening")
vim.wo.winhighlight = ""
vim.cmd "redraw!"
check_pair("MdRenderInlineCode", 0xffa0a0, 0x3f4352)
colorscheme({}, "elflord")
check_pair("MdRenderInlineCode", 0xff00ff, 0x131826)
colorscheme({ MdRenderInlineCode = { fg = 0x121212, bg = 0x131313 } }, "evening")
check_pair("MdRenderInlineCode", 0x121212, 0x131313)
for _, fg in ipairs { 0x000000, 0xeeeeee } do
  colorscheme {
    Normal = { bg = 0xffffff },
    NormalFloat = { bg = 0xdddddd },
    Comment = { fg = 0xffffff },
    String = { fg = fg },
  }
  check_pair("MdRenderInlineCode", fg, 0xe7e7e7)
end

assert(#failures == 0, table.concat(failures, "\n"))
print(("alert_color_test: %d assertions passed"):format(checked))
