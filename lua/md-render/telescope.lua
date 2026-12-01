local M = {}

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

--- Create a telescope buffer previewer that renders Markdown via md-render.nvim.
--- For image/video files, displays them via Kitty graphics protocol.
--- For other non-Markdown files, falls back to telescope's default previewer.
---@param opts? { namespace?: string }
---@return table previewer A telescope-compatible buffer previewer
function M.previewer(opts)
  opts = opts or {}
  local previewers = require "telescope.previewers"
  local ns = vim.api.nvim_create_namespace(opts.namespace or "md_render_telescope")

  ---@type MdRender.ImageState?
  local image_state = nil
  local source
  -- Debounce the entire preview render (file read, markdown build, image setup)
  -- so rapid j/k navigation in the picker never blocks on heavy files. Old
  -- images are torn down immediately on selection change; the new content
  -- is rendered only when selection settles for RENDER_DEBOUNCE_MS.
  local RENDER_DEBOUNCE_MS = 80
  local render_timer = nil
  -- Bumped on every selection. Long-running render is split into stages
  -- separated by vim.schedule yields; each stage checks generation and
  -- aborts if a newer selection arrived during the yield.
  local generation = 0

  local function stop_render()
    generation = generation + 1
    if render_timer then
      pcall(render_timer.stop, render_timer)
      pcall(render_timer.close, render_timer)
      render_timer = nil
    end
    if image_state then
      require("md-render.display_utils").cleanup_images(image_state)
      image_state = nil
    end
  end

  local function clear_selection()
    stop_render()
    source = nil
  end

  local previewer = previewers.new_buffer_previewer {
    title = "Markdown Preview",
    define_preview = function(self, entry)
      stop_render()
      local filepath = entry.path or entry.filename
      if not filepath then
        source = nil
        return
      end

      -- Grep hits in one file share download failures, even when Telescope creates a new preview buffer.
      if not source or source.path ~= filepath then source = { path = filepath } end

      local display_utils = require "md-render.display_utils"
      local bufnr = self.state.bufnr
      local winid = self.state.winid
      local my_gen = generation

      local function still_current()
        return my_gen == generation
          and vim.api.nvim_win_is_valid(winid)
          and vim.api.nvim_buf_is_valid(bufnr)
          and vim.api.nvim_win_get_buf(winid) == bufnr
      end

      -- Defer all heavy work so the picker stays responsive during rapid
      -- navigation. The render is split into multiple stages separated by
      -- vim.schedule yields so the event loop can process queued keypresses
      -- between each stage; if a newer selection arrives, the in-flight
      -- render aborts at the next stage boundary.
      render_timer = vim.defer_fn(function()
        render_timer = nil
        if not still_current() then return end

        local function preview_file()
          require("telescope.config").values.buffer_previewer_maker(filepath, bufnr, {
            bufname = self.state.bufname,
            winid = winid,
            callback = function(buf)
              if entry.lnum and still_current() then
                pcall(vim.api.nvim_buf_call, buf, function()
                  pcall(vim.api.nvim_win_set_cursor, 0, { entry.lnum, 0 })
                  vim.cmd "normal! zz"
                end)
              end
            end,
          })
        end

        local is_markdown = filepath:match "%.md$" or filepath:match "%.markdown$"

        if not is_markdown then
          -- Try to display as image/video
          local img_content = build_image_content(filepath, winid)
          if img_content then
            vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, img_content.lines)
            vim.api.nvim_buf_clear_namespace(bufnr, ns, 0, -1)
            display_utils.apply_content_to_buffer(bufnr, ns, img_content)
            -- A picker or another preview can reuse this scratch while the terminal is preparing the file.
            local tick = vim.api.nvim_buf_get_changedtick(bufnr)
            local function owns_media()
              return still_current() and vim.api.nvim_buf_get_changedtick(bufnr) == tick
            end
            vim.schedule(function()
              if not owns_media() then return end
              image_state = display_utils.setup_images(winid, img_content, ns, { buf = bufnr, is_current = owns_media })
            end)
            return
          end

          return preview_file()
        end

        local stat = vim.uv.fs_stat(filepath)
        if not stat or stat.type ~= "file" then
          source = nil
          -- Telescope lists directories and handles missing entries. Opening pipes and devices can block.
          if not stat or stat.type == "directory" then preview_file() end
          return
        end
        -- Telescope's raw preview can navigate to matches beyond the rendered line limit.
        local MAX_PREVIEW_LINES = 500
        if entry.lnum and entry.lnum > MAX_PREVIEW_LINES then return preview_file() end
        local ok, lines = pcall(vim.fn.readfile, filepath, "", MAX_PREVIEW_LINES)
        if not ok then
          source = nil
          return preview_file()
        end
        if #lines == 0 then return end
        local version = { stat.dev, stat.ino, stat.size, stat.mtime, stat.ctime }
        if not vim.deep_equal(source.version, version) then
          source.version, source.failed_downloads = version, {}
        end

        require("md-render").setup_highlights()
        local preview = require "md-render.preview"
        local max_width = math.max(1, display_utils.usable_win_width(winid) - 4)
        -- buf_dir is required to resolve relative image paths and Obsidian
        -- wiki-links (e.g. ![[IMG.jpeg]]); without it the vault root cannot
        -- be located and images render only as their placeholder header text.
        -- text_scale = false: nothing here paints OSC 66 runs, and a scaled
        -- heading reserves a rendered row whether or not it is ever painted.
        -- Clearing the previous run also costs a full-screen repaint, which a
        -- previewer redrawing on every cursor step cannot afford.
        local build_opts = {
          max_width = max_width,
          buf_dir = vim.fn.fnamemodify(filepath, ":h"),
          text_scale = false,
        }

        -- Stage 1: build markdown content (~25 ms for 9-image files).
        local content = vim.api.nvim_buf_call(bufnr, function()
          return preview.build_content(lines, build_opts)
        end)
        if not still_current() then return end

        -- Stage 2: apply to buffer (yields after, so the picker can absorb
        -- keypresses queued during Stage 1).
        vim.schedule(function()
          if not still_current() then return end
          vim.api.nvim_buf_clear_namespace(bufnr, ns, 0, -1)
          display_utils.apply_content_to_buffer(bufnr, ns, content)

          -- Scroll to the matched source line
          local line = entry.lnum
          if line then
            vim.schedule(function()
              if still_current() then display_utils.scroll_to_picker_line(winid, line, content) end
            end)
          end

          -- Stage 3: image setup (~15 ms). Final yield so the picker stays
          -- responsive even when this stage runs.
          vim.schedule(function()
            if not still_current() then return end
            image_state = display_utils.setup_images(winid, content, ns, {
              buf = bufnr,
              failed_downloads = source.failed_downloads,
              is_current = still_current,
              build_content = function()
                return vim.api.nvim_buf_call(bufnr, function()
                  return preview.build_content(lines, build_opts)
                end)
              end,
            })
          end)
        end)
      end, RENDER_DEBOUNCE_MS)
    end,
    teardown = clear_selection,
  }
  local preview = previewer.preview
  local previous_win
  function previewer:preview(entry, status)
    -- After a narrow layout closes the pane, Telescope keeps using the old window until bufnr is cleared.
    local pane = status.layout and status.layout.preview
    local win = pane and pane.winid or status.preview_win
    if self.state and previous_win ~= win then self.state.bufnr = nil end
    previous_win = win
    if not entry then
      clear_selection()
      -- On resume Telescope may still point to the empty buffer it deleted at teardown.
      if self._empty_bufnr and not vim.api.nvim_buf_is_valid(self._empty_bufnr) then self._empty_bufnr = nil end
    end
    return preview(self, entry, status)
  end
  return previewer
end

return M
