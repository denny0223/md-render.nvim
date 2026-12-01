-- Invoked by download_integration_test.py for Kitty and Snacks with a fresh Neovim and shared disk cache.
local phase, url, backend = arg[1], arg[2], arg[3] or "snacks"
local function wait_for(test, message)
  assert(vim.wait(10000, test, 10), message)
end

vim.opt.rtp:prepend(vim.fn.getcwd())
local image = require "md-render.image"
if phase == "seed" then
  -- Older previews used the ordinary downloader, which corrects extensionless MP4s to .mp4.
  local saved
  image.download_async(url, function(path)
    saved = path
  end)
  wait_for(function()
    return saved ~= nil
  end, "ordinary download failed")
  assert(saved:match "%.mp4$" and image.is_video_content(saved), "fixture did not reproduce the old cache filename")
  return
end
if phase == "native" then
  local saved = assert(image.get_video_cached(url), "cold native video lookup missed the corrected cache filename")
  assert(saved:match "%.mp4$" and image.is_video_content(saved), "native video lookup did not reuse the MP4")
  return
end

image.setup { backend = backend, autoplay = false }
if backend == "snacks" then
  vim.opt.rtp:prepend(vim.env.MD_RENDER_SNACKS_PATH)
  require("snacks").setup { image = { enabled = true, doc = { enabled = false }, math = { enabled = false } } }
  local terminal = Snacks.image.terminal
  terminal._terminal, terminal._env = { terminal = "kitty" }, { supported = true, placeholders = true }
  terminal.write = function() end
  terminal.size = function()
    return { width = 80, height = 24, columns = 80, rows = 24, cell_width = 1, cell_height = 1, scale = 1 }
  end
else
  image._set_kitty_supported(true)
  vim.api.nvim_ui_send = function() end
end
require("md-render.text_size").setup { enabled = false }
vim.cmd "runtime plugin/md-render.lua"
local source = vim.api.nvim_get_current_buf()
vim.bo[source].filetype = "markdown"
local video = '<video src="' .. url .. '"></video>'
local lines = { video }
if phase == "switch" then
  lines = { "![Poster](" .. url .. ")", "", "<details>", "<summary>Video</summary>", "", video, "", "</details>" }
elseif phase == "siblings" then
  lines = { video, "", "| Clip |", "| --- |", "| " .. video .. " |" }
end
vim.api.nvim_buf_set_lines(source, 0, -1, false, lines)
vim.cmd "MdRender split width=65"
local session = assert(require("md-render.preview")._toggle_sessions[source])

if phase == "rejected" or phase == "switch" then
  local reason = phase == "switch" and "HTTP 503" or "unsupported media"
  wait_for(function()
    for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(session.buf, session.ns, 0, -1, { details = true })) do
      local text = mark[4].virt_text
      if text and text[1][2] == "ErrorMsg" and text[1][1]:find(reason, 1, true) then return true end
    end
  end, "preview did not show the download failure")
  if phase == "rejected" then return end
  vim.api.nvim_set_current_win(session.win)
  vim.api.nvim_win_set_cursor(session.win, { session.content.callout_folds[1].header_line + 1, 0 })
  vim.cmd "normal za" -- Reveal the explicit video without resetting the image's remembered failure.
end
if phase == "siblings" then
  local placements = session.content.image_placements
  assert(#placements == 2 and placements[1].path:match "%.mp4$" and placements[2].path == placements[1].path)
end
local function ready(index)
  local state = session.image_state
  if not state then return false end
  if backend == "kitty" then
    local path = session.content.image_placements[index].path
    local anim = path and state.anims[path]
    return anim and anim.frame_ids[1]
  end
  local object = state.objects[index]
  return object and object:ready() and not object.img:failed() and object.eids[1]
end
wait_for(function()
  return ready(phase == "switch" and 2 or 1) and (phase ~= "siblings" or ready(2))
end, backend .. " never displayed the video")
