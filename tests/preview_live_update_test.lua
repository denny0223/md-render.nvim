-- Test that the float and tab previews follow changes to their source
-- Run: nvim --headless -u NONE --noplugin -l tests/preview_live_update_test.lua

package.path = vim.fn.getcwd() .. "/lua/?.lua;" .. vim.fn.getcwd() .. "/lua/?/init.lua;" .. package.path

local preview = require "md-render.preview"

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

local function test(name, fn)
  local ok, err = pcall(fn)
  if not ok then
    fail_count = fail_count + 1
    print("ERROR: " .. name .. ": " .. tostring(err))
  end
end

local tmpdir = vim.fn.tempname()
vim.fn.mkdir(tmpdir, "p")

--- Write `lines` to `path` the way another program would: without Neovim.
local function write_outside(path, lines, replace)
  local old = vim.uv.fs_stat(path)
  local target = replace and path .. ".tmp" or path
  local f = assert(io.open(target, "w"))
  f:write(table.concat(lines, "\n") .. "\n")
  f:close()
  -- :checktime compares timestamps, even for a replacement inode.
  if old then assert(vim.uv.fs_utime(target, old.atime.sec, old.mtime.sec - 2)) end
  if replace then assert(vim.uv.fs_rename(target, path)) end
end

-- Include stopped handles. A cancelled timer stays allocated until closed.
local function open_handles(kind)
  local count = 0
  vim.uv.walk(function(handle)
    if handle:get_type() == kind and not handle:is_closing() then count = count + 1 end
  end)
  return count
end

--- Open `lines` as a Markdown file in the current window.
---@return integer bufnr, string path
local function open_md_file(name, lines)
  local path = tmpdir .. "/" .. name .. ".md"
  write_outside(path, lines)
  vim.cmd("edit " .. vim.fn.fnameescape(path))
  return vim.api.nvim_get_current_buf(), path
end

local function render_text()
  return table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
end

--- Wait until the current (render) buffer shows `needle`.
local function wait_for_render(needle)
  return vim.wait(3000, function()
    return render_text():find(needle, 1, true) ~= nil
  end, 20)
end

--- Close the preview the way a user would: close its window.
local function close_preview()
  if vim.b.md_render then vim.api.nvim_win_close(0, true) end
  vim.wait(50)
end

local openers = {
  float = preview.show,
  tab = preview.show_tab,
}

for kind, open in pairs(openers) do
  test(kind .. ": follows a change made to the source buffer", function()
    local src = open_md_file(kind .. "-buffer", { "# Before" })
    open()
    assert_true(vim.api.nvim_get_current_buf() ~= src, kind .. ": preview should be the current buffer")
    assert_true(render_text():find("Before", 1, true) ~= nil, kind .. ": preview should show the source")

    -- The preview stays current, so TextChanged never fires for the source.
    vim.api.nvim_buf_set_lines(src, 0, -1, false, { "# Edited" })
    assert_true(wait_for_render "Edited", kind .. ": preview should show the edited source")

    close_preview()
    pcall(vim.api.nvim_buf_delete, src, { force = true })
  end)

  test(kind .. ": follows a write to the file from another process", function()
    local src, path = open_md_file(kind .. "-file", { "# Before" })
    open()
    assert_true(render_text():find("Before", 1, true) ~= nil, kind .. ": preview should show the source")

    write_outside(path, { "# Rewritten" })
    assert_true(wait_for_render "Rewritten", kind .. ": preview should show the rewritten file")
    assert_true(
      vim.api.nvim_buf_get_lines(src, 0, 1, false)[1] == "# Rewritten",
      kind .. ": source buffer should have been reloaded"
    )

    close_preview()
    pcall(vim.api.nvim_buf_delete, src, { force = true })
  end)
end

test("tab: follows the first write, saveas and atomic replacements", function()
  local path, moved = tmpdir .. "/new.md", tmpdir .. "/moved.md"
  vim.cmd.edit(path)
  local src = vim.api.nvim_get_current_buf()
  vim.api.nvim_buf_set_lines(src, 0, -1, false, { "# First" })
  preview.show_tab()
  vim.cmd.write()
  write_outside(path, { "# Created" })
  assert_true(wait_for_render "Created", "first write should start watching the new file")

  vim.api.nvim_buf_call(src, function()
    vim.cmd.saveas(moved)
  end)
  write_outside(moved, { "# Replaced" }, true)
  assert_true(wait_for_render "Replaced", "saveas should move the watch to the new path")
  write_outside(moved, { "# Next edit" })
  assert_true(wait_for_render "Next edit", "a replacement should not lose the next write")

  close_preview()
  vim.api.nvim_buf_delete(src, { force = true })
end)

