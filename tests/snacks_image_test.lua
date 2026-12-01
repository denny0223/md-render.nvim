-- Real Snacks integration; point MD_RENDER_SNACKS_PATH at an installed checkout.
local snacks_path = vim.env.MD_RENDER_SNACKS_PATH
if not snacks_path or snacks_path == "" then
  print "SKIP snacks_image_test: set MD_RENDER_SNACKS_PATH to an installed Snacks checkout"
  return
end
assert(vim.fn.filereadable(snacks_path .. "/lua/snacks/init.lua") == 1, "invalid MD_RENDER_SNACKS_PATH")
if vim.fn.executable "magick" ~= 1 and vim.fn.executable "identify" ~= 1 then
  print "SKIP snacks_image_test: ImageMagick identify is unavailable"
  return
end

local root, cache = vim.fn.getcwd(), vim.fn.tempname()
vim.opt.rtp:prepend(root)
vim.opt.rtp:prepend(snacks_path)
vim.o.showtabline = 0
require("snacks").setup {
  image = { enabled = true, cache = cache, doc = { enabled = false }, math = { enabled = false } },
}
local terminal = Snacks.image.terminal
terminal._terminal, terminal._env = { terminal = "kitty" }, { supported = true, placeholders = true }
terminal.write = function() end -- Headless test: keep real placements, intercept terminal bytes.
terminal.size = function()
  return { width = 80, height = 24, columns = 80, rows = 24, cell_width = 1, cell_height = 1, scale = 1 }
end
local image = require "md-render.image"
image._set_kitty_supported(false)
image.setup { backend = "snacks" }
assert(image.supports_kitty(), "switching backends must discard native detection results")
assert(image.config().backend == "snacks", "select the optional backend")
local function wait_for(fn, message)
  assert(vim.wait(3000, fn, 5), message)
