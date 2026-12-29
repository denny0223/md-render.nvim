-- A redraw under 'eventignore' must only touch the owner whose layout changed.
vim.env.TMUX, vim.env.TMUX_PANE = nil, nil
vim.env.TERM_PROGRAM, vim.env.GHOSTTY_RESOURCES_DIR, vim.env.WEZTERM_EXECUTABLE = "kitty", nil, nil
package.path = vim.fn.getcwd() .. "/lua/?.lua;" .. vim.fn.getcwd() .. "/lua/?/init.lua;" .. package.path
local api = vim.api
local image, display = require "md-render.image", require "md-render.display_utils"
vim.o.showtabline = 0
image._set_kitty_supported(true)
image._test_cell_size = { cell_w = 1, cell_h = 1 }
local path = vim.fn.getcwd() .. "/tests/fixtures/test_4x4.png"
local ns = api.nvim_create_namespace "image_overlay_test"
local sent = {}
api.nvim_ui_send = function(bytes)
  sent[#sent + 1] = bytes
end

local function redraw()
  sent = {}
  vim.cmd "redraw"
  local done = false
  vim.schedule(function()
    done = true
  end)
  assert(vim.wait(1000, function()
    return done
  end, 5))
  return table.concat(sent)
end

local function setup(win)
  local placements = {}
  for row = 0, 8, 8 do
    placements[#placements + 1] = { path = path, line = row, col = 0, cols = 15, rows = 7, img_w = 4, img_h = 4 }
  end
  local state = assert(display.setup_images(win, { image_placements = placements }, ns))
  assert(
    vim.wait(2000, function()
      return state.image_ids[path]
        and not state.redraw_timer
        and table.concat(sent):find("a=p,i=" .. state.image_ids[path] .. ",c=", 1, true)
    end, 5),
    "missing initial placement"
  )
  return state, state.image_ids[path]
end

local buf = api.nvim_get_current_buf()
api.nvim_buf_set_lines(buf, 0, -1, false, vim.fn["repeat"]({ "" }, 20))
vim.cmd "leftabove vsplit"
local left, id = setup(api.nvim_get_current_win())
local right, other = setup(vim.fn.win_getid(vim.fn.winnr "l"))
assert(id ~= other)
vim.o.eventignore = "all"
local function float(col, buffer)
  return api.nvim_open_win(buffer or api.nvim_create_buf(false, true), false, {
    relative = "editor",
    row = 1,
    col = col,
    width = buffer and 25 or 4,
    height = buffer and 16 or 2,
    style = "minimal",
  })
end
local function move(win, col)
  api.nvim_win_set_config(win, { relative = "editor", row = 1, col = col })
end

for _, ignored in ipairs { "CursorMoved,User", "all" } do
  vim.o.eventignore = ignored
  display.announce_repaint "heading_image"
  local replay = redraw()
  for _, target in ipairs { id, other } do
    assert(replay:find("a=p,i=" .. target .. ",", 1, true), "restore both splits after :mode")
  end
  assert(redraw() == "", "replaying the erased images must settle")
end

local f = float(4)
local bytes = redraw()
assert(bytes:find("a=d,d=i,i=" .. id .. ",", 1, true))
assert(not bytes:find "a=d,d=[aA]" and not bytes:find("i=" .. other .. ",", 1, true))
assert(not bytes:find("a=t,", 1, true), "a moving overlay must reuse the upload")
assert(select(2, bytes:gsub("a=p,i=" .. id .. ",c=", "")) == 5, "four pieces and one untouched occurrence")
assert(redraw() == "", "the next unchanged redraw should be silent")
local away = float(20)
assert(redraw() == "", "a second float outside the images must not replay them")
move(away, 25)
assert(redraw() == "", "an unrelated move in the same split must be silent")
api.nvim_win_close(away, true)
assert(redraw() == "")
move(f, 47)
bytes = redraw()
assert(
  bytes:find("i=" .. other .. ",", 1, true) and bytes:find("i=" .. id .. ",", 1, true),
  "restore left and cut right"
)
api.nvim_win_close(f, true)
assert(not redraw():find("i=" .. id .. ",", 1, true), "the left split has not changed")

-- Cancelling completion can dismiss the popup without a grid redraw.
vim.o.completeopt = "menuone,noselect"
local menu
vim.keymap.set("i", "<F2>", function()
  vim.fn.complete(1, { "one", "two", "three" })
  menu = redraw()
  assert(vim.fn.pum_getpos().row)
  sent = {}
end)
api.nvim_feedkeys(vim.keycode "i<F2><C-e><Esc>", "xt", false)
assert(menu:match("a=p,i=" .. id .. ",c=%d+,r=%d+,x="), "opening completion must cut the image")
assert(
  vim.wait(1000, function()
    return select(2, table.concat(sent):gsub("a=p,i=" .. id .. ",c=15,r=7", "")) == 2
  end, 5),
  "restore the image on dismissal without forcing another redraw"
)

assert(not table.concat(sent):find("i=" .. other .. ",", 1, true), "completion repainted the other split")

-- Let the scheduled overlay check run before dismissing the command-line menu.
vim.o.wildoptions, vim.o.wildmode, vim.o.pumheight = "pum", "full", vim.o.lines - 12
sent = {}
vim.schedule(vim.schedule_wrap(function()
  api.nvim_input "<C-e><Esc>"
end))
api.nvim_feedkeys(vim.keycode ":set <Tab>", "xt!", false)
assert(table.concat(sent):match("a=p,i=" .. id .. ",c=%d+,r=%d+,x="), "command-line completion did not cut the image")

-- The hidden preview has no reason to react to another tab's popup.
vim.cmd "tabnew"
redraw()
api.nvim_feedkeys(vim.keycode "i<F2><Esc>", "xt", false)
assert(menu == "" and redraw() == "", "completion repainted a hidden tab")
vim.cmd "tabclose"
redraw()
display.cleanup_images(left)
display.cleanup_images(right)

local owner = float(5, buf)
local state, owned = setup(owner)
move(owner, 9)
assert(redraw():find("\27[2;10H\27_Ga=p,i=" .. owned .. ",", 1, true), "follow the owner's new screen position")
api.nvim_win_set_config(owner, { hide = true })
bytes = redraw()
assert(
  bytes:find("a=d,d=i,i=" .. owned .. ",", 1, true) and not bytes:find(",c=15,", 1, true),
  "withdraw a hidden owner's placements"
)
f = float(12)
assert(redraw() == "", "a hidden owner cannot paint under another float")
api.nvim_win_set_config(owner, { hide = false })
assert(redraw():find("a=p,i=" .. owned .. ",c=", 1, true), "restore the visible owner")
api.nvim_win_close(owner, true)
redraw()
assert(state.closed and state.anim_timer:is_closing(), "retire orphaned placements even without WinClosed")
api.nvim_win_close(f, true)
assert(redraw() == "", "cleanup detached the watcher")
-- Moving a float reuses the current frame. The next ordinary timer tick must
-- also respect the hole, even when no further UI events arrive.
local gif = vim.fn.getcwd() .. "/assets/demo/test_animated.gif"
image.extract_frames_async = function(_, callback)
  callback { path, path }
end
local animated = display.setup_images(api.nvim_get_current_win(), {
  image_placements = { { path = gif, animated = true, line = 0, col = 0, cols = 15, rows = 7, img_w = 4, img_h = 4 } },
}, ns)
assert(vim.wait(2000, function()
  return animated.anims[gif] and not animated.redraw_timer and animated.anim_timer:is_active()
end, 5))
animated.anim_timer:stop()
local anim = animated.anims[gif]
local frame = anim.current
f = float(4)
local function pieces(output, index)
  return select(2, output:gsub("a=p,i=" .. anim.frame_ids[index] .. ",c=", ""))
end
bytes = redraw()
assert(bytes:find("a=d,d=i,i=" .. anim.frame_ids[frame] .. ",", 1, true), "clear the uncut frame")
assert(pieces(bytes, frame) == 4 and anim.current == frame, "overlay changed the animation frame")
sent = {}
animated.start_anim_timer()
assert(
  vim.wait(1500, function()
    return anim.current ~= frame and pieces(table.concat(sent), anim.current) == 4
  end, 5),
  "an animation frame covered the float"
)
assert(table.concat(sent):find("a=d,d=i,i=" .. anim.frame_ids[frame] .. ",", 1, true), "clear the previous frame")
display.cleanup_images(animated)
api.nvim_win_close(f, true)
print "Overlay ownership: split isolation, native completion, owner movement, hiding and retirement OK"
