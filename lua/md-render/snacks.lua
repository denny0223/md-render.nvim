local M = {}
local owner_ns = vim.api.nvim_create_namespace ""

--- Build a minimal content object to display a single image/video file.
---@param filepath string
---@param winid integer
---@return MdRender.Content?
local function build_image_content(filepath, winid)
  local image = require "md-render.image"
  if not image.supports_kitty() then return nil end

  local img_w, img_h = image.image_dimensions(filepath)
  local is_video = not img_w and (image.is_video_file(filepath) or image.is_video_content(filepath))

  if (not img_w and not is_video) or not vim.api.nvim_win_is_valid(winid) then return nil end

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
  if not vim.api.nvim_win_is_valid(winid) then return nil end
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

  local function render_key(ctx, path)
    return {
      path = path,
      buf = ctx.buf,
      win = ctx.win,
      tick = vim.api.nvim_buf_get_changedtick(ctx.buf),
      width = require("md-render.display_utils").usable_win_width(ctx.win),
      height = vim.api.nvim_win_get_height(ctx.win),
    }
  end

  local function clear_render(state)
    local render = state.md_render
    if not render then return end
    state.md_render = nil
    if render.images then require("md-render.display_utils").cleanup_images(render.images) end
  end

  -- A reset clears our mark. Custom previews can replace the lines without
  -- resetting first, so also check which item owns the scratch buffer.
  local function start_render(state, ctx, path)
    local buf, preview = ctx.buf, ctx.preview
    local render = {
      key = render_key(ctx, path),
      item = preview.item,
      mark = vim.api.nvim_buf_set_extmark(buf, owner_ns, 0, 0, {}),
    }
    state.md_render = render
    if state.md_render_buf ~= buf then
      state.md_render_buf = buf
      -- A loaded file replaces the scratch buffer instead of resetting it.
      vim.api.nvim_create_autocmd("BufWinLeave", {
        buffer = buf,
        callback = function()
          if state.md_render_buf ~= buf then return true end
          clear_render(state)
        end,
      })
      vim.api.nvim_buf_attach(buf, false, {
        on_lines = function()
          if state.md_render_buf ~= buf then return true end
          local active = state.md_render
          if not active then return end
          if
            preview.item ~= active.item or not vim.api.nvim_buf_get_extmark_by_id(buf, owner_ns, active.mark, {})[1]
          then
            clear_render(state)
          end
        end,
        on_detach = function()
          if state.md_render_buf == buf then
            state.md_render_buf = nil
            clear_render(state)
          end
        end,
      })
    end
    return render
  end

  local function setup_images(state, render, content, build_content)
    local display = require "md-render.display_utils"
    render.images = display.setup_images(render.key.win, content, ns, {
      buf = render.key.buf,
      build_content = build_content,
      on_setup = function(images)
        if state.md_render ~= render then return display.cleanup_images(images) end
        render.images = images
      end,
    })
  end

  ---@param ctx snacks.picker.preview.ctx
  return function(ctx)
    -- A globally configured previewer can serve more than one picker.
    local state = ctx.preview.state or ctx.preview
    local last_render = state.md_render
    local path = Snacks.picker.util.path(ctx.item)
    if not path then
      clear_render(state)
      return require("snacks.picker.preview").file(ctx)
    end

    local is_markdown = path:match "%.md$" or path:match "%.markdown$"
    local display_utils = require "md-render.display_utils"
    local file_changed = not last_render or not vim.deep_equal(last_render.key, render_key(ctx, path))
    -- Another grep hit can reuse the same render and its pending downloads.
    if not file_changed then last_render.item = ctx.preview.item end

    if not is_markdown then
      -- A capability query can process another selection before we reset.
      local selected, win = ctx.preview.item, ctx.win
      local img_content = build_image_content(path, win)
      if ctx.preview.item ~= selected or ctx.win ~= win or not vim.api.nvim_win_is_valid(win) then return end
      if img_content then
        if file_changed then
          clear_render(state)
          ctx.preview:reset()
          ctx.preview:set_title(vim.fn.fnamemodify(path, ":t"))
          ctx.preview:minimal()
          vim.bo[ctx.buf].modifiable = true
          display_utils.apply_content_to_buffer(ctx.buf, ns, img_content)
          vim.bo[ctx.buf].modifiable = false
          local render = start_render(state, ctx, path)
          setup_images(state, render, img_content)
        end
        return
      end

      -- Fall back to snacks' default file previewer
      clear_render(state)
      return require("snacks.picker.preview").file(ctx)
    end

    -- Snacks resets the scratch buffer on layout changes, even for the same file.
    if file_changed then
      clear_render(state)

      local stat = vim.uv.fs_stat(path)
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
      last_render = start_render(state, ctx, path)
      local buf = ctx.buf
      local function build_content()
        return vim.api.nvim_buf_call(buf, function()
          return preview_mod.build_content(lines, build_opts)
        end)
      end
      local content = build_content()
      if state.md_render ~= last_render then return end

      vim.bo[ctx.buf].modifiable = true
      display_utils.apply_content_to_buffer(ctx.buf, ns, content)
      vim.bo[ctx.buf].modifiable = false

      last_render.source_line_map = content.source_line_map
      last_render.preferred_source_rows = content.preferred_source_rows
      last_render.heading_positions = content.heading_positions
      last_render.footnote_rows = content.footnote_rows
      setup_images(state, last_render, content, build_content)
      if state.md_render ~= last_render then return end
      last_render.key = render_key(ctx, path)
    end

    -- Scroll to matched source line (always, even for same file with different position)
    if ctx.item.pos then display_utils.scroll_to_picker_line(ctx.win, ctx.item.pos[1], last_render) end
  end
end

return M