end
local buf, win, tab = vim.api.nvim_get_current_buf(), vim.api.nvim_get_current_win(), vim.api.nvim_get_current_tabpage()
local lines = { "        ", "        ", "        " }
vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
local function drawn_rows()
  local rows = {}
  for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(buf, Snacks.image.placement.ns, 0, -1, { details = true })) do
    if mark[4].virt_text then rows[#rows + 1] = mark[2] end
  end
  table.sort(rows)
  return rows
end
local content = {
  image_placements = { { path = root .. "/tests/fixtures/test_4x4.png", line = 0, col = 0, cols = 4, rows = 3 } },
}
local backend = require "md-render.snacks_image"
local state = backend.setup(win, content)
wait_for(function()
  return vim.deep_equal(drawn_rows(), { 0, 1, 2 })
end, "initial image must occupy the three reserved rows")

-- Session rebuilds replace all rows even when an image's layout stays equal.
vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
backend.update(state, content)
wait_for(function()
  return vim.deep_equal(drawn_rows(), { 0, 1, 2 })
end, "same-layout rebuild left image extmarks at EOF")

-- A distinct path forces asynchronous identification while its tab is inactive.
local uncached = cache .. "/off-tab.png"
assert(vim.uv.fs_copyfile(content.image_placements[1].path, uncached))
content.image_placements[1].path = uncached
vim.cmd "tabnew"
local other_win = vim.api.nvim_get_current_win()
backend.update(state, content)
wait_for(function()
  return state.objects[1].hidden == true
end, "off-tab completion must exercise Snacks' hidden placement state")
vim.api.nvim_set_current_tabpage(tab)
wait_for(function()
  return not state.objects[1].hidden and vim.deep_equal(drawn_rows(), { 0, 1, 2 })
end, "returning to the tab must restore the completed image")

local placement = state.objects[1]
backend.cleanup(state)
assert(state.closed and placement.closed, "cleanup must retire the placement")
assert(#drawn_rows() == 0, "cleanup must remove image extmarks")
vim.api.nvim_win_close(other_win, true)

-- A different picker source can reuse the scratch before Snacks paints a ready image.
do
  local tick = vim.api.nvim_buf_get_changedtick(buf)
  local owned = backend.setup(win, content, nil, {
    is_current = function()
      return vim.api.nvim_buf_get_changedtick(buf) == tick
    end,
  })
  local queued = assert(owned.objects[1])
  wait_for(function()
    return #drawn_rows() > 0
  end, "first picker image did not paint")
  local mark = assert(queued.eids[1])
  queued:update()
  vim.api.nvim_buf_clear_namespace(buf, Snacks.image.placement.ns, 0, -1)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "First result", "Second result", "Third result" })
  local ns = Snacks.image.placement.ns
  vim.api.nvim_buf_set_extmark(buf, ns, 0, 0, { id = mark, virt_text = { { "New image" } } })
  wait_for(function()
    return queued.closed
  end, "queued placement update did not finish")
  local replacement = vim.api.nvim_buf_get_extmark_by_id(buf, ns, mark, { details = true })
  assert(replacement[3] and replacement[3].virt_text[1][1] == "New image", "stale placement removed the next image")
  assert(#drawn_rows() == 1, "stale placement painted over the next picker's text")
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  backend.cleanup(owned)
end

-- Telescope keeps retired preview buffers loaded while the picker is open.
do
  local scratch = vim.api.nvim_create_buf(false, true)
  local ns = vim.api.nvim_create_namespace "snacks_retired_picker"
  local url = "https://example.invalid/picker-thumbnail.png"
  local function open(target)
    vim.api.nvim_win_set_buf(win, target)
    local media = { image_placements = { { src_url = url, line = 0, col = 0, rows = 1, cols = 24 } } }
    local owned = backend.setup(win, media, ns, {
      failed_downloads = { [url] = "HTTP 404" },
      is_current = function()
        return vim.api.nvim_win_get_buf(win) == target
      end,
    })
    wait_for(function()
      return #vim.api.nvim_buf_get_extmarks(target, ns, 0, -1, {}) > 0
    end, "failed picker thumbnail did not render")
    return owned
  end
  local owned = open(scratch)
  local retired = setmetatable({ owned, owned.content }, { __mode = "v" })
  backend.cleanup(owned)
  owned = open(buf)
  assert(vim.api.nvim_buf_is_loaded(scratch), "picker discarded its old scratch")
  -- Exclude LuaJIT trace references when checking what the loaded scratch buffer retains.
  if jit then jit.flush() end
  collectgarbage "collect"
  assert(not retired[1] and not retired[2], "loaded scratch retained the retired preview or its content")
  vim.api.nvim_buf_set_lines(scratch, 0, -1, false, { "Late edit" })
  assert(not owned.closed, "editing the old scratch retired the current preview")
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  assert(owned.closed, "overwriting the current scratch left its preview active")
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  vim.api.nvim_buf_delete(scratch, { force = true })
end

-- An explicit video gets its own transfer after an image at the same URL fails.
do
  local display = require "md-render.display_utils"
  local ns = vim.api.nvim_create_namespace "snacks_remote_video_test"
  local url = "https://example.invalid/remote-video-" .. vim.uv.hrtime()
  local transfers, system = {}, vim.system
  vim.system = function(cmd, opts, callback)
    if cmd[1] ~= "curl" then return system(cmd, opts, callback) end
    local limits = {}
    for i, arg in ipairs(cmd) do
      if arg == "--max-time" or arg == "--max-filesize" then limits[arg] = tonumber(cmd[i + 1]) end
    end
    transfers[#transfers + 1] = limits
    callback { code = 22, stdout = #transfers == 1 and "503" or "410" }
    return { pid = 0 }
  end
  local function render(line)
    local media = require("md-render.preview").build_content({ line }, { max_width = 72, text_scale = false })
    vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
    display.apply_content_to_buffer(buf, ns, media)
    return media
  end
  local function error_shown(status)
    for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })) do
      local text = mark[4].virt_text
      if text and text[1][2] == "ErrorMsg" and text[1][1]:find(status, 1, true) then return true end
    end
  end
  local owned = backend.setup(win, render("![poster](" .. url .. ")"), ns)
  wait_for(function()
    return error_shown "HTTP 503"
  end, "image did not report its own HTTP failure")
  backend.update(owned, render('<video src="' .. url .. '"></video>'))
  wait_for(function()
    return error_shown "HTTP 410"
  end, "the video inherited the image's HTTP failure")
  assert(#transfers == 2)
  assert(transfers[1]["--max-time"] == 10 and transfers[1]["--max-filesize"] == 20000000)
  assert(transfers[2]["--max-time"] == 30 and transfers[2]["--max-filesize"] == 104857600)
  backend.cleanup(owned)
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.system = system
end

-- Animated sources must bypass Snacks' first-page conversion. Exercise the
-- real decoder and placements, recording only the requests sent to Kitty.
if vim.fn.executable "ffmpeg" == 1 then
  local requests, request = {}, terminal.request
  terminal.request = function(opts)
    requests[#requests + 1] = vim.deepcopy(opts)
    request(opts)
  end
  local media = { image_placements = {} }
  for idx, name in ipairs { "test_animated.gif", "test.mp4", "test_animated.gif" } do
    media.image_placements[idx] = { path = root .. "/assets/demo/" .. name, line = 0, col = 0, cols = 4, rows = 3 }
  end
  local animated = backend.setup(win, media)
  local function loaded()
    if animated._rebuild_timer then return false end -- Dimension discovery can still replace placements.
    for idx = 1, 3 do
      local object = animated.objects[idx]
      local task = object and object.img._md_render_upload
      if
        not object
        or not object:ready()
        or not task
        or not task:completed()
        or not object.img._md_render_frames_ready
      then
        return false
      end
    end
    return true
  end
  assert(vim.wait(15000, loaded, 10), "GIF and MP4 must upload animation frames")
  assert(animated.objects[1].img == animated.objects[3].img, "repeated GIFs must share the uploaded animation")
  local function count(action, id)
    local total = 0
    for _, req in ipairs(requests) do
      if req.a == action and req.i == id then total = total + 1 end
    end
    return total
  end
  for idx = 1, 2 do
    local img = animated.objects[idx].img
    assert(img.info.dpi.width == img.info.dpi.height, "decoded frames must not distort Snacks' placement size")
    assert(count("f", img.id) > 0, "animated media was reduced to a still image")
    local uploads, last_control = 0, nil
    for _, req in ipairs(requests) do
      if req.a == "a" and req.i == img.id then
        if req.r == 1 then uploads = uploads + 1 end
        last_control = req.s
      end
    end
    assert(uploads == 1 and last_control == 3, "animation must load once and resume after dimension discovery")
    local frames = count("f", img.id)
    local old_task = img._md_render_upload
    img.sent = false -- Snacks can resend an image after evicting it from its cache.
    img:send()
    assert(
      vim.wait(3000, function()
        return img._md_render_upload ~= old_task and img._md_render_upload:completed() and img._md_render_frames_ready
      end, 10),
      "retransmitted images must restore their frames"
    )
    assert(count("f", img.id) == frames * 2, "resend lost animation frames")
  end
  -- SSH must send PNG bytes, not paths on the remote host. Reassemble chunks
  -- and compare them with the same decoded frames sent by the local transport.
  local video = animated.objects[2].img
  local expected = {}
  for _, req in ipairs(requests) do
    if req.a == "f" and req.i == video.id then expected[#expected + 1] = vim.base64.decode(req.data) end
  end
  local first_remote = #requests + 1
  terminal._env.remote = true
  video.sent = false
  video:send()
  assert(
    vim.wait(3000, function()
      return video._md_render_upload:completed() and video._md_render_frames_ready
    end, 10),
    "remote upload timed out"
  )
  local data, frame, chunked = "", 1, false
  for idx = first_remote, #requests do
    local req = requests[idx]
    if req.a == "f" then
      assert(req.i == video.id and req.t == "d" and #req.data <= 4096, "invalid remote frame chunk")
      data = data .. req.data
      chunked = chunked or req.m == 1
      if req.m == 0 then
        local file = assert(io.open(expected[frame], "rb"))
        assert(vim.base64.decode(data) == file:read "*a", "remote frame bytes were corrupted")
        file:close()
        data, frame = "", frame + 1
      end
    end
  end
  assert(chunked and frame - 1 == #expected / 2, "remote transport must send every frame exactly once")
  terminal._env.remote = nil
  local before = #requests
  backend.update(animated, media)
  assert(vim.wait(3000, loaded, 10), "rebuild must restore animated placements")
  for idx = before + 1, #requests do
    assert(requests[idx].a ~= "f", "rebuild appended duplicate frames to a cached image")
  end
  backend.cleanup(animated)
  assert(#drawn_rows() == 0, "animation cleanup must remove placeholders")
  image.setup { autoplay = false }
  local paused_from = #requests + 1
  local paused = backend.setup(win, media)
  wait_for(function()
    for idx = 1, 3 do
      if not paused.objects[idx] or not paused.objects[idx]:ready() then return false end
    end
    return true
  end, "autoplay=false must retain visible first frames")
  local reset_frames = 0
  for idx = paused_from, #requests do
    local req = requests[idx]
    if req.a == "a" then
      assert(req.s == 1, "autoplay=false resumed a cached animation")
      if req.c == 1 then reset_frames = reset_frames + 1 end
    end
    assert(req.a ~= "f", "autoplay=false uploaded cached animation frames again")
  end
  assert(reset_frames >= 2, "cached animations were not reset to their first frame")
  backend.cleanup(paused)
  image.setup { autoplay = true }
  terminal.request = request
  print "Snacks animation: GIF, MP4, shared frames, retransmit, remote chunks, rebuild, autoplay and cleanup OK"
else
  print "SKIP Snacks animation: ffmpeg unavailable"
end

-- Keep real Snacks images/placements; hold only extraction at known PNG frames
-- so an upload necessarily yields while its owners change.
do
  local extract, request = image.extract_frames_async, terminal.request
  local requests, frame = {}, cache .. "/shared-frames.png"
  assert(vim.uv.fs_copyfile(root .. "/tests/fixtures/test_4x4.png", frame))
  image.extract_frames_async = function(_, callback)
    callback(vim.fn["repeat"]({ frame }, 31))
  end
  terminal.request = function(opts)
    requests[#requests + 1] = vim.deepcopy(opts)
    request(opts)
  end
  local function count(action, img, first)
    local total = 0
    for idx = first or 1, #requests do
      if requests[idx].a == action and requests[idx].i == img.id then total = total + 1 end
    end
    return total
  end
  local function last_control(img)
    for idx = #requests, 1, -1 do
      if requests[idx].a == "a" and requests[idx].i == img.id then return requests[idx] end
    end
  end
  local media = { image_placements = { { path = frame, animated = true, line = 0, col = 0, cols = 4, rows = 3 } } }
  vim.cmd "vsplit"
  local second_win, second_buf = vim.api.nvim_get_current_win(), vim.api.nvim_create_buf(false, true)
  vim.api.nvim_win_set_buf(second_win, second_buf)
  vim.api.nvim_buf_set_lines(second_buf, 0, -1, false, lines)
  vim.api.nvim_set_current_win(win)
  local first, second = backend.setup(win, media), backend.setup(second_win, media)
  wait_for(function()
    local object = first.objects[1]
    return object
      and second.objects[1]
      and object.img._md_render_upload
      and not object.img._md_render_upload:completed()
  end, "shared upload did not reach a yield")
  local img = first.objects[1].img
  assert(second.objects[1].img == img, "windows did not share the same Snacks image")
  backend.cleanup(first)
  local retired = #requests + 1
  wait_for(function()
    return img._md_render_upload:completed()
  end, "retiring one owner cancelled the survivor's upload")
  assert(count("f", img) == 30 and last_control(img).s == 3, "surviving owner lost its complete animation")
  for idx = retired, #requests do
    local req = requests[idx]
    assert(not (req.i == img.id and (req.s == 1 or req.d == "I")), "retiring one owner stopped the shared image")
  end
  backend.cleanup(second)
  assert(last_control(img).s == 1, "last owner did not stop playback")
  local cached = backend.setup(win, media)
  wait_for(function()
    return cached.objects[1] and cached.objects[1]:ready()
  end, "complete cached animation did not reopen")
  assert(cached.objects[1].img == img and count("f", img) == 30, "reopening appended duplicate cached frames")
  assert(last_control(img).s == 3, "complete cached animation did not resume")
  backend.cleanup(cached)
  vim.api.nvim_win_close(second_win, true)
  vim.api.nvim_buf_delete(second_buf, { force = true })

  frame = cache .. "/partial-frames.png"
  assert(vim.uv.fs_copyfile(root .. "/tests/fixtures/test_4x4.png", frame))
  media.image_placements[1].path = frame
  local partial = backend.setup(win, media)
  wait_for(function()
    local object = partial.objects[1]
    return object and object.img._md_render_upload and not object.img._md_render_upload:completed()
  end, "partial upload did not reach a yield")
  img = partial.objects[1].img
  backend.cleanup(partial)
  retired = #requests + 1
  vim.wait(100)
  assert(count("f", img, retired) == 0 and count("a", img, retired) == 0, "retired upload sent late frames or playback")
  assert(not img.sent, "partial terminal image was retained as a complete cache")
  local restarted = backend.setup(win, media)
  wait_for(function()
    local object = restarted.objects[1]
    return object and object.img._md_render_upload and object.img._md_render_upload:completed()
  end, "cancelled cached image did not restart")
  assert(
    restarted.objects[1].img == img and count("f", img, retired) == 30,
    "restart did not send every frame exactly once"
  )
  local bases = 0
  for idx = retired, #requests do
    local req = requests[idx]
    if req.i == img.id and not req.a and req.f == 100 then bases = bases + 1 end
  end
  assert(bases == 1 and last_control(img).s == 3, "restart did not replace the partial base and resume")

  local frames_before_toggle = count("f", img)
  image.setup { autoplay = false }
  backend.update(restarted, media)
  wait_for(function()
    return restarted.objects[1] ~= nil
  end, "autoplay=false did not restore the first frame")
  assert(last_control(img).s == 1 and last_control(img).c == 1, "autoplay=false did not stop at the first frame")
  image.setup { autoplay = true }
  backend.update(restarted, media)
  wait_for(function()
    return restarted.objects[1] ~= nil
  end, "autoplay=true did not restore the placement")
  assert(
    last_control(img).s == 3 and count("f", img) == frames_before_toggle,
    "autoplay toggle lost or duplicated cached frames"
  )
  backend.cleanup(restarted)
  image.extract_frames_async, terminal.request = extract, request
  print "Snacks ownership: shared survivor, last-owner stop, partial restart and cached autoplay toggle OK"
end

-- Core resolution keeps local filenames literal; the downstream Snacks
-- normalizer must never substitute an environment-named decoy file.
do
  local saved_dir, saved_asset = vim.env.MEDIA_DIR, vim.env.MEDIA_ASSET
  vim.env.MEDIA_DIR, vim.env.MEDIA_ASSET = "expanded", "replacement"
  local literal_dir, decoy_dir = cache .. "/literal-$MEDIA_DIR", cache .. "/literal-expanded"
  vim.fn.mkdir(literal_dir, "p")
  vim.fn.mkdir(decoy_dir, "p")
  local literal, decoy = literal_dir .. "/$MEDIA_ASSET.png", decoy_dir .. "/replacement.png"
  assert(vim.uv.fs_copyfile(root .. "/tests/fixtures/test_4x4.png", literal))
  local transparent =
    vim.base64.decode "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGNgYGBgAAAABQABpfZFQAAAAABJRU5ErkJggg=="
  local file = assert(io.open(decoy, "wb"))
  file:write(transparent)
  file:close()
  local resolved = assert(image.resolve_local("$MEDIA_ASSET.png", literal_dir))
  assert(
    resolved == literal and Snacks.image.convert.norm(resolved) == decoy,
    "fixture must exercise Snacks' downstream expansion"
  )
  local media = { image_placements = { { path = resolved, line = 0, col = 0, cols = 4, rows = 3 } } }
  local owned = backend.setup(win, media)
  wait_for(function()
    return owned.objects[1] and owned.objects[1]:ready()
  end, "literal local filename did not load")
  local original = owned.objects[1].img
  assert(original.info.size.width == 4, "Snacks opened the environment-expanded decoy")
  local original_file, alias_file = assert(io.open(literal, "rb")), assert(io.open(original.file, "rb"))
  assert(original_file:read "*a" == alias_file:read "*a", "literal alias changed source bytes")
  original_file:close()
  alias_file:close()
  assert(media.image_placements[1].path == literal, "alias replaced the navigation path")
  assert(
    not original.src:find("$", 1, true) and Snacks.image.convert.norm(original.src) == original.src,
    "alias parent still expands"
  )
  backend.update(owned, media)
  assert(owned.objects[1].img == original, "unchanged literal source did not reuse its alias")
  assert(vim.uv.fs_copyfile(decoy, literal))
  backend.update(owned, media)
  wait_for(function()
    return owned.objects[1] and owned.objects[1]:ready()
  end, "edited literal file did not load")
  assert(
    owned.objects[1].img ~= original and owned.objects[1].img.info.size.width == 1,
    "alias cache reused stale file contents"
  )
  assert(Snacks.image.convert.norm(resolved) == decoy, "adapter changed Snacks' global normalization")
  backend.cleanup(owned)
  vim.env.MEDIA_DIR, vim.env.MEDIA_ASSET = saved_dir, saved_asset
  print "Snacks literal sources: filename and parent variables, exact bytes, navigation and edited-file cache OK"
end

-- Inline Snacks errors are silent by default. Keep its real converter and
-- placements; isolate missing tools and hold only external process completion.
do
  local display = require "md-render.display_utils"
  local Builder = require("md-render.content_builder").ContentBuilder
  local spawn = require "snacks.util.spawn"
  local saved_path, notify, spawn_new = vim.env.PATH, vim.notify, spawn.new
  local ns = vim.api.nvim_create_namespace "snacks_conversion_failure_test"
  local messages, owners, jobs = {}, {}, {}
  local bin = cache .. "/empty-bin"
  vim.fn.mkdir(bin, "p")
  vim.notify = function(message, level)
    messages[#messages + 1] = { message = message, level = level }
  end
  local function make_content(name)
    local path = cache .. "/" .. name .. ".jpg"
    assert(vim.uv.fs_copyfile(root .. "/assets/demo/test.jpg", path))
    local builder = Builder.new()
    builder:render_document({ "![local](" .. path .. ")" }, { max_width = 72, text_scale = false })
    local media = builder:result()
    assert(#media.image_placements == 1 and media.image_placements[1].path == path, "local image was not reserved")
    return media
  end
  local function apply(media)
    local modified = vim.bo[buf].modified
    vim.bo[buf].modifiable = true
    vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
    display.apply_content_to_buffer(buf, ns, media)
    vim.bo[buf].modifiable = false
    assert(vim.bo[buf].modified == modified, "applying content changed buffer dirtiness")
    return vim.api.nvim_buf_get_changedtick(buf), modified
  end
  local function failure_overlay(media, tick, modified)
    assert(vim.api.nvim_buf_get_changedtick(buf) == tick, "failure invalidated the picker buffer cache")
    assert(vim.deep_equal(vim.api.nvim_buf_get_lines(buf, 0, -1, false), media.lines), "failure changed buffer text")
    assert(vim.bo[buf].modified == modified and not vim.bo[buf].modifiable, "failure changed buffer flags")
    local p = media.image_placements[1]
    local row = p.line + math.floor(p.rows / 2)
    local first, last = media.lines[row + 1]:find("Loading image...", 1, true)
    assert(first, "fixture did not contain a progress message")
    local failures = {}
    for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })) do
      local text = mark[4].virt_text and mark[4].virt_text[1][1]
      if text and text:find("Image failed", 1, true) then
        failures[#failures + 1] = mark[1]
        assert(mark[2] == row and mark[3] <= first - 1 and mark[3] + #text >= last, "failure left progress visible")
      end
    end
    assert(#failures == 1, "failure must have one overlay per placement")
    return failures[1]
  end
  local ok, err = pcall(function()
    local conversions = 0
    local hold_src, finish
    spawn.new = function(opts)
      if vim.list_contains(opts.args, "-write") then
        conversions = conversions + 1
        if hold_src and opts.args[1] == hold_src .. "[0]" then
          local on_exit = opts.on_exit
          opts.on_exit = function(proc, failed)
            assert(failed, "the external converter should have read the broken JPEG")
            finish = function()
              on_exit(proc, failed)
            end
          end
        end
      end
      return spawn_new(opts)
    end
    -- Clear Snacks' executable cache with its real module, then make no
    -- ImageMagick commands discoverable without touching the host installation.
    Snacks.image.convert = dofile(snacks_path .. "/lua/snacks/image/convert.lua")
    vim.env.PATH = bin
    assert(vim.fn.executable "magick" == 0 and vim.fn.executable "identify" == 0)
    local media = make_content "missing-magick"
    vim.bo[buf].modified = true
    local tick, modified = apply(media)
    local missing = backend.setup(win, media, ns)
    owners[#owners + 1] = missing
    wait_for(function()
      return missing.objects[1] and missing.objects[1].img:failed()
    end, "missing ImageMagick did not fail")
    vim.wait(30) -- Drain the converter's scheduled placement error callback.
    local failed_mark = failure_overlay(media, tick, modified)
    assert(#messages == 1 and messages[1].level == vim.log.levels.WARN, "one useful warning must be delivered")
    for _, hint in ipairs { "ImageMagick 7", "Neovim's PATH", ":checkhealth md-render", ":checkhealth snacks" } do
      assert(messages[1].message:find(hint, 1, true), "missing-tool warning lacks " .. hint)
    end
    local failed_image = missing.objects[1].img
    backend.cleanup(missing)
    assert(#vim.api.nvim_buf_get_extmark_by_id(buf, ns, failed_mark, {}) == 0, "cleanup left the conversion error")
    vim.bo[buf].modified = false
    tick, modified = apply(media)
    local cached = backend.setup(win, media, ns)
    owners[#owners + 1] = cached
    wait_for(function()
      return cached.objects[1] ~= nil
    end, "cached failure did not create a placement")
    assert(cached.objects[1].img == failed_image and failed_image:failed(), "fixture did not reuse the failed image")
    local cached_mark = failure_overlay(media, tick, modified) -- The constructor can return an already failed image.
    cached.objects[1]:error()
    failure_overlay(media, tick, modified)
    assert(
      #messages == 1 and conversions == 0,
      "reopening a missing-tool failure spawned work or duplicated its warning"
    )
    backend.cleanup(cached)
    assert(#vim.api.nvim_buf_get_extmark_by_id(buf, ns, cached_mark, {}) == 0, "cleanup left the cached failure")

    vim.env.PATH = saved_path
    Snacks.image.convert = dofile(snacks_path .. "/lua/snacks/image/convert.lua")
    -- Snacks caches failed conversions by filename. A repaired ordinary file needs a fresh image
    -- while an independent placement can still own the old one.
    local poster = make_content "poster"
    local path = poster.image_placements[1].path
    local previous_warnings = #messages
    assert(vim.fn.writefile({ "broken JPEG" }, path) == 0)
    apply(poster)
    local broken = backend.setup(win, poster, ns)
    owners[#owners + 1] = broken
    wait_for(function()
      return broken.objects[1] and broken.objects[1].img:failed() and #messages > previous_warnings
    end, "ordinary JPEG did not fail")
    local original_image = broken.objects[1].img
    local peer = Snacks.image.placement.new(buf, path, { inline = true, pos = { 1, 0 } })
    assert(peer.img == original_image, "the independent placement should share the original failed image")
    backend.cleanup(broken)
    local unchanged = backend.setup(win, poster, ns)
    owners[#owners + 1] = unchanged
    wait_for(function()
      return unchanged.objects[1] and unchanged.objects[1].img:failed()
    end, "unchanged JPEG did not reopen")
    local checked_broken, attempts = unchanged.objects[1].img, conversions
    unchanged.objects[1]:error()
    assert(#messages == previous_warnings + 1, "checking the same broken file duplicated its warning")
    backend.update(unchanged, poster)
    assert(
      unchanged.objects[1].img == checked_broken and conversions == attempts and attempts <= 2,
      "unchanged broken bytes must settle after at most one version check"
    )
    backend.cleanup(unchanged)
    assert(vim.uv.fs_copyfile(root .. "/assets/demo/test.jpg", path))
    local repaired = backend.setup(win, poster, ns)
    owners[#owners + 1] = repaired
    wait_for(function()
      return repaired.objects[1] and repaired.objects[1]:ready()
    end, "reopening a repaired ordinary JPEG reused its cached conversion failure")
    assert(
      not peer.closed and peer.img == original_image and original_image:failed(),
      "repair replaced another caller's image"
    )
    local replacement = repaired.objects[1].img
    backend.update(repaired, poster)
    assert(repaired.objects[1].img == replacement, "refresh converted the repaired file twice")
    peer:close()
    backend.cleanup(repaired)

    local literal = make_content "bad-%1-$literal"
    local literal_path = literal.image_placements[1].path
    assert(vim.fn.writefile({ "broken JPEG" }, literal_path) == 0)
    apply(literal)
    local literal_owner = backend.setup(win, literal, ns)
    owners[#owners + 1] = literal_owner
    wait_for(function()
      return messages[#messages].message:find(literal_path, 1, true)
    end, "conversion diagnostics lost the literal filename")
    backend.cleanup(literal_owner)

    -- An external conversion may still be pending when md-render opens the repaired file.
    for _, case in ipairs { "repaired", "broken", "pending", "retired" } do
      local fixed = case ~= "broken"
      local pending = case == "pending" or case == "retired"
      local external = make_content("external-" .. case)
      local src = external.image_placements[1].path
      assert(vim.fn.writefile({ "broken JPEG" }, src) == 0)
      hold_src, finish = pending and src or nil, nil
      local outside = Snacks.image.placement.new(buf, src, { inline = true, pos = { 1, 0 } })
      wait_for(function()
        return finish or outside.img:failed()
      end, "the external converter did not read the original file")
      if case == "retired" then outside:close() end
      local failed = outside.img
      local before = conversions
      if fixed then assert(vim.uv.fs_copyfile(root .. "/assets/demo/test.jpg", src)) end
      apply(external)
      local owner = backend.setup(win, external, ns)
      owners[#owners + 1] = owner
      if pending then
        wait_for(function()
          return owner.objects[1]
        end, "md-render did not join the external conversion")
        assert(owner.objects[1].img == failed and not failed:failed(), "joining in-flight work spawned another image")
        finish()
        wait_for(function()
          return failed:failed()
        end, "the external failure did not settle")
        backend.update(owner, external)
      end
      wait_for(function()
        local obj = owner.objects[1]
        return obj and (obj:ready() or obj.img:failed())
      end, "md-render did not check the current file")
      local checked = owner.objects[1].img
      assert(checked ~= failed and checked:ready() == fixed, "md-render adopted an external failure in " .. case)
      for _ = 1, 3 do
        backend.update(owner, external)
        assert(owner.objects[1].img == checked, "refresh lost the result for the current file")
      end
      backend.cleanup(owner)
      owner = backend.setup(win, external, ns)
      owners[#owners + 1] = owner
      wait_for(function()
        return owner.objects[1]
      end, "the externally opened file did not reopen")
      assert(owner.objects[1].img == checked and conversions == before + 1, "reopening retried unchanged bytes")
      assert(
        (not outside.closed) == (case ~= "retired") and outside.img == failed and failed:failed(),
        "md-render reset another caller's image"
      )
      backend.cleanup(owner)
      outside:close()
    end

    spawn.new = function(opts)
      local proc = spawn_new(opts)
      proc.run = function(self)
        jobs[#jobs + 1] = function()
          self.opts.on_exit(self, true)
        end
      end
      proc.out = function()
        return ""
      end
      proc.err = function()
        return "delayed conversion failure"
      end
      return proc
    end
    local before_retiring = #messages
    for _, retire in ipairs { "rebuild", "cleanup" } do
      media = make_content("late-" .. retire)
      apply(media)
      local delayed = backend.setup(win, media, ns)
      owners[#owners + 1] = delayed
      wait_for(function()
        return delayed.objects[1] and #jobs > 0
      end, "conversion did not wait at the process boundary")
      local old = delayed.objects[1]
      assert(not old.img._convert:done(), "conversion completed before its owner retired")
      local fresh = { lines = { "Current content" }, highlights = {}, link_metadata = {}, image_placements = {} }
      tick = apply(fresh)
      if retire == "rebuild" then
        backend.update(delayed, fresh)
      else
        backend.cleanup(delayed)
      end
      assert(old.closed, "old placement was not retired")
      local marks = vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })
      table.remove(jobs, 1)()
      wait_for(function()
        return old.img._convert:done()
      end, "retired conversion did not finish")
      vim.wait(30)
      old:error() -- A placement error callback captured before teardown must also be harmless.
      assert(#messages == before_retiring, "retired conversion emitted a warning")
      assert(vim.api.nvim_buf_get_changedtick(buf) == tick, "retired conversion modified new content")
      assert(vim.deep_equal(vim.api.nvim_buf_get_lines(buf, 0, -1, false), fresh.lines), "old conversion changed text")
      assert(
        vim.deep_equal(vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true }), marks),
        "old error reached new UI"
      )
      backend.cleanup(delayed)
    end
  end)
  vim.env.PATH, vim.notify, spawn.new = saved_path, notify, spawn_new
  Snacks.image.convert = dofile(snacks_path .. "/lua/snacks/image/convert.lua")
  for _, owned in ipairs(owners) do
    backend.cleanup(owned)
  end
  assert(ok, err)
  print "Snacks failure diagnostics: missing tools, cached failures, immutable buffers and retired callbacks OK"
end
vim.fn.delete(cache, "rf")
print "Snacks image lifecycle: same-layout rebuild, off-tab completion and cleanup OK"
