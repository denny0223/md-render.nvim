-- The highlight groups follow the colorscheme and 'background'
-- Run: nvim --headless -u NONE --noplugin -l tests/colorscheme_test.lua

package.path = vim.fn.getcwd() .. "/lua/?.lua;" .. vim.fn.getcwd() .. "/lua/?/init.lua;" .. package.path

local M = require "md-render"

local pass_count = 0
local fail_count = 0

local function assert_true(val, msg)
  if val then
    pass_count = pass_count + 1
  else
    fail_count = fail_count + 1
    print("FAIL: " .. msg)
  end
end

local GROUPS = {
  "MdRenderH1",
  "MdRenderAlertNote",
  "MdRenderAlertNoteBg",
  "MdRenderAlertImportant",
  "MdRenderAlertImportantBg",
  "MdRenderLink",
  "MdRenderDetailsBg",
  "MdRenderDetailsBar",
  "MdRenderHighlight",
  "MdRenderImagePlaceholder",
  "MdRenderInlineCode",
}

local function snapshot()
  local ret = {}
  for _, name in ipairs(GROUPS) do
    ret[name] = vim.api.nvim_get_hl(0, { name = name, link = false })
    ret[name].default = nil
  end
  return ret
end

--- Let the scheduled refresh run
local function settle()
  local done = false
  vim.schedule(function()
    done = true
  end)
  assert(
    vim.wait(1000, function()
      return done
    end),
    "theme refresh did not finish"
  )
end

local function assert_defined(msg)
  for name, hl in pairs(snapshot()) do
    assert_true(next(hl) ~= nil, msg .. ": " .. name .. " is defined")
  end
end

local function check_inheritance()
  local colors = M.display_utils.container_colors()
  for _, name in ipairs {
    "MdRenderH1",
    "MdRenderTag",
    "MdRenderMath",
    "MdRenderLink",
    "MdRenderLinkAnchor",
    "MdRenderLinkObsidian",
  } do
    assert_true(colors[name].inherits, name .. " can still borrow its container's colors")
  end
  assert_true(not colors.MdRenderHighlight.paired, "the default marker keeps its original priority")
end

vim.o.background = "dark"
vim.api.nvim_set_hl(0, "MdRenderH6", { fg = 0x445566, default = true })
M.setup_highlights()
check_inheritance()
local dark = snapshot()
assert_defined "at first"

-- Without a colorscheme, 'background' changes the built-in colors and nothing
-- clears the groups
vim.o.background = "light"
settle()
local light = snapshot()
assert_defined "built-in, light"
for _, name in ipairs {
  "MdRenderH1",
  "MdRenderAlertNoteBg",
  "MdRenderAlertImportant",
  "MdRenderAlertImportantBg",
  "MdRenderDetailsBg",
  "MdRenderInlineCode",
  "MdRenderImagePlaceholder",
  "MdRenderLink",
} do
  assert_true(not vim.deep_equal(dark[name], light[name]), name .. " differs between dark and light")
end
check_inheritance()
for _, background in ipairs { "dark", "light", "dark" } do
  M.setup_highlights()
  vim.o.background = background
  settle()
  assert_true(vim.deep_equal(background == "dark" and dark or light, snapshot()), "repeat " .. background)
  check_inheritance()
  assert_true(vim.api.nvim_get_hl(0, { name = "MdRenderH6" }).fg == 0x445566, "do not claim a pre-existing default")
end

-- A missing scheme fires ColorSchemePre alone.
assert_true(not pcall(vim.cmd.colorscheme, "md_render_missing_scheme"), "the colorscheme does not exist")
settle()
assert_true(vim.deep_equal(dark, snapshot()), "a failed colorscheme leaves the previous palette usable")
check_inheritance()

