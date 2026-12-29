-- Run: nvim --headless -u NONE --noplugin -l tests/cover_test.lua
package.path = vim.fn.getcwd() .. "/lua/?.lua;" .. package.path
local cover = require "md-render.cover"

local other = vim.api.nvim_get_current_win()
vim.o.showtabline = 0
vim.cmd "tab split"
local win = vim.api.nvim_get_current_win()
vim.wo.wrap = false
vim.o.showmode = false
vim.opt.shortmess:append "c"
vim.o.completeopt = "menuone,noselect"
vim.o.pumwidth, vim.o.pumheight = 8, 3

-- Keep the default headless grid. Fill every cell except the cursor line so
-- that even padding and empty border cells can be measured from the screen.
local height, width = vim.api.nvim_win_get_height(win), vim.o.columns
assert(vim.deep_equal(cover.frame_rect(win), { top = 1, left = 1, bottom = height, right = width }))
local buf = vim.api.nvim_create_buf(false, true)
vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "X" })
local high =
  vim.api.nvim_open_win(buf, false, { relative = "editor", row = 0, col = 0, width = 1, height = 1, zindex = 101 })
local above = { top = 1, left = 1, bottom = 1, right = 1 }
local items = { "aaa", "bbb", "ccc", "ddd", "eee" }
local checked = 0
local function check_menu(border, count, row, spaces, rtl)
  vim.o.pumborder, vim.wo.rightleft = border, rtl or false
  local lines = vim.fn["repeat"]({ string.rep("X", width) }, height)
  lines[row] = string.rep(" ", spaces)
  vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
  vim.api.nvim_win_set_cursor(win, { row, 0 })
  local actual, hidden, over
  local frame = { top = height + 1, left = width + 1, bottom = 0, right = 0 }
  vim.keymap.set("i", "<F2>", function()
    vim.fn.complete(vim.fn.col ".", vim.list_slice(items, 1, count))
    vim.cmd "redraw"
    actual, hidden, over = cover.rects(win), cover.rects(other), cover.rects(high)
    for y = 1, height do
      if y ~= row then
        for x = 1, width do
          if vim.fn.screenstring(y, x) ~= "X" then
            frame.left, frame.right = math.min(frame.left, x), math.max(frame.right, x)
            frame.top, frame.bottom = math.min(frame.top, y), y
          end
        end
      end
    end
  end)
  vim.api.nvim_feedkeys(vim.keycode "A<F2><Esc>", "xt", false)
  local context = ("border=%s count=%d row=%d spaces=%d rtl=%s"):format(border, count, row, spaces, tostring(rtl))
  assert(frame.bottom > 0, "no menu on screen " .. context)
  assert(
    vim.deep_equal(actual, { above, frame }),
    context .. " got " .. vim.inspect(actual) .. " expected " .. vim.inspect(frame)
  )
  assert(#hidden == 0, "completion leaked into another tab")
  assert(#over == 0, "insert completion covered a higher float")
  assert(vim.deep_equal(cover.rects(win), { above }), "closing the menu left a cover")
  checked = checked + 1
end

for _, border in ipairs { "", "none", "single", "shadow", "+,-,+,|,+,-,+,|" } do
  check_menu(border, 2, 1, 8)
  check_menu(border, 5, 1, 8)
  check_menu(border, 2, 1, 0)
  check_menu(border, 5, height, width - 2)
  check_menu(border, 5, 1, 8, true)
end
vim.api.nvim_win_set_config(high, { height = 3, border = { "", "-", "+", "|", "", "", "", "" } })
vim.wo[high].winbar = "bar"
assert(vim.deep_equal(cover.frame_rect(high), { top = 1, left = 1, bottom = 4, right = 2 }))
print(("cover_test: %d popup frames passed"):format(checked))
