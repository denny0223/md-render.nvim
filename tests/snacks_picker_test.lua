-- Exercise the real Snacks preview and native image states, including updates
-- that bypass the configured previewer entirely.
local snacks_path = vim.env.MD_RENDER_SNACKS_PATH
if not snacks_path or snacks_path == "" then
  print "SKIP snacks_picker_test: set MD_RENDER_SNACKS_PATH to an installed Snacks checkout"
  return
end
vim.opt.rtp:prepend(snacks_path)
vim.opt.rtp:prepend(vim.fn.getcwd())
vim.env.TMUX, vim.env.TMUX_PANE = nil, nil
vim.env.TERM_PROGRAM, vim.env.GHOSTTY_RESOURCES_DIR, vim.env.WEZTERM_EXECUTABLE = "kitty", nil, nil
require "snacks"
local image = require "md-render.image"
image._set_kitty_supported(true)
image._test_cell_size = { cell_w = 1, cell_h = 1 }
local api, root = vim.api, vim.fn.tempname()
vim.fn.mkdir(root, "p")
assert(vim.uv.fs_copyfile("tests/fixtures/test_4x4.png", root .. "/picture.png"))
vim.fn.writefile({ "Original", "", "![photo](picture.png)" }, root .. "/local.md")
vim.fn.writefile({ "Downloading", "", "![photo](https://example.invalid/picker.png)" }, root .. "/remote.md")

local shown, deleted, pending, revived = {}, {}, nil, nil
api.nvim_ui_send = function(bytes)
  for command in bytes:gmatch "\27_G(.-)\27\\" do
    local id = tonumber(command:match ",i=(%d+)")
    if command:match "^a=p," and not command:find "U=1" then
      if deleted[id] then revived = id end
      shown[id] = true
    end
    if command:match "^a=d,d=[aA]" then shown = {} end
    if command:match "^a=d,d=I," then
      deleted[id], shown[id] = true, nil
    end
  end
end
image.download_async = function(_, callback)
  pending = callback
end

local function wait_for(predicate, message)
  assert(vim.wait(1500, predicate, 5), message)
end
local function wait_for_delete(id, message)
  wait_for(function()
    return deleted[id]
  end, message)
end
local native = require("md-render.snacks").preview()
local function new_picker(col)
  local win = Snacks.win { width = 32, height = 12, col = col, row = 1, enter = false, show = true }
  local selected
  local picker = {
    opts = { previewers = { file = { max_size = 1024 } } },
    layout = { root = win },
    current = function()
      return selected
    end,
    filter = function()
      return {}
    end,
  }
  local preview = setmetatable({
    win = win,
    state = {},
    preview = function(ctx)
      if ctx.item.custom then return ctx.preview:set_lines { ctx.item.custom } end
      if ctx.item.preview then return require("snacks.picker.preview").preview(ctx) end
      return native(ctx)
    end,
  }, { __index = require "snacks.picker.core.preview" })
  return preview, function(item)
    selected = item
    preview:show(picker)
  end
end
local picture, markdown = { cwd = root, file = "picture.png" }, { cwd = root, file = "local.md" }
local remote = { cwd = root, file = "remote.md" }
local text = { preview = { text = "Plain text", loc = false } }
local custom = { custom = "Custom text" }
local sibling, other = new_picker(43)
local preview, select_item = new_picker(1)
other(picture)
wait_for(function()
  return next(shown)
end, "sibling image was not drawn")
local sibling_id = next(shown)

local function show(item)
  if item then select_item(item) end
  local active
  wait_for(function()
    for id in pairs(shown) do
      if id ~= sibling_id then active = id end
    end
    return active
  end, "picker image was not drawn")
  return active
end
local buf = preview.win.buf
local function check_text(expected)
  assert(preview.win.buf == buf, "fixture must reuse the same scratch buffer")
  assert(vim.deep_equal(api.nvim_buf_get_lines(buf, 0, -1, false), { expected }), "stale content replaced " .. expected)
  assert(shown[sibling_id], "another window lost its image")