-- Ex relinks can retain the old default flag. Reopening a preview must not
-- turn an override into a plugin-owned definition on the next switch.
vim.api.nvim_set_hl(0, "MdRenderInlineCode", { fg = 0x123456, bg = 0x654321, italic = true })
vim.api.nvim_set_hl(0, "MdRenderAlertTip", { fg = 0xcc4400 })
vim.api.nvim_set_hl(0, "MdRenderAlertImportantBg", { link = "Pmenu" })
vim.cmd "hi! link MdRenderLink StatusLine"
vim.cmd "hi! link MdRenderLinkAnchor Special"
M.setup_highlights()
vim.api.nvim_create_autocmd("OptionSet", {
  pattern = "background",
  once = true,
  callback = function()
    vim.api.nvim_set_hl(0, "MdRenderAlertNote", dark.MdRenderAlertNote)
  end,
})
vim.o.background = "light"
settle()
assert_true(
  vim.deep_equal(vim.api.nvim_get_hl(0, { name = "MdRenderAlertNote" }), dark.MdRenderAlertNote),
  "a later background handler can pin the previous label color"
)
local code = vim.api.nvim_get_hl(0, { name = "MdRenderInlineCode" })
assert_true(code.fg == 0x123456 and code.bg == 0x654321 and code.italic, "keep explicit attributes")
local float = vim.api.nvim_get_hl(0, { name = "NormalFloat", link = false })
local tip = vim.api.nvim_get_hl(0, { name = "MdRenderAlertTipBg" })
assert_true(tip.bg == M._blend_color(0xcc4400, float.bg, 0.1), "refresh the tint of an explicit label")
for name, link in pairs {
  MdRenderLink = "StatusLine",
  MdRenderLinkAnchor = "Special",
  MdRenderAlertImportantBg = "Pmenu",
} do
  assert_true(vim.api.nvim_get_hl(0, { name = name }).link == link, "preserve the link for " .. name)
end
assert_true(not M.display_utils.container_colors().MdRenderLinkAnchor.inherits, "an explicit link stays explicit")

-- An explicit color or link can be identical to our previous default.
vim.api.nvim_create_autocmd("ColorScheme", {
  once = true,
  callback = function()
    vim.api.nvim_set_hl(0, "MdRenderH1", light.MdRenderH1)
    vim.cmd "hi! link MdRenderLinkObsidian Special"
  end,
})
vim.cmd.colorscheme "habamax"
settle()
assert_defined "after :colorscheme"
assert_true(
  vim.deep_equal(vim.api.nvim_get_hl(0, { name = "MdRenderH1" }), light.MdRenderH1),
  "a later colorscheme handler can pin the previous heading color"
)
assert_true(
  vim.api.nvim_get_hl(0, { name = "MdRenderLinkObsidian" }).link == "Special"
    and not M.display_utils.container_colors().MdRenderLinkObsidian.inherits,
  "a matching link stays explicit"
)
assert_true(
  vim.api.nvim_get_hl(0, { name = "MdRenderInlineCode" }).fg
    == vim.api.nvim_get_hl(0, { name = "String", link = false }).fg,
  "the colors come from the new colorscheme"
)

-- A scheme need not run :hi clear. A preview can reopen before it finishes.
vim.api.nvim_exec_autocmds("ColorSchemePre", { pattern = "partial" })
vim.cmd "hi! link MdRenderLinkAnchor DiagnosticHint"
vim.api.nvim_exec_autocmds("ColorScheme", { pattern = "partial" })
M.setup_highlights()
vim.api.nvim_set_hl(0, "Underlined", { fg = 0x321012 })
settle()
assert_true(not M.display_utils.container_colors().MdRenderLinkAnchor.inherits, "respect a scheme's explicit link")
assert_true(vim.api.nvim_get_hl(0, { name = "MdRenderLink" }).fg == 0x321012, "refresh a partial colorscheme")
assert_true(
  vim.deep_equal(vim.api.nvim_get_hl(0, { name = "MdRenderH1" }), light.MdRenderH1),
  "a partial colorscheme keeps explicit headings"
)

-- A handler registered later than ours is still seen
vim.api.nvim_create_autocmd("ColorScheme", {
  callback = function()
    vim.api.nvim_set_hl(0, "@markup.heading.1.markdown", { fg = 0x123456 })
    vim.api.nvim_set_hl(0, "MdRenderDetailsBg", { bg = 0x654321 })
  end,
})
vim.cmd.colorscheme "habamax"
settle()
assert_true(
  vim.api.nvim_get_hl(0, { name = "MdRenderH1" }).fg == 0x123456,
  "headings follow the group set in a later handler"
)
assert_true(
  vim.api.nvim_get_hl(0, { name = "MdRenderDetailsBg" }).bg == 0x654321,
  "a group the user defines is left alone"
)

-- A colorscheme that gives headings no color, then one that does
vim.api.nvim_create_autocmd("ColorScheme", {
  callback = function()
    vim.api.nvim_set_hl(0, "@markup.heading.1.markdown", { fg = vim.g.test_heading })
  end,
})
vim.cmd.colorscheme "habamax"
settle()
assert_true(vim.api.nvim_get_hl(0, { name = "MdRenderH1" }).link == "Title", "headings without a color use Title")
vim.g.test_heading = 0xabcdef
vim.cmd.colorscheme "habamax"
settle()
assert_true(vim.api.nvim_get_hl(0, { name = "MdRenderH1" }).fg == 0xabcdef, "and take a color again")

print(string.format("\ncolorscheme_test: %d passed, %d failed", pass_count, fail_count))
if fail_count > 0 then os.exit(1) end
