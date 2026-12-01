local M = {}

local function update_source_positions(render, content)
  render.source_line_map = content.source_line_map
  render.preferred_source_rows = content.preferred_source_rows
  render.heading_positions = content.heading_positions
  render.footnote_rows = content.footnote_rows
end

--- Build a minimal content object to display a single image/video file.
---@param filepath string
---@param winid integer
---@return MdRender.Content?
local function build_image_content(filepath, winid)
  local image = require "md-render.image"
  if not image.supports_kitty() then return nil end

  local img_w, img_h = image.image_dimensions(filepath)
  local is_video = not img_w and (image.is_video_file(filepath) or image.is_video_content(filepath))

  if not img_w and not is_video then return nil end

  local win_width = require("md-render.display_utils").usable_win_width(winid)
  local win_height = vim.api.nvim_win_get_height(winid)
  local max_cols = math.max(1, win_width - 2)
  local max_rows = math.max(5, win_height - 2)
  local cols, rows
  if img_w and img_h then
    cols, rows = image.calc_display_size(img_w, img_h, max_cols, max_rows)
  else
    cols = math.max(1, math.floor(max_cols * 0.8))
    rows = math.min(15, max_rows)
  end

  local filename = filepath:match "([^/]+)$" or filepath
  local header = "  " .. filename
  if img_w and img_h then header = header .. "  (" .. img_w .. "×" .. img_h .. ")" end
  header = vim.api.nvim_buf_call(vim.api.nvim_win_get_buf(winid), function()
    return require("md-render.wrap").truncate(header, win_width)
  end)

  local lines = { header }
  for _ = 1, rows do
    table.insert(lines, "")
  end

  return {
    lines = lines,
    highlights = { { line = 0, groups = { { col = 0, end_col = #header, hl = "Comment" } } } },
    link_metadata = {},
    image_placements = {
      {
        path = filepath,
        line = 1,
        col = math.max(0, math.floor((win_width - cols) / 2)),
        rows = rows,
        cols = cols,
        img_w = img_w,
        img_h = img_h,
        video = is_video,
      },
    },
  }
end

local function render_key(ctx, path, stat)
  return {
    target = {
      buf = ctx.buf,
      win = ctx.win,
      path = path,
      stat = stat and { stat.dev, stat.ino, stat.size, stat.mtime, stat.ctime },
    },
    tick = vim.api.nvim_buf_get_changedtick(ctx.buf),
    width = require("md-render.display_utils").usable_win_width(ctx.win),
    height = vim.api.nvim_win_get_height(ctx.win),
  }
end

local function clear_render(state)
  local render = state.md_render
  if not render then return end
  state.md_render = nil
  if render.watch then render.watch.picker = nil end
  if render.images then require("md-render.display_utils").cleanup_images(render.images) end
  pcall(vim.api.nvim_del_autocmd, render.cleanup)
end

local function keep_hidden_source(ctx, render, layout)
  local picker, state = ctx.picker, ctx.preview.state
  -- A responsive preset replaces the layout. Toggling the pane by hand keeps the same layout.
  if
    not render.watch
    or not layout
    or picker.closed
    or picker.layout == layout
    or picker.layout:is_enabled "preview"
  then
    return
  end
  local target = render.key.target
  if
    not vim.api.nvim_win_is_valid(target.win)
    or vim.api.nvim_win_get_buf(target.win) ~= target.buf
    or render.watch.tick ~= vim.api.nvim_buf_get_changedtick(target.buf)
  then
    return
  end
  local item = picker:current { resolve = false }
  if not item or Snacks.picker.util.path(item) ~= target.path then return end
  local source = { path = target.path, stat = target.stat, failures = render.failed_downloads }
  state.md_render_hidden = source

  -- Snacks reports selections here even when there is no preview window.
  local on_change = picker.opts.on_change
  local function observe(p, selected)
    if state.md_render_hidden == source and (not selected or Snacks.picker.util.path(selected) ~= source.path) then
      state.md_render_hidden = nil
    end
    if (state.md_render_hidden ~= source or p.preview.win:valid()) and p.opts.on_change == observe then
      p.opts.on_change = on_change
    end
    if on_change then return on_change(p, selected) end
  end
  picker.opts.on_change = observe
end

local function start_render(ctx, path, stat)
  local state, buf, layout = ctx.preview.state, ctx.buf, ctx.picker.layout
  local render = { key = render_key(ctx, path, stat) }
  state.md_render = render
  render.is_current = function()
    return state.md_render == render
      and vim.api.nvim_buf_is_valid(buf)
      and render.key.tick == vim.api.nvim_buf_get_changedtick(buf)
  end
  render.cleanup = vim.api.nvim_create_autocmd("WinClosed", {
    pattern = tostring(ctx.win),
    callback = function()
      keep_hidden_source(ctx, render, layout)
      clear_render(state)
    end,
  })
  return render
end

local function empty_scratch(buf)
  return vim.api.nvim_buf_line_count(buf) == 1 and vim.api.nvim_buf_get_lines(buf, 0, 1, true)[1] == ""
end

-- A layout refresh clears preview.item before resetting the scratch, while the list still selects the file.
local function watch_layout_resets(ctx, path, tick)
  local watch = { picker = ctx.picker, tick = tick }
  vim.api.nvim_buf_attach(ctx.buf, false, {
    on_lines = function(_, buf, changedtick)
      local picker = watch.picker
      if not picker then return true end
      if not watch.tick then return end
      watch.tick = nil
      if picker.preview.item or not empty_scratch(buf) then return end
      local item = picker:current { resolve = false }
      if item and Snacks.picker.util.path(item) == path then watch.tick = changedtick end
    end,
  })
  return watch
end

--- Create a snacks.nvim picker preview function that renders Markdown via md-render.nvim.
--- For image/video files, displays them via Kitty graphics protocol.
--- For other non-Markdown files, falls back to snacks' default file previewer.
---
--- Usage:
---   Snacks.picker.files({ preview = require("md-render.snacks").preview() })
---
--- Or configure globally:
---   require("snacks").setup({
---     picker = { preview = require("md-render.snacks").preview() },
---   })
---
---@param opts? { namespace?: string }
---@return snacks.picker.preview
function M.preview(opts)
  opts = opts or {}
  local ns = vim.api.nvim_create_namespace(opts.namespace or "md_render_snacks")

  ---@param ctx snacks.picker.preview.ctx
  return function(ctx)
    local state = ctx.preview.state
    local hidden = state.md_render_hidden
    state.md_render_hidden = nil
    local path = Snacks.picker.util.path(ctx.item)
    if not path then
      clear_render(state)
      return require("snacks.picker.preview").file(ctx)
    end

    local is_markdown = path:match "%.md$" or path:match "%.markdown$"
    local display_utils = require "md-render.display_utils"
    local stat = is_markdown and vim.uv.fs_stat(path)
    local key, last_render = render_key(ctx, path, stat), state.md_render
    local needs_render = not last_render or not vim.deep_equal(last_render.key, key)

    if not is_markdown then
      -- Try to display as image/video
      local img_content = build_image_content(path, ctx.win)
      if img_content then
        if needs_render then
          clear_render(state)
          ctx.preview:reset()
          ctx.preview:set_title(vim.fn.fnamemodify(path, ":t"))
          ctx.preview:minimal()
          vim.bo[ctx.buf].modifiable = true
          display_utils.apply_content_to_buffer(ctx.buf, ns, img_content)
          vim.bo[ctx.buf].modifiable = false
          local render = start_render(ctx, path)
          render.images = display_utils.setup_images(ctx.win, img_content, ns, {
            buf = ctx.buf,
            is_current = render.is_current,
          })
        end
        return
      end

      -- Fall back to snacks' default file previewer
      clear_render(state)
      return require("snacks.picker.preview").file(ctx)
    end

    -- Snacks resets the scratch buffer on layout changes, even for the same file.
    if needs_render then
      local failures = last_render
        and last_render.watch
        and last_render.watch.tick == key.tick
        and vim.deep_equal(last_render.key.target, key.target)
        and last_render.failed_downloads
      if
        hidden
        and hidden.path == path
        and vim.deep_equal(hidden.stat, key.target.stat)
        and ctx.buf == ctx.preview.win.scratch_buf
        and empty_scratch(ctx.buf)
      then
        failures = hidden.failures
      end
      clear_render(state)

      local max_size = ctx.picker.opts.previewers.file.max_size or (1024 * 1024)
      if not stat or stat.type ~= "file" or stat.size == 0 or stat.size > max_size then
        ctx.prev = nil
        return require("snacks.picker.preview").file(ctx)
      end

      local ok, lines = pcall(vim.fn.readfile, path)
      if not ok then
        ctx.prev = nil
        return require("snacks.picker.preview").file(ctx)
      end
      for _, line in ipairs(lines) do
        -- Keep Snacks' binary handling; readfile() represents NUL as an embedded LF.
        if line:find "[%z\1-\8\10-\12\14-\31]" then
          ctx.prev = nil
          return require("snacks.picker.preview").file(ctx)
        end
      end

      ctx.preview:reset()
      ctx.preview:set_title(vim.fn.fnamemodify(path, ":t"))
      ctx.preview:minimal()

      require("md-render").setup_highlights()
      local preview_mod = require "md-render.preview"
      local max_width = math.max(1, display_utils.usable_win_width(ctx.win) - 4)
      -- text_scale = false: nothing here paints OSC 66 runs, and a scaled
      -- heading reserves a rendered row whether or not it is ever painted.
      local build_opts = { max_width = max_width, buf_dir = vim.fn.fnamemodify(path, ":p:h"), text_scale = false }
      local content = vim.api.nvim_buf_call(ctx.buf, function()
        return preview_mod.build_content(lines, build_opts)
      end)

      vim.bo[ctx.buf].modifiable = true
      display_utils.apply_content_to_buffer(ctx.buf, ns, content)
      vim.bo[ctx.buf].modifiable = false

      local buf, render = ctx.buf, start_render(ctx, path, stat)
      update_source_positions(render, content)
      render.failed_downloads = failures or {}
      render.watch = watch_layout_resets(ctx, path, render.key.tick)
      local function acknowledge_write()
        render.key.tick = vim.api.nvim_buf_get_changedtick(buf)
        render.watch.tick = render.key.tick
      end
      render.images = display_utils.setup_images(ctx.win, content, ns, {
        buf = buf,
        is_current = render.is_current,
        failed_downloads = render.failed_downloads,
        build_content = function()
          return vim.api.nvim_buf_call(buf, function()
            return preview_mod.build_content(lines, build_opts)
          end)
        end,
        on_content_applied = function(fresh)
          acknowledge_write()
          update_source_positions(render, fresh)
        end,
        on_placeholder_cleared = acknowledge_write,
      })
    end

    -- Scroll to matched source line (always, even for same file with different position)
    if ctx.item.pos then display_utils.scroll_to_picker_line(ctx.win, ctx.item.pos[1], state.md_render) end
  end
end

return M