end

local function start_download()
  pending = nil
  select_item(remote)
  wait_for(function()
    return pending
  end, "download did not start")
  return pending
end

local first = show(markdown)
select_item(nil)
wait_for_delete(first, "clearing the result left the Markdown image visible")
check_text ""
local second = show(markdown)
select_item(text)
wait_for_delete(second, "builtin text preview kept a Markdown image")
check_text "Plain text"
local previous = show(picture)
select_item(custom)
wait_for_delete(previous, "a custom preview kept the image after replacing the lines")
check_text(custom.custom)
local third = show(picture)
local loaded = api.nvim_create_buf(false, true)
api.nvim_buf_set_lines(loaded, 0, -1, false, { "Loaded" })
select_item { preview = "file", buf = loaded }
assert(preview.win.buf == loaded, "the built-in file preview did not switch buffers")
wait_for_delete(third, "switching buffers left the standalone image visible")

-- A late download must not reclaim a cleared scratch buffer.
local function finish_after_switch(item, expected)
  local late = start_download()
  select_item(item)
  late(root .. "/picture.png")
  vim.wait(250)
  check_text(expected)
end
finish_after_switch(nil, "")
finish_after_switch(custom, custom.custom)

-- A capability query while rebuilding can process another picker selection.
Snacks.image.terminal.detect = function(callback)
  callback()
end
Snacks.image.terminal.env = function()
  return { placeholders = true }
end
for _, backend in ipairs { "snacks", "kitty" } do
  image.setup { backend = backend }
  image._set_kitty_supported(true)
  local interrupted = start_download()
  local renderer = require "md-render.preview"
  local build, switched = renderer.build_content, false
  renderer.build_content = function(...)
    renderer.build_content = build
    local content = build(...)
    select_item(text)
    switched = true
    return content
  end
  interrupted(root .. "/picture.png")
  wait_for(function()
    return switched
  end, "download did not trigger a rebuild")
  check_text "Plain text"
end

-- Standalone images probe terminal support before they reset the scratch.
local supports = image.supports_kitty
image.supports_kitty = function()
  image.supports_kitty = supports
  select_item(text)
  return true
end
select_item(picture)
check_text "Plain text"

-- The first upload can itself process a selection, before setup returns.
local transmit, stale = image.transmit_image_async, nil
image.transmit_image_async = function(path, callback)
  image.transmit_image_async = transmit
  select_item(text)
  transmit(path, function(id, ...)
    stale = id
    callback(id, ...)
  end)
end
select_item(picture)
wait_for(function()
  return stale and deleted[stale]
end, "a reset during first upload leaked an image ID")
check_text "Plain text"

-- Our own redraw clears renderer extmarks but must keep the active preview.
local complete = start_download()
select_item { cwd = root, file = remote.file, pos = { 1, 0 } }
assert(complete == pending, "a grep hit in the same file restarted the download")
image.get_cached = function()
  return root .. "/picture.png"
end
complete(root .. "/picture.png")
local restored = show()
preview:close()
wait_for_delete(restored, "closing the picker retained its image")
assert(shown[sibling_id], "closing the picker deleted another window's image")
assert(not revived, "a retired picker image was placed again")
sibling:close()

-- A probe can outlive the preview window or the picker itself.
for _, direct in ipairs { true, false } do
  local closing, choose = new_picker(1)
  closing.notify = function(_, message)
    error(message)
  end
  image.supports_kitty = function()
    image.supports_kitty = supports
    if direct then
      api.nvim_win_close(closing.win.win, true)
    else
      closing:close()
    end
    return true
  end
  choose(picture)
  assert(image.supports_kitty == supports, "standalone image did not probe the terminal")
  if direct then closing:close() end
end
vim.fn.delete(root, "rf")
print "Snacks picker releases image overlays and pending rebuilds when previews change"
