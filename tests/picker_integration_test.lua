-- Run: nvim --headless -u NONE --noplugin -i NONE -l tests/picker_integration_test.lua
package.path = vim.fn.getcwd() .. "/lua/?.lua;" .. vim.fn.getcwd() .. "/lua/?/init.lua;" .. package.path

local root = vim.fn.tempname()
vim.fn.mkdir(root .. "/notes", "p")
local path = root .. "/notes/readme.md"
vim.fn.writefile({ "# Title", "", "First match", "", "![Local](picture.png)", "", "Last match" }, path)
assert(vim.uv.fs_copyfile("tests/fixtures/test_4x4.png", root .. "/notes/picture.png"))
local tab_image_name = "a\t" .. string.rep("b", 30) .. ".png"
assert(vim.uv.fs_copyfile("tests/fixtures/test_4x4.png", root .. "/" .. tab_image_name))
require("md-render.text_size").setup { enabled = false }
require("md-render.image")._set_kitty_supported(true)

-- Keep the parser and Neovim buffers real; intercept only terminal graphics.
local display = require "md-render.display_utils"
local rendered, cleaned = {}, 0
display.setup_images = function(win, content, _, opts)
  rendered[#rendered + 1] = { content = content, opts = opts }
  return { win = win }
end
display.cleanup_images = function()
  cleaned = cleaned + 1
end
local function wait_for(fn)
  assert(vim.wait(1000, fn, 5), "picker render did not finish")
end
local function expected_row(content, line)
  for row, source in ipairs(content.source_line_map) do
    if source >= line then return row end
  end
  return #content.source_line_map
end
local table_file = "tests/fixtures/picker-table.md"
local function assert_table_hits(winid, select_hit)
  vim.api.nvim_win_set_config(winid, { height = 1, width = 48 })
  for _, hit in ipairs {
    { 3, "Report" },
    { 4, "─" },
    { 5, "Harbor" },
    { 7, "Standalone" },
    { 9, "Monday" },
    { 11, "Closing" },
    { 14, "Ledger" },
    { 15, "Shift board" },
    { 18, "Daybook" },
  } do
    select_hit(hit[1])
    local visible = vim.api.nvim_win_call(winid, function()
      return vim.fn.getline(vim.fn.line "w0")
    end)
    assert(visible:find(hit[2], 1, true), ("source line %d showed %q, expected %s"):format(hit[1], visible, hit[2]))
  end
end
local function assert_media_header(winid, content, backend)
  local bufnr, header = vim.api.nvim_win_get_buf(winid), content.lines[1]
  assert(
    vim.api.nvim_get_current_buf() ~= bufnr and vim.bo.tabstop == 4 and vim.bo[bufnr].tabstop == 8,
    backend .. " fixture must use a different current buffer's tab width"
  )
  assert(display.usable_win_width(winid) == 20, backend .. " fixture must have 20 text columns")
  assert(header:find("\t", 1, true), backend .. " must retain the filename's tab")
  local width = vim.api.nvim_buf_call(bufnr, function()
    return vim.fn.strdisplaywidth(header)
  end)
  assert(width <= display.usable_win_width(winid), backend .. " measured the header in another buffer")
  assert(
    vim.api.nvim_win_text_height(winid, { start_row = 0, end_row = 0 }).all == 1,
    backend .. " media header unexpectedly wraps"
  )
end

package.preload["telescope.previewers"] = function()
  return {
    new_buffer_previewer = function(spec)
      function spec:preview(entry, status)
        -- Telescope 0.1 passes the preview window directly and creates a buffer per entry.
        local buf = vim.api.nvim_create_buf(false, true)
        vim.api.nvim_win_set_buf(status.preview_win, buf)
        self.state = { winid = status.preview_win, bufnr = buf }
        self:define_preview(entry, status)
      end
      return spec
    end,
  }
end
local telescope = require("md-render.telescope").previewer()
local win = vim.api.nvim_get_current_win()
local function select_telescope(line)
  telescope:preview({ path = path, lnum = line }, { preview_win = win })
  return vim.api.nvim_win_get_buf(win)
end
for _, line in ipairs { 3, 7 } do
  local count = #rendered
  local buf = select_telescope(line)
  wait_for(function()
    return #rendered == count + 1
  end)
  assert(vim.api.nvim_buf_line_count(buf) > 1, "same-file grep entry kept an empty replacement buffer")
  assert(
    vim.api.nvim_win_get_cursor(win)[1] == expected_row(rendered[#rendered].content, line),
    "grep hit did not move"
  )
end
local count = #rendered
select_telescope(3)
select_telescope(7)
wait_for(function()
  return #rendered == count + 1
end)
assert(
  vim.api.nvim_win_get_cursor(win)[1] == expected_row(rendered[#rendered].content, 7),
  "debounce used an old grep hit"
)
select_telescope(3)
telescope.teardown()
vim.wait(100)
assert(#rendered == count + 1 and cleaned >= 3, "teardown left a pending render or old graphics")

-- The real API can replace the preview buffer without calling define_preview.
local telescope_path, plenary_path = vim.env.MD_RENDER_TELESCOPE_PATH, vim.env.MD_RENDER_PLENARY_PATH
local has_telescope = telescope_path and telescope_path ~= "" and plenary_path and plenary_path ~= ""
assert(
  vim.env.MD_RENDER_REQUIRE_TELESCOPE ~= "1" or has_telescope,
  "required Telescope integration needs MD_RENDER_TELESCOPE_PATH and MD_RENDER_PLENARY_PATH"
)
if has_telescope then
  vim.opt.rtp:prepend(plenary_path)
  vim.opt.rtp:prepend(telescope_path)
  package.loaded["telescope.previewers"], package.preload["telescope.previewers"] = nil, nil
  local real = require("md-render.telescope").previewer()
  local status = { layout = { preview = { winid = win } } }
  for _, line in ipairs { 3, 7 } do
    count = #rendered
    real:preview({ path = path, lnum = line }, status)
    wait_for(function()
      return #rendered == count + 1
    end)
    assert(vim.api.nvim_win_get_buf(win) == real.state.bufnr, "Telescope rendered into an old buffer")
    assert(vim.api.nvim_win_get_cursor(win)[1] == expected_row(rendered[#rendered].content, line))
  end
  count = #rendered
  real:preview({ path = path, lnum = 3 }, status)
  real:preview({ path = path, lnum = 7 }, status)
  wait_for(function()
    return #rendered == count + 1
  end)
  assert(vim.api.nvim_win_get_cursor(win)[1] == expected_row(rendered[#rendered].content, 7))

  do
    local remote = root .. "/telescope.md"
    local url = "https://example.test/missing.png"
    local entry = { path = remote, lnum = 1 }
    local picker = require("md-render.telescope").previewer()
    local pane = vim.api.nvim_open_win(vim.api.nvim_create_buf(false, true), false, { split = "right", win = win })
    local layout = { preview = { winid = pane } }
    local function failures_for(hit)
      local before = #rendered
      picker:preview(hit, { layout = layout, preview_win = pane }) -- the original pane can close on resize
      wait_for(function()
        return #rendered == before + 1
      end)
      return rendered[#rendered].opts.failed_downloads or {}
    end
    local function expect_retry(message)
      local failures = failures_for(entry)
      assert(failures[url] == nil, message)
      failures[url] = "HTTP 404"
    end
    local function expect_empty(message)
      local last_buf = vim.api.nvim_win_get_buf(win)
      picker:preview(nil, status)
      local empty = vim.api.nvim_win_get_buf(win)
      assert(empty ~= last_buf and vim.deep_equal(vim.api.nvim_buf_get_lines(empty, 0, -1, false), { "" }), message)
    end
    vim.fn.writefile({ "![Missing](" .. url .. ")" }, remote)
    local first = failures_for(entry)
    first[url] = "HTTP 404"
    local buf = picker.state.bufnr
    assert(
      failures_for(entry)[url] == "HTTP 404" and picker.state.bufnr ~= buf,
      "Telescope reflow lost the download error"
    )
    vim.api.nvim_win_close(pane, true)
    layout.preview.winid = win
    picker.state.winid = win -- Telescope updates this before it previews in the replacement window.
    assert(failures_for(entry)[url] == "HTTP 404", "restoring a hidden Telescope pane lost the download error")
    assert(vim.api.nvim_win_get_buf(win) == picker.state.bufnr, "Telescope did not render in the replacement window")

    vim.fn.writefile({ "![Missing](" .. url .. ")", "edited" }, remote)
    local edited = failures_for(entry)
    first[url] = "late error"
    assert(edited[url] == nil, "edited Telescope source inherited a previous download error")
    edited[url] = "HTTP 404"
    local old_render = rendered[#rendered].opts
    local second_hit = { path = remote, lnum = 2 }
    assert(failures_for(second_hit) == edited, "another Telescope hit in the same file retried the download")
    assert(not old_render.is_current(), "the previous Telescope result can still update the preview")
    assert(vim.api.nvim_win_get_cursor(win)[1] == expected_row(rendered[#rendered].content, second_hit.lnum))
    second_hit.col = 2
    assert(failures_for(second_hit) == edited, "changing a match column discarded the file's failure")

    local other_file = { path = path, lnum = 3 }
    assert(failures_for(other_file)[url] == nil, "another Telescope file inherited the previous failure")
    expect_retry "returning from another Telescope file retained a failure"
    picker:preview(other_file, status)
    expect_retry "visiting another Telescope file during debounce retained a failure"
    expect_empty "an empty Telescope result set still displays the previous entry"
    expect_retry "clearing Telescope results retained the download error"
    picker:teardown()
    expect_retry "reopening the Telescope previewer inherited a download error"
    expect_empty "a reused Telescope previewer still displays the previous entry when its results empty"
    picker:teardown()
  end

  do
    local directory, deleted, racing = root .. "/directory.md", root .. "/deleted.md", root .. "/race.md"
    vim.fn.mkdir(directory)
    vim.fn.writefile({ "child" }, directory .. "/child.txt")
    vim.fn.writefile({ "# Deleted" }, deleted)
    vim.fn.writefile({ "# Raced" }, racing)
    local conf, readfile = require("telescope.config").values, vim.fn.readfile
    local native, delegated, reads = conf.buffer_previewer_maker, {}, {}
    conf.buffer_previewer_maker = function(file, ...)
      delegated[file] = true
      return native(file, ...)
    end
    vim.fn.readfile = function(file, ...)
      if file == racing then assert(vim.uv.fs_unlink(file)) end -- disappears after stat
      reads[file] = true
      return readfile(file, ...)
    end
    for _, file in ipairs { directory, deleted, racing } do
      real:preview({ path = file }, status)
      if file == deleted then assert(vim.uv.fs_unlink(file)) end -- disappears during debounce
      wait_for(function()
        return delegated[file]
      end)
      if file == directory then
        wait_for(function()
          return table.concat(vim.api.nvim_buf_get_lines(real.state.bufnr, 0, -1, false)):find("child.txt", 1, true)
        end)
      else
        assert(vim.deep_equal(vim.api.nvim_buf_get_lines(real.state.bufnr, 0, -1, false), { "" }))
      end
    end
    conf.buffer_previewer_maker, vim.fn.readfile = native, readfile
    assert(not reads[directory] and not reads[deleted] and reads[racing], "unexpected Markdown file read")
  end

  local long_path, lines = root .. "/long.md", {}
  for i = 1, 600 do
    lines[i] = "line " .. i
  end
  vim.fn.writefile(lines, long_path)
  count = #rendered
  real:preview({ path = long_path, lnum = 500 }, status)
  wait_for(function()
    return #rendered == count + 1
  end)
  local source_map = rendered[#rendered].content.source_line_map
  assert(source_map[#source_map] <= 500, "Telescope exceeded its rendered line limit")
  real:preview({ path = long_path, lnum = 550 }, status)
  wait_for(function()
    return vim.api.nvim_win_get_buf(win) == real.state.bufnr and vim.api.nvim_win_get_cursor(win)[1] == 550
  end)
  local raw = vim.api.nvim_buf_get_lines(real.state.bufnr, 0, -1, false)
  -- Telescope may retain the file's final newline as an empty preview row.
  if raw[#raw] == "" then table.remove(raw) end
  assert(vim.deep_equal(raw, lines), "raw fallback changed source content")

  local caller_buf, saved_tabstop = vim.api.nvim_get_current_buf(), vim.bo.tabstop
  vim.bo[caller_buf].tabstop = 4
  local narrow_win = vim.api.nvim_open_win(vim.api.nvim_create_buf(false, true), false, {
    relative = "editor",
    row = 0,
    col = 0,
    width = 20,
    height = 12,
    style = "minimal",
  })
  vim.wo[narrow_win].wrap = true
  count = #rendered
  real:preview({ path = root .. "/" .. tab_image_name }, { layout = { preview = { winid = narrow_win } } })
  vim.bo[real.state.bufnr].tabstop = 8
  wait_for(function()
    return #rendered == count + 1
  end)
  assert_media_header(narrow_win, rendered[#rendered].content, "real Telescope")
  assert_table_hits(narrow_win, function(line)
    count = #rendered
    real:preview({ path = table_file, lnum = line }, { layout = { preview = { winid = narrow_win } } })
    wait_for(function()
      return #rendered == count + 1
    end)
  end)
  vim.api.nvim_win_close(narrow_win, true)
  vim.bo[caller_buf].tabstop = saved_tabstop

  count = #rendered
  real:preview({ path = path, lnum = 3 }, status)
  wait_for(function()
    return vim.api.nvim_win_get_buf(win) == real.state.bufnr
  end)
  real:preview(nil, status) -- An empty result set uses another buffer without define_preview.
  vim.wait(100)
  assert(#rendered == count, "clearing Telescope results let stale graphics reach its empty buffer")
  real:preview({ path = path, lnum = 7 }, status)
  real:teardown()
  vim.wait(100)
  assert(#rendered == count, "Telescope teardown left a pending render")

  -- The jumplist picker captures positions inside the Insert mapping, before its prompt opens.
  local child = vim.fn.jobstart(
    { vim.v.progpath, "--embed", "--headless", "-n", "-u", "NONE", "--noplugin", "-i", "NONE" },
    { rpc = true, env = { NVIM_LOG_FILE = root .. "/jumplist.log" } }
  )
  local function lua(code)
    return vim.rpcrequest(child, "nvim_exec_lua", code, {})
  end
  local function input(keys, condition, message)
    vim.rpcrequest(child, "nvim_input", keys)
    assert(
      vim.wait(2000, function()
        return lua(condition)
      end),
      message
    )
  end
  local ok, err = pcall(function()
    lua [[
      vim.opt.rtp:prepend(vim.env.MD_RENDER_PLENARY_PATH)
      vim.opt.rtp:prepend(vim.env.MD_RENDER_TELESCOPE_PATH)
      vim.opt.rtp:prepend(vim.fn.getcwd())
      require("telescope").setup { defaults = { history = false } }
      require("md-render.text_size").setup { enabled = false }
      local preview = require "md-render.preview"
      vim.api.nvim_buf_set_name(0, vim.fn.tempname() .. ".md")
      vim.bo.filetype = "markdown"
      vim.api.nvim_buf_set_lines(0, 0, -1, false, { "# Prefix", "", "body", "", "# Target" })
      preview.toggle()
      render = vim.api.nvim_get_current_buf()
      original_row = vim.fn.search("Target")
      assert(original_row > 0)
      vim.cmd.clearjumps()
      vim.cmd("normal! m'")
      preview.toggle()
      vim.api.nvim_win_set_cursor(0, { 1, 0 })
      vim.api.nvim_create_autocmd("TextChangedI", { buffer = 0, once = true, callback = function() edited = true end })
      vim.keymap.set("i", "<F8>", function()
        require("telescope.builtin").jumplist { default_text = "Target", previewer = false }
      end, { buffer = 0 })
    ]]
    input("O# New", "return edited == true", "missing Insert edit")
    input(
      "<F8>",
      [[
        local entry = require("telescope.actions.state").get_selected_entry()
        return vim.bo.filetype == "TelescopePrompt" and entry ~= nil and entry.bufnr == render
          and entry.text:find("Target") ~= nil
      ]],
      "missing rendered Target in the jumplist picker"
    )
    local selected_row = lua [[return require("telescope.actions.state").get_selected_entry().lnum]]
    input("<CR>", "return vim.api.nvim_get_current_buf() == render", "jumplist selection did not open the render")
    local landed = lua [[return { row = vim.fn.line("."), text = vim.fn.getline("."), original = original_row }]]
    assert(
      landed.row == selected_row and landed.row > landed.original and landed.text:find("Target", 1, true),
      "jumplist selected row " .. selected_row .. " and landed at " .. vim.inspect(landed)
    )
  end)
  vim.fn.jobstop(child)
  assert(ok, err)
  print "Real Telescope dependency: previews, teardown and rendered jumplist selection OK"
else
  print "SKIP real Telescope picker contract: set MD_RENDER_TELESCOPE_PATH and MD_RENDER_PLENARY_PATH"
end

local fallback = 0
package.preload["snacks.picker.preview"] = function()
  return {
    file = function(ctx)
      fallback = fallback + 1
      assert(ctx.prev == nil, "native fallback must not skip a reset same-file preview")
      ctx.preview:reset()
      vim.api.nvim_buf_set_lines(ctx.buf, 0, -1, false, { "native file preview" })
    end,
  }
end
_G.Snacks = {
  picker = {
    util = {
      path = function(item)
        return item and item.file and (item.cwd .. "/" .. item.file)
      end,
    },
  },
}
local preview = { win = { win = win, buf = vim.api.nvim_create_buf(false, true) }, state = {} }
vim.api.nvim_win_set_buf(win, preview.win.buf)
function preview:reset()
  vim.bo[self.win.buf].modifiable = true
  vim.api.nvim_buf_set_lines(self.win.buf, 0, -1, false, {})
  vim.api.nvim_buf_clear_namespace(self.win.buf, -1, 0, -1)
end
function preview:set_title() end
function preview:minimal() end
local ctx = setmetatable({
  preview = preview,
  item = { cwd = root, file = "notes/readme.md", pos = { 3, 0 } },
  picker = { preview = preview, opts = { previewers = { file = { max_size = 1024, max_line_length = 500 } } } },
}, {
  __index = function(_, key)
    return key == "buf" and preview.win.buf or key == "win" and preview.win.win or nil
  end,
})
function ctx.picker:current()
  return ctx.item
end
local snacks = require("md-render.snacks").preview()
snacks(ctx)
local content = rendered[#rendered].content
assert(content.image_placements[1].path == root .. "/notes/picture.png", "relative image used the editor cwd")
count = #rendered
ctx.item.pos = { 7, 0 }
snacks(ctx)
assert(#rendered == count, "unchanged rendered buffer should be reusable")
assert(vim.api.nvim_win_get_cursor(win)[1] == expected_row(content, 7), "Snacks same-file grep did not move")

local old_render = rendered[#rendered].opts
preview:reset() -- Snacks Preview:refresh() clears the same scratch buffer on layout changes.
assert(not old_render.is_current(), "a reset scratch still accepted media from the previous preview")
snacks(ctx)
assert(#rendered == count + 1 and vim.api.nvim_buf_line_count(ctx.buf) > 1, "layout reset left a blank cached preview")
assert(not old_render.is_current(), "a new render made the previous media callbacks current again")
preview.win.buf = vim.api.nvim_create_buf(false, true)
vim.api.nvim_win_set_buf(win, preview.win.buf)
snacks(ctx)
assert(#rendered == count + 2 and vim.api.nvim_buf_line_count(ctx.buf) > 1, "replacement buffer reused old render")

vim.fn.writefile({ string.rep("x", 2048) }, root .. "/large.md")
local readfile = vim.fn.readfile
vim.fn.readfile = function(file, ...)
  assert(file ~= root .. "/large.md", "oversized Markdown was read before native size limit")
  return readfile(file, ...)
end
ctx.item = { cwd = root, file = "large.md", pos = { 1, 0 } }
ctx.prev = ctx.item
snacks(ctx)
vim.fn.readfile = readfile
assert(fallback == 1 and #rendered == count + 2, "oversized Markdown bypassed the native previewer")

local binary_files = { "binary-nul.md", "binary-control.md" }
for index, name in ipairs(binary_files) do
  local file = assert(io.open(root .. "/" .. name, "wb"))
  file:write("# Binary\n**literal**" .. string.char(index - 1) .. " tail\n")
  file:close()
  ctx.item = { cwd = root, file = name }
  ctx.prev = ctx.item
  snacks(ctx)
  assert(fallback == index + 1 and #rendered == count + 2, "binary Markdown entered the renderer")
end

-- Grep hits can come from a newer file at the same path while the scratch stays intact.
do
  local changed = root .. "/changed.md"
  local function save(target, line, stamp)
    vim.fn.writefile({ line, "", "![remote](https://example.invalid/changed.png)" }, target)
    assert(vim.uv.fs_utime(target, stamp, stamp))
  end
  local function selected_line()
    snacks(ctx)
    return vim.trim(vim.api.nvim_buf_get_lines(ctx.buf, 0, 1, false)[1])
  end
  save(changed, "hit-one", 1700000000.125)
  ctx.item = { cwd = root, file = "changed.md", pos = { 1, 0 } }
  assert(selected_line() == "hit-one")
  local before = #rendered
  local failures = rendered[#rendered].opts.failed_downloads
  assert(selected_line() == "hit-one" and #rendered == before, "unchanged grep hit rebuilt its preview")
  save(changed, "hit-two", 1700000000.625)
  assert(selected_line() == "hit-two", "same-size save in the same second reused stale Markdown")
  assert(rendered[#rendered].opts.failed_downloads ~= failures, "source save retained old download failures")
  save(changed .. ".new", "hit-new", 1700000000.625)
  assert(vim.uv.fs_rename(changed .. ".new", changed))
  assert(selected_line() == "hit-new", "renamed replacement reused stale Markdown")
  assert(vim.uv.fs_unlink(changed))
  assert(selected_line() == "native file preview", "a deleted Markdown file kept its old preview")
end

-- Narrow picker windows must budget their gutter and keep media headers on one row.
do
  local narrow_path = root .. "/narrow.md"
  vim.fn.writefile({ "before", "", "---", "", "```lua", string.rep("x", 100), "```" }, narrow_path)
  local image_name = string.rep("long-name-", 12) .. ".png"
  local video_name = "clip.mp4"
  vim.fn.writefile({ "....ftypisom" }, root .. "/" .. video_name)
  assert(vim.uv.fs_copyfile("tests/fixtures/test_4x4.png", root .. "/" .. image_name))
  local narrow_buf = vim.api.nvim_create_buf(false, true)
  local narrow_win = vim.api.nvim_open_win(narrow_buf, true, {
    relative = "editor",
    row = 0,
    col = 0,
    width = 20,
    height = 12,
    style = "minimal",
  })
  vim.wo[narrow_win].wrap = true
  vim.wo[narrow_win].number, vim.wo[narrow_win].signcolumn, vim.wo[narrow_win].foldcolumn = true, "yes", "1"
  local narrow_preview = { win = { win = narrow_win, buf = narrow_buf }, state = {} }
  narrow_preview.reset, narrow_preview.set_title, narrow_preview.minimal =
    preview.reset, preview.set_title, preview.minimal
  local narrow_ctx = setmetatable(
    { preview = narrow_preview, picker = { preview = narrow_preview, opts = ctx.picker.opts } },
    {
      __index = function(_, key)
        return key == "buf" and narrow_buf or key == "win" and narrow_win or nil
      end,
    }
  )
  function narrow_ctx.picker:current()
    return narrow_ctx.item
  end
  ctx.item = { cwd = root, file = "notes/readme.md" }
  snacks(ctx)
  local other_picker = rendered[#rendered].opts
  for _, backend in ipairs { "telescope", "snacks" } do
    for _, name in ipairs { "narrow.md", image_name, video_name } do
      local before = #rendered
      vim.bo[narrow_buf].modifiable = true
      if backend == "telescope" then
        telescope.define_preview({ state = { winid = narrow_win, bufnr = narrow_buf } }, { path = root .. "/" .. name })
      else
        narrow_ctx.item = { cwd = root, file = name }
        snacks(narrow_ctx)
      end
      wait_for(function()
        return #rendered == before + 1
      end)
      local output = rendered[#rendered].content
      local width = display.usable_win_width(narrow_win)
      for row, text in ipairs(output.lines) do
        assert(vim.fn.strdisplaywidth(text) <= width, backend .. " exceeds the available text columns")
        assert(
          vim.api.nvim_win_text_height(narrow_win, { start_row = row - 1, end_row = row - 1 }).all == 1,
          backend .. " unexpectedly wraps a fitted row"
        )
      end
      if name == "narrow.md" then
        local rule = assert(vim.tbl_filter(function(text)
          return text:find("─", 1, true)
        end, output.lines)[1])
        assert(vim.fn.strdisplaywidth(rule) == width - 4, backend .. " must use the real picker text width")
      else
        local placement = assert(output.image_placements[1])
        assert(placement.cols <= width - 2, backend .. " media must fit the same text area")
        local owner = rendered[#rendered].opts
        assert(owner and owner.buf == narrow_buf and owner.is_current(), backend .. " media lost its preview buffer")
        vim.bo[narrow_buf].modifiable = true
        vim.api.nvim_buf_set_lines(narrow_buf, 0, -1, false, { "another preview" })
        assert(not owner.is_current(), backend .. " stale media still owns the replacement content")
      end
    end
  end
  -- The picker normally owns focus while the preview uses different buffer options.
  vim.api.nvim_set_current_win(win)
  local caller_buf, saved_tabstop = vim.api.nvim_get_current_buf(), vim.bo.tabstop
  vim.bo[caller_buf].tabstop, vim.bo[narrow_buf].tabstop = 4, 8
  vim.wo[narrow_win].number, vim.wo[narrow_win].signcolumn, vim.wo[narrow_win].foldcolumn = false, "no", "0"
  for _, backend in ipairs { "telescope", "snacks" } do
    local before = #rendered
    vim.bo[narrow_buf].modifiable = true
    if backend == "telescope" then
      telescope.define_preview({ state = { winid = narrow_win, bufnr = narrow_buf } }, {
        path = root .. "/" .. tab_image_name,
      })
    else
      narrow_ctx.item = { cwd = root, file = tab_image_name }
      snacks(narrow_ctx)
    end
    wait_for(function()
      return #rendered == before + 1
    end)
    assert_media_header(narrow_win, rendered[#rendered].content, backend)
  end
  vim.bo[caller_buf].tabstop = saved_tabstop
  telescope.teardown()
  vim.api.nvim_win_close(narrow_win, true)
  vim.api.nvim_buf_delete(narrow_buf, { force = true })
  assert(other_picker.is_current(), "a second picker using the same previewer retired the first")
end

-- Optional real dependency contract: exercise Snacks' actual reset/refresh/file methods.
local snacks_path = vim.env.MD_RENDER_SNACKS_PATH
if snacks_path and snacks_path ~= "" then
  vim.opt.rtp:prepend(snacks_path)
  package.loaded["snacks.picker.preview"], package.preload["snacks.picker.preview"] = nil, nil
  require "snacks"
  local window = Snacks.win { width = 60, height = 12, enter = false, show = true }
  preview = setmetatable({ win = window, state = {} }, { __index = require "snacks.picker.core.preview" })
  ctx.preview = preview
  ctx.picker.preview = preview
  local remote_url = "https://example.invalid/layout.png"
  vim.fn.writefile({ "# Preview", "", "![remote](" .. remote_url .. ")" }, root .. "/layout.md")
  ctx.item = { cwd = root, file = "layout.md", pos = { 3, 0 } }
  preview.item = ctx.item
  ctx.prev = nil
  local native = require("md-render.snacks").preview()
  native(ctx)
  assert(vim.api.nvim_buf_line_count(ctx.buf) > 1, "real Snacks initial preview failed")
  count = #rendered
  local old = rendered[count].opts
  preview:refresh {
    show_preview = function()
      native(ctx)
    end,
  }
  wait_for(function()
    return #rendered == count + 1
  end)
  assert(vim.api.nvim_buf_line_count(ctx.buf) > 1, "real Snacks layout refresh blanked the preview")
  assert(
    old.failed_downloads == rendered[#rendered].opts.failed_downloads,
    "real layout refresh lost its failure cache"
  )
  ctx.item = { cwd = root, file = "large.md" }
  ctx.prev, preview.item = ctx.item, ctx.item
  native(ctx)
  assert(vim.api.nvim_buf_get_lines(ctx.buf, 0, 1, false)[1]:find("large file", 1, true), "native size warning missing")
  for _, name in ipairs(binary_files) do
    ctx.item = { cwd = root, file = name }
    ctx.prev, preview.item = nil, ctx.item
    require("snacks.picker.preview").file(ctx)
    local expected = vim.api.nvim_buf_get_lines(ctx.buf, 0, -1, false)
    preview:reset()
    ctx.prev = ctx.item
    local before = #rendered
    native(ctx)
    assert(#rendered == before, "binary Markdown entered the renderer with real Snacks")
    assert(
      vim.deep_equal(vim.api.nvim_buf_get_lines(ctx.buf, 0, -1, false), expected),
      "binary Markdown did not preserve the native raw preview"
    )
  end
  local caller_buf, saved_tabstop = vim.api.nvim_get_current_buf(), vim.bo.tabstop
  vim.bo[caller_buf].tabstop = 4
  vim.api.nvim_win_set_config(ctx.win, { width = 20 })
  preview:reset()
  vim.bo[ctx.buf].tabstop = 8
  ctx.item = { cwd = root, file = tab_image_name }
  preview.item = ctx.item
  count = #rendered
  native(ctx)
  assert_media_header(ctx.win, rendered[#rendered].content, "real Snacks")
  native(ctx)
  assert(#rendered == count + 1, "real Snacks must reuse a fitted media header")
  preview:refresh {
    show_preview = function()
      native(ctx)
    end,
  }
  wait_for(function()
    return #rendered == count + 2
  end)
  assert_media_header(ctx.win, rendered[#rendered].content, "real Snacks after refresh")
  vim.bo[caller_buf].tabstop = saved_tabstop
  assert_table_hits(ctx.win, function(line)
    ctx.item = { cwd = vim.fn.getcwd(), file = table_file, pos = { line, 0 } }
    preview.item = ctx.item
    native(ctx)
  end)
  window:destroy()

  -- Responsive presets can remove the preview window while the picker keeps the same result.
  local reported, item = nil, { file = root .. "/layout.md", text = "layout.md" }
  local other = { file = path, text = "readme.md" }
  count = #rendered
  local picker = Snacks.picker.pick {
    items = { item, other },
    enter = false,
    layout = "default",
    format = "text",
    preview = native,
    on_change = function(_, selected)
      reported = selected
    end,
  }
  wait_for(function()
    return picker.preview.item == item and #rendered > count
  end)
  local on_change = picker.opts.on_change
  local before_hide = rendered[#rendered].opts
  before_hide.failed_downloads[remote_url] = "HTTP 404"
  picker:set_layout "select"
  assert(not picker.preview.win:valid() and picker:current() == item and not before_hide.is_current())
  picker:set_layout "default"
  wait_for(function()
    return picker.preview.item == item and rendered[#rendered].opts ~= before_hide
  end)
  assert(rendered[#rendered].opts.failed_downloads[remote_url] == "HTTP 404", "restoring a hidden Snacks pane retried")
  assert(picker.opts.on_change == on_change, "restoring the pane kept the temporary selection listener")
  local function filter(pattern, expected)
    picker.input:set(pattern)
    picker:find { refresh = false }
    wait_for(function()
      return not picker:is_active() and picker:current() == expected and reported == expected
    end)
  end
  local function leave_and_return(while_hidden)
    picker:set_layout "select"
    while_hidden()
    assert(picker.opts.on_change == on_change, "leaving a hidden result kept the temporary selection listener")
    local old_opts = rendered[#rendered].opts
    picker:set_layout "default"
    wait_for(function()
      return picker.preview.item == item and rendered[#rendered].opts ~= old_opts
    end)
    local failures = rendered[#rendered].opts.failed_downloads
    assert(not failures[remote_url], "returning to a hidden Snacks result kept its previous failure")
    failures[remote_url] = "HTTP 404"
  end
  leave_and_return(function()
    picker.list:move(2, true)
    wait_for(function()
      return reported == other
    end)
    picker.list:move(1, true)
    wait_for(function()
      return reported == item
    end)
  end)
  leave_and_return(function()
    filter("no-matches", nil)
    filter("layout", item)
  end)
  local previous = rendered[#rendered].opts
  picker:toggle("preview", { enable = false })
  picker:toggle("preview", { enable = true })
  wait_for(function()
    return picker.preview.item == item and rendered[#rendered].opts ~= previous
  end)
  assert(
    not rendered[#rendered].opts.failed_downloads[remote_url],
    "manually reopening the Snacks preview kept a failure"
  )
  picker:close()
  print "Real Snacks dependency: layout refresh, native filesize warning and binary preview OK"
else
  print "SKIP real Snacks picker contract: set MD_RENDER_SNACKS_PATH to an installed checkout"
end

vim.fn.delete(root, "rf")
print "Picker integration: grep navigation, layout reset, source directory and native size limit OK"