test("tab: assigning the first filename keeps the preview alive", function()
  vim.cmd.enew()
  local src, path = vim.api.nvim_get_current_buf(), tmpdir .. "/unnamed.md"
  vim.bo[src].filetype = "markdown"
  vim.api.nvim_buf_set_lines(src, 0, -1, false, { "# Untitled" })
  preview.auto_on()
  local toggle = preview._toggle_sessions[src]
  preview.toggle()
  preview.show_tab()
  local render = vim.api.nvim_get_current_buf()
  vim.api.nvim_buf_call(src, function()
    vim.cmd.write(path)
  end)
  assert_true(vim.api.nvim_get_current_buf() == render, "naming the source should preserve the open preview")
  assert_true(preview._toggle_sessions[src] == toggle, "the same source should keep its toggle session")
  local events = vim.api.nvim_get_autocmds { group = preview._auto_augroup(src), buffer = src, event = "InsertLeave" }
  assert_true(#events == 1, "the source should retain its auto transition")
  write_outside(path, { "# Named" })
  assert_true(wait_for_render "Named", "the preview should watch the newly assigned path")
  vim.api.nvim_buf_delete(src, { force = true })
  assert_true(not vim.api.nvim_buf_is_valid(render), "a later source wipe should still dispose the preview")
  assert_true(preview._toggle_sessions[src] == nil, "a later source wipe should still drop the toggle session")
end)

test("float: closing after a burst releases timers and file watches", function()
  local src, path = open_md_file("burst", { "# Before" })
  local timers, watches = open_handles "timer", open_handles "fs_event"
  preview.show()
  for i = 1, 1000 do
    vim.api.nvim_buf_set_lines(src, 0, -1, false, { "# Edit " .. i })
  end
  assert_true(wait_for_render "Edit 1000", "preview should show the last edit")
  for i = 1, 5 do
    write_outside(path, { "# Disk " .. i })
    vim.wait(10)
  end
  vim.api.nvim_buf_set_lines(src, 0, -1, false, { "# Pending" })
  close_preview()
  assert_true(open_handles "timer" <= timers, "cancelled timers should be closed")
  assert_true(open_handles "fs_event" == watches, "the file watch should be closed")
  vim.api.nvim_buf_delete(src, { force = true })
end)

test("source wipe releases the watch even when nested autocmds are suppressed", function()
  local src = open_md_file("wipe", { "# Before" })
  local watches = open_handles "fs_event"
  preview.show_tab()
  assert_true(open_handles "fs_event" > watches, "the open preview should watch its source")
  vim.api.nvim_buf_delete(src, { force = true })
  assert_true(open_handles "fs_event" == watches, "source wipe should close the watch")
end)

test("tab: respects local noautoread", function()
  local src, path = open_md_file("noautoread", { "# Before" })
  vim.bo[src].autoread = false
  preview.show_tab()
  write_outside(path, { "# External" })
  vim.wait(600)
  assert_true(vim.api.nvim_buf_get_lines(src, 0, 1, false)[1] == "# Before", "noautoread should keep the source")
  close_preview()
  vim.api.nvim_buf_delete(src, { force = true })
end)

test("float: leaves a source with unsaved changes alone", function()
  local src, path = open_md_file("float-modified", { "# Before" })
  vim.api.nvim_buf_set_lines(src, 0, -1, false, { "# Unsaved" })
  preview.show()

  write_outside(path, { "# Rewritten" })
  vim.wait(600)
  assert_true(
    vim.api.nvim_buf_get_lines(src, 0, 1, false)[1] == "# Unsaved",
    "unsaved changes in the source should not be replaced"
  )

  close_preview()
  pcall(vim.api.nvim_buf_delete, src, { force = true })
end)

test("closed preview no longer reacts to its source", function()
  local src = open_md_file("closed", { "# Before" })
  preview.show_tab()
  local render_buf = vim.api.nvim_get_current_buf()
  close_preview()
  assert_true(not vim.api.nvim_buf_is_valid(render_buf), "render buffer should be wiped with the tab")

  local ok, err = pcall(vim.api.nvim_buf_set_lines, src, 0, -1, false, { "# After close" })
  vim.wait(400)
  assert_true(ok, "editing the source after closing should not error: " .. tostring(err))
  assert_true(vim.v.errmsg == "", "no error message after closing: " .. vim.v.errmsg)

  pcall(vim.api.nvim_buf_delete, src, { force = true })
end)

vim.fn.delete(tmpdir, "rf")

print(string.format("\n%d passed, %d failed", pass_count, fail_count))
if fail_count > 0 then
  vim.cmd "cq"
else
  vim.cmd "qa!"
end
