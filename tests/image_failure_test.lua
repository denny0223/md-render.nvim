-- Real parser/buffer/backend paths; control only external producers and terminal writes.
package.path = vim.fn.getcwd() .. "/lua/?.lua;" .. vim.fn.getcwd() .. "/lua/?/init.lua;" .. package.path
local image = require "md-render.image"
local display = require "md-render.display_utils"
local builder = require("md-render.content_builder").ContentBuilder
local png = vim.fn.getcwd() .. "/tests/fixtures/test_4x4.png"
vim.opt.rtp:prepend(vim.fn.getcwd())
vim.cmd "runtime plugin/md-render.lua"
require("md-render.text_size").setup { enabled = false }
image.setup { backend = "kitty" }
image._set_kitty_supported(true)
image._test_cell_size = { cell_w = 8, cell_h = 16 }
vim.api.nvim_ui_send = function() end
local buf, win = vim.api.nvim_get_current_buf(), vim.api.nvim_get_current_win()
local ns = vim.api.nvim_create_namespace "image_failure_test"
local function wait_for(done, message)
  assert(vim.wait(2000, done, 5), message)
end
local function http_errors(session, cell)
  local pos
  if cell then
    local col = vim.fn.match(session.content.lines[cell.line + 1], "\\%" .. (cell.col + 1) .. "v")
    if col < 0 then return "" end
    pos = { cell.line, col }
  end
  local labels = {}
  for _, m in ipairs(vim.api.nvim_buf_get_extmarks(session.buf, session.ns, pos or 0, pos or -1, { details = true })) do
    local text = m[4].virt_text
    if text and text[1][2] == "ErrorMsg" then labels[#labels + 1] = assert(text[1][1]:match "HTTP %d+") end
  end
  return table.concat(labels, ",")
end
local function failure()
  for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })) do
    local text = mark[4].virt_text
    if text and text[1][2] == "ErrorMsg" then return mark end
  end
end
local function build(lines, opts)
  local b = builder.new()
  b:render_document(lines, opts or { max_width = 80 })
  local content = b:result()
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  display.apply_content_to_buffer(buf, ns, content)
  vim.bo[buf].modifiable, vim.bo[buf].modified = false, false
  return content
end
local function covers_progress(mark, content, row, progress)
  local line = content.lines[row + 1]
  local first, last = assert(line:find(progress, 1, true))
  assert(mark[2] == row and mark[3] <= first - 1, "failure missed the reserved progress position")
  assert(
    vim.fn.strdisplaywidth(line:sub(1, mark[3]) .. mark[4].virt_text[1][1]) >= vim.fn.strdisplaywidth(line:sub(1, last)),
    "short failure left progress text visible"
  )
end

-- Each download reports to its own placement even when two finish out of order.
do
  local real_system, saved_snacks = vim.system, _G.Snacks
  local forbidden, missing = "https://example.invalid/forbidden.mp4", "https://example.invalid/missing.png"
  local reflows, shared_failure = {}, "HTTP 503,HTTP 503"
  local gallery_errors, embedded_errors = {}, {}
  local function open_split(lines)
    vim.cmd "tabnew"
    local source = vim.api.nvim_get_current_buf()
    vim.bo[source].filetype = "markdown"
    vim.api.nvim_buf_set_lines(source, 0, -1, false, lines)
    vim.cmd "MdRender split width=72"
    return assert(require("md-render.preview")._toggle_sessions[source])
  end
  local function finish_png(job)
    assert(vim.uv.fs_copyfile(png, job.cmd[vim.fn.index(job.cmd, "-o") + 2]))
    job.finish { code = 0, stdout = "200" }
  end
  local function placed(session, index)
    local images, p = session.image_state, session.content.image_placements[index]
    local ready = images.objects or images.image_ids
    return p.path and ready[images.snacks and index or p.path]
  end
  _G.Snacks = {
    image = {
      terminal = {
        detect = function(ready)
          ready()
        end,
        env = function()
          return { placeholders = true }
        end,
      },
      placement = {
        new = function()
          return {
            img = {
              failed = function()
                return false
              end,
            },
            close = function() end,
          }
        end,
      },
    },
  }
  for _, backend in ipairs { "kitty", "snacks" } do
    image.setup { backend = backend }
    image._set_kitty_supported(true)
    local pending, requests = {}, {}
    vim.system = function(cmd, _, callback)
      assert(cmd[1] == "curl")
      local url = cmd[#cmd]
      requests[url] = (requests[url] or 0) + 1
      if pending[url] then callback { code = 22, stdout = "410" } end
      pending[url] = { finish = callback, cmd = cmd }
      return { kill = function() end }
    end
    local content = build({ "![first](" .. forbidden .. ")", "", "![second](" .. missing .. ")" }, { max_width = 20 })
    local tick = vim.api.nvim_buf_get_changedtick(buf)
    local state = display.setup_images(win, content, ns)
    wait_for(function()
      return pending[forbidden] and pending[missing]
    end, backend .. " did not request both URLs")
    pending[missing].finish { code = 22, stdout = "404", stderr = "" }
    pending[forbidden].finish { code = 22, stdout = "403", stderr = "" }
    local function label(placement)
      local row = placement.line + math.floor(placement.rows / 2)
      for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(buf, ns, { row, 0 }, { row, -1 }, { details = true })) do
        local text = mark[4].virt_text
        if text and text[1][2] == "ErrorMsg" then return vim.trim(text[1][1]) end
      end
    end
    wait_for(function()
      return label(content.image_placements[1]) == "HTTP 403" and label(content.image_placements[2]) == "HTTP 404"
    end, backend .. " lost or swapped the two inline HTTP errors")
    assert(vim.api.nvim_buf_get_changedtick(buf) == tick, "reporting a download error rebuilt the buffer")
    -- A layout change replaces every placement and clears its extmarks.
    content = build(
      { "label", "", "![first](" .. forbidden .. ")", "", "![second](" .. missing .. ")" },
      { max_width = 20 }
    )
    display.update_images(state, win, content, ns)
    wait_for(function()
      return requests[forbidden] + requests[missing] > 2
        or (label(content.image_placements[1]) == "HTTP 403" and label(content.image_placements[2]) == "HTTP 404")
    end, backend .. " did not restore the failure at its new position")
    assert(requests[forbidden] + requests[missing] == 2, backend .. " retried a failed download during reflow")

    -- Without a rebuild callback the embedding buffer keeps its extmarks when a peer recovers a queued image.
    local held = "https://example.invalid/held.png"
    local first_map = "https://example.invalid/first-" .. backend .. ".png"
    local map_cell = "![map](%s) | "
    content = build({
      string.rep("Map | ", 4) .. "Recovered photo | Forbidden video",
      string.rep("--- | ", 5) .. "---",
      map_cell:format(first_map)
        .. map_cell:format(held):rep(3)
        .. ('![photo](%s) | <video src="%s"></video>'):format(missing, forbidden),
    }, { max_width = 76 })
    local embedded = { buf = buf, ns = ns, content = content, image_state = state }
    local photo, video = content.image_placements[5], content.image_placements[6]
    display.update_images(state, win, content, ns)
    wait_for(function()
      return pending[first_map]
        and pending[held]
        and http_errors(embedded, photo) == "HTTP 404"
        and http_errors(embedded, video) == "HTTP 403"
    end, backend .. " did not repaint both errors while the map placements held the slots")
    pending[missing] = nil
    local recovered
    image.download_async(missing, function(path)
      recovered = path
    end)
    wait_for(function()
      return pending[missing]
    end, "the independent image request did not start")
    finish_png(pending[missing])
    wait_for(function()
      return recovered
    end, "the independent request did not publish its PNG")
    assert(not placed(embedded, 5), "the recovered image bypassed the occupied slots")
    local revision = state.revision
    finish_png(pending[first_map])
    if backend == "snacks" then
      wait_for(function()
        return state.revision > revision
      end, "the first map did not redraw while the other maps still held their slots")
    end
    pending[held].finish { code = 22, stdout = "502" }
    wait_for(function()
      return photo.path == recovered and placed(embedded, 5)
    end, backend .. " did not place the recovered image")
    assert(
      requests[missing] == 2 and requests[first_map] == 1 and requests[held] == 1,
      "the embedding started another transfer"
    )
    embedded_errors[backend] = { photo = http_errors(embedded, photo), video = http_errors(embedded, video) }

    -- The public update also accepts fresh placements without a buffer rebuild.
    local held_map = content.image_placements[2]
    wait_for(function()
      return http_errors(embedded, held_map) == "HTTP 502"
    end, "the held map did not fail")
    local map_col = vim.fn.match(content.lines[held_map.line + 1], "\\%" .. (held_map.col + 1) .. "v")
    local map_pos = { held_map.line, map_col }
    local previous
    for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(buf, ns, map_pos, map_pos, { details = true })) do
      if mark[4].virt_text and mark[4].virt_text[1][2] == "ErrorMsg" then previous = mark[1] end
    end
    -- A caller can reuse an old error's ID in its own namespace.
    local foreign = vim.api.nvim_buf_set_extmark(buf, ns, 0, 0, {
      id = assert(previous),
      virt_text = { { "application warning", "ErrorMsg" } },
      virt_text_pos = "overlay",
    })
    pending[held] = nil
    local map_path
    image.download_async(held, function(path)
      map_path = path
    end)
    wait_for(function()
      return pending[held]
    end, "the peer did not retry the map")
    finish_png(pending[held])
    wait_for(function()
      return map_path
    end, "the peer did not publish the map")
    content = vim.deepcopy(content)
    embedded.content = content
    display.update_images(state, win, content, ns)
    wait_for(function()
      return placed(embedded, 2) and placed(embedded, 3) and placed(embedded, 4)
    end, "the public update did not place the recovered maps")
    for i = 2, 4 do
      assert(http_errors(embedded, content.image_placements[i]) == "", backend .. " retained the recovered map's error")
    end
    assert(http_errors(embedded, content.image_placements[6]) == "HTTP 403", "the video lost its own error")
    display.cleanup_images(state)
    assert(http_errors(embedded, content.image_placements[6]) == "", "cleanup retained the failed video label")
    local caller_mark = vim.api.nvim_buf_get_extmark_by_id(buf, ns, foreign, { details = true })
    assert(
      caller_mark[3] and caller_mark[3].virt_text[1][1] == "application warning",
      "cleanup erased the caller's mark"
    )
    vim.api.nvim_buf_del_extmark(buf, ns, foreign)
    vim.fn.delete(map_path)
    vim.fn.delete(recovered)
    vim.fn.delete(assert(image.get_cached(first_map)))

    -- Loading the neighbor must preserve the poster's share of the failed video request.
    local shared = ("https://example.invalid/video-first-%d"):format(vim.uv.hrtime())
    local neighbor = shared .. ".png"
    local session = open_split {
      "| Video attachment | Article thumbnail | Nearby map |",
      "| --- | --- | --- |",
      ('| <video src="%s"></video> | ![poster](%s) | ![map](%s) |'):format(shared, shared, neighbor),
    }
    wait_for(function()
      return pending[shared]
    end, backend .. " did not start the video download")
    assert(vim.list_contains(pending[shared].cmd, "104857600"), backend .. " did not start with the video size limit")
    pending[shared].finish { code = 22, stdout = "503" }
    wait_for(function()
      return pending[neighbor] and http_errors(session) == shared_failure
    end, backend .. " did not show the shared failure on both placements")
    local before = session.content
    finish_png(pending[neighbor])
    wait_for(function()
      return session.content ~= before and placed(session, 3) and http_errors(session):find(",", 1, true)
    end, backend .. " did not place the neighboring PNG and repaint both errors")
    reflows[backend] = { requests = requests[shared], errors = http_errors(session) }
    vim.cmd "tabclose!"
    vim.fn.delete(assert(image.get_cached(neighbor)))

    -- The video must reach its own limit even on a page with nothing else to trigger a redraw.
    local large = shared .. "/large"
    session = open_split {
      "Poster | Clip",
      "--- | ---",
      ('![poster](%s) | <video src="%s"></video>'):format(large, large),
    }
    wait_for(function()
      return pending[large]
    end, backend .. " did not start the thumbnail")
    local first = pending[large]
    pending[large] = nil
    assert(vim.list_contains(first.cmd, "20000000"))
    -- Change the layout while both original waiters still occupy their download slots.
    session:rebuild(true)
    session:refresh_images()
    local notify, interrupted = vim.notify_once, false
    vim.notify_once = function(message, ...)
      if message:find("exit 63", 1, true) then interrupted = true end
      return notify(message, ...)
    end
    first.finish { code = 63 }
    wait_for(function()
      return pending[large]
    end, backend .. " left the video at the image size limit")
    vim.notify_once = notify
    assert(not interrupted, backend .. " interrupted a reflowed preview before its video could recover")
    assert(requests[large] == 2 and vim.list_contains(pending[large].cmd, "104857600"))
    pending[large].finish { code = 22, stdout = "403" }
    wait_for(function()
      return http_errors(session, session.content.image_placements[2]) == "HTTP 403"
    end, backend .. " did not show the video's own response")
    vim.cmd "tabclose!"

    -- One more PNG than available permits keeps unrelated downloads active across a rebuild.
    local columns = backend == "kitty" and 6 or 4
    local captions = { "Missing photograph", "Map", "Plan", "Side", "North", "West" }
    local urls, cells = {}, {}
    for i = 1, columns do
      urls[i] = ("%s/%d.png"):format(shared, i)
      cells[i] = ("![%s](%s)"):format(captions[i], urls[i])
    end
    session = open_split {
      table.concat(captions, " | ", 1, columns),
      string.rep("--- | ", columns - 1) .. "---",
      table.concat(cells, " | "),
    }
    local bad, map = urls[1], urls[2]
    wait_for(function()
      return pending[bad] and pending[map]
    end, backend .. " did not request both first images")
    pending[bad].finish { code = 22, stdout = "404" }
    wait_for(function()
      return http_errors(session, session.content.image_placements[1]) == "HTTP 404"
    end, backend .. " did not paint 404 in the first table cell")
    before = session.content
    finish_png(pending[map])
    wait_for(function()
      local path = session.content.image_placements[2].path
      return pending[urls[columns]] and session.content ~= before and path and path == image.get_cached(map)
    end, backend .. " did not rebuild for the cached map while the remaining downloads were pending")
    local function error_while_held(first_held)
      for i = first_held, columns do
        assert(requests[urls[i]] == 1 and not placed(session, i), backend .. " released a held download")
      end
      return http_errors(session, session.content.image_placements[1])
    end
    local first_held = 3
    local after_download = error_while_held(first_held)
    if backend == "kitty" then
      -- Native transmission also needs a permit. Release the plan and wait for its own rebuild.
      before = session.content
      finish_png(pending[urls[3]])
      wait_for(function()
        return session.content ~= before
      end, "Kitty did not rebuild for the plan")
      first_held = 4
    end
    wait_for(function()
      return placed(session, 2)
    end, backend .. " did not place the map with other downloads still held")
    local after_placement = error_while_held(first_held)
    for i = first_held, columns do
      finish_png(pending[urls[i]])
    end
    for i = 2, columns do
      wait_for(function()
        return placed(session, i)
      end, backend .. " did not finish gallery image " .. i)
    end
    vim.cmd "tabclose!"
    for i = 2, columns do
      vim.fn.delete(assert(image.get_cached(urls[i])))
    end
    gallery_errors[backend] =
      { after_download = after_download, after_placement = after_placement, bad_requests = requests[bad] }
  end
  local expected = { requests = 1, errors = shared_failure }
  assert(
    vim.deep_equal(reflows, { kitty = expected, snacks = expected }),
    "video-first reflow: " .. vim.inspect(reflows)
  )
  local gallery_expected = { after_download = "HTTP 404", after_placement = "HTTP 404", bad_requests = 1 }
  assert(
    vim.deep_equal(gallery_errors, { kitty = gallery_expected, snacks = gallery_expected }),
    "gallery errors with neighboring downloads held: " .. vim.inspect(gallery_errors)
  )
  local remaining = { photo = "", video = "HTTP 403" }
  assert(
    vim.deep_equal(embedded_errors, { kitty = remaining, snacks = remaining }),
    "inline errors after an embedded image recovered: " .. vim.inspect(embedded_errors)
  )
  vim.system, _G.Snacks = real_system, saved_snacks
  image.setup { backend = "kitty" }
  image._set_kitty_supported(true)
end

-- A split can recover after an edit even when the broken URL itself did not change.
do
  vim.cmd "tabnew"
  local source = vim.api.nvim_get_current_buf()
  vim.bo[source].filetype = "markdown"
  local url = "https://example.invalid/split-" .. vim.uv.hrtime() .. ".png"
  vim.api.nvim_buf_set_lines(source, 0, -1, false, {
    "<details open>",
    "<summary>Diagram</summary>",
    "",
    "![diagram](" .. url .. ")",
    "",
    "</details>",
    "",
    "original",
  })
  local attempts, online, status = 0, false, "403"
  local real_system = vim.system
  vim.system = function(cmd, _, callback)
    assert(cmd[1] == "curl")
    callback { code = 22, stdout = status, stderr = "" }
    return { pid = 0 }
  end
  image.set_download_fn(function(_, output, done)
    attempts = attempts + 1
    if not online then return false end
    assert(vim.uv.fs_copyfile(png, output))
    done(true)
    return true
  end)
  vim.cmd "MdRender split width=30"
  local session = assert(require("md-render.preview")._toggle_sessions[source])
  wait_for(function()
    return http_errors(session) == "HTTP 403"
  end, "split did not show the failed download")
  vim.api.nvim_buf_set_lines(source, -2, -1, false, { "original" })
  assert(not session:refresh_source(), "identical text counted as an edit")
  vim.api.nvim_set_current_win(session.win)
  vim.api.nvim_win_set_cursor(session.win, { session.content.callout_folds[1].header_line + 1, 0 })
  vim.cmd "normal za"
  assert(#session.content.image_placements == 0 and http_errors(session) == "", "fold did not hide the only image")
  vim.cmd "normal za"
  wait_for(function()
    return http_errors(session) == "HTTP 403"
  end, "unfolding lost the failure")
  assert(attempts == 1, "unfolding retried an unchanged URL")
  -- Native splits share this render buffer, including its settled download and layout.
  local first, content = session.win, session.content
  vim.cmd "tab split"
  local copy = vim.api.nvim_get_current_win()
  wait_for(function()
    return session.win == copy
  end, "tab split did not bind the preview")
  vim.cmd "vsplit"
  local owner = vim.api.nvim_get_current_win()
  for _, focused in ipairs { owner, copy, first, owner } do
    vim.api.nvim_set_current_win(focused)
    wait_for(function()
      return session.win == focused
    end, "native split did not take over images")
    assert(session.content == content, "switching equal layouts rebuilt the document")
  end
  vim.api.nvim_win_close(copy, true)
  assert(session.win == owner, "closing another view detached the active images")
  vim.cmd "close"
  wait_for(function()
    return session.win == first
  end, "the surviving view did not take over images")
  assert(
    not vim.wait(100, function()
        return attempts ~= 1 or http_errors(session) ~= "HTTP 403"
      end, 5) and session.content == content,
    "a shared preview repeated the download, changed layout, or stacked failure overlays"
  )
  status = "410"
  vim.cmd "close"
  vim.cmd "MdRender split"
  session = assert(require("md-render.preview")._toggle_sessions[source])
  wait_for(function()
    return http_errors(session) == "HTTP 410"
  end, "the reopened split kept an obsolete error overlay")
  online = true
  vim.api.nvim_buf_set_lines(source, -2, -1, false, { "edited" })
  vim.api.nvim_exec_autocmds("TextChanged", { buffer = source })
  wait_for(function()
    return image.get_cached(url) and http_errors(session) == ""
  end, "source edit did not recover the image")
  assert(attempts == 3, "reopen and edit should each retry once")
  vim.cmd "tabclose!"
  image.set_download_fn(nil)
  vim.system = real_system
  vim.fn.delete(assert(image.get_cached(url)))
end

-- The split retains its buffer across closing and reopening, including local conversion errors.
do
  vim.cmd "tabnew"
  local source = vim.api.nvim_get_current_buf()
  vim.bo[source].filetype = "markdown"
  vim.api.nvim_buf_set_lines(source, 0, -1, false, { "![icon](" .. png .. ")" })
  local ensure = image.ensure_png_async
  image.ensure_png_async = function(_, done)
    done(nil)
  end
  vim.cmd "MdRender split width=32"
  local session = assert(require("md-render.preview")._toggle_sessions[source])
  local function icon_failed()
    for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(session.buf, session.ns, 0, -1, { details = true })) do
      local text = mark[4].virt_text
      if text and text[1][2] == "ErrorMsg" then return true end
    end
    return false
  end
  wait_for(icon_failed, "local image conversion did not fail")
  vim.api.nvim_set_current_win(session.win)
  vim.cmd "close"
  image.ensure_png_async = ensure
  vim.cmd "MdRender split"
  wait_for(function()
    return session.image_state and session.image_state.image_ids[png]
  end, "reopening the split did not transmit the image")
  assert(not icon_failed(), "a recovered local image retained its error in the cached render buffer")
  vim.cmd "tabclose!"
end

-- The documented setup_images API permits callers without an auto-rebuild callback.
local download_preview_async = image.download_preview_async
image.download_preview_async = function(_, callback)
  callback(png)
end
image.transmit_image_async = function(_, callback)
  callback(nil)
end
-- Independent windows can use the same caller-owned buffer and namespace.
do
  local shared_ns = vim.api.nvim_create_namespace ""
  local media = { image_placements = { { path = png, line = 0, col = 0, cols = 1, rows = 1 } } }
  local function first_mark()
    return vim.api.nvim_buf_get_extmarks(buf, shared_ns, 0, -1, {})[1]
  end
  local left = display.setup_images(win, media, shared_ns)
  wait_for(first_mark, "first window did not report its failure")
  local id = first_mark()[1]
  vim.cmd "vsplit"
  local right_win = vim.api.nvim_get_current_win()
  vim.api.nvim_buf_clear_namespace(buf, shared_ns, 0, -1)
  local right = display.setup_images(right_win, vim.deepcopy(media), shared_ns)
  wait_for(first_mark, "second window did not report its failure")
  assert(first_mark()[1] == id, "fixture did not reuse the previous error ID")
  display.cleanup_images(left)
  assert(first_mark(), "closing the old renderer erased its successor's error")
  display.cleanup_images(right)
  assert(not first_mark(), "the new renderer left its own error behind")
  vim.api.nvim_win_close(right_win, true)
end
local content = build { "![remote](https://example.invalid/failure-size.png)", "", "following block" }
local p = content.image_placements[1]
local row, reserved_rows = p.line + math.floor(p.rows / 2), p.rows
local tick, source_map = vim.api.nvim_buf_get_changedtick(buf), vim.deepcopy(content.source_line_map)
local state = display.setup_images(win, content, ns)
wait_for(failure, "resized failed transmission had no feedback")
assert(p.rows < reserved_rows, "fixture did not resize the image")
covers_progress(failure(), content, row, "Loading image...")
assert(vim.api.nvim_buf_get_changedtick(buf) == tick, "failure invalidated unchanged buffer content")
assert(vim.deep_equal(vim.api.nvim_buf_get_lines(buf, 0, -1, false), content.lines))
assert(vim.deep_equal(content.source_line_map, source_map) and not vim.bo[buf].modified)
display.cleanup_images(state)

image.has_mmdc = function()
  return true
end
image.render_mermaid_async = function(_, callback)
  callback(nil)
end
image.has_plantuml, image.render_plantuml_async = image.has_mmdc, image.render_mermaid_async
for _, lang in ipairs { "mermaid", "plantuml" } do
  for _, width in ipairs { 8, 14, 16 } do
    content = build({ "```" .. lang, "A-->B", "```", "after" }, { max_width = width })
    p = content.image_placements[1]
    row = p.line + math.floor(p.rows / 2)
    state = display.setup_images(win, content, ns)
    wait_for(failure, "narrow diagram failure had no feedback")
    assert(vim.fn.strdisplaywidth(content.lines[row + 1]) <= width, "narrow progress must fit its reserved row")
    covers_progress(failure(), content, row, vim.trim(content.lines[row + 1]))
    display.cleanup_images(state)
  end
end

-- Async completion can run in another buffer with a different native tab width.
local saved_tabstop = vim.bo[buf].tabstop
vim.bo[buf].tabstop = 8
content = build({ "<details open>", "<summary>M</summary>", "", "```mermaid", "A-->B", "```", "", "</details>" }, {
  max_width = 20,
  indent = "\t",
})
p = content.image_placements[1]
row = p.line + math.floor(p.rows / 2)
local prefix_end = vim.fn.match(content.lines[row + 1], "\\%" .. (p.col + 1) .. "v")
local expected_prefix = content.lines[row + 1]:sub(1, prefix_end)
assert(expected_prefix:find("│ ", 1, true), "fixture must contain the details bar before the image")
local details_win = vim.api.nvim_open_win(buf, false, {
  relative = "editor",
  row = 0,
  col = 0,
  width = 20,
  height = 25,
  style = "minimal",
})
local caller = vim.api.nvim_create_buf(false, true)
vim.bo[caller].tabstop = 4
vim.api.nvim_win_set_buf(win, caller)
state = display.setup_images(details_win, content, ns)
wait_for(failure, "details diagram failure had no feedback")
assert(vim.api.nvim_get_current_buf() == caller, "async completion must retain the caller buffer")
local details_mark = failure()
covers_progress(details_mark, content, row, vim.trim(content.lines[row + 1]))
assert(
  details_mark[4].virt_text[1][1]:sub(1, #expected_prefix) == expected_prefix,
  "failure must retain the native tab and UTF-8 details prefix"
)
assert(not details_mark[4].virt_text[1][1]:find("Ren", 1, true), "failure retained progress in the details prefix")
display.cleanup_images(state)
vim.api.nvim_win_close(details_win, true)
vim.api.nvim_win_set_buf(win, buf)
vim.api.nvim_buf_delete(caller, { force = true })
vim.bo[buf].tabstop = saved_tabstop

-- Table placements use display columns; UTF-8 indentation and borders use more bytes.
local remote = "https://example.invalid/table.png"
for _, case in ipairs {
  { 80, png, "!" },
  { 18, remote, "!" },
  { 22, remote, "Failed" },
  { 28, remote, "HTTP 404" },
} do
  local width, url, expected = unpack(case)
  content = build({ "| 中文 | 圖片 |", "| --- | --- |", "| 相鄰內容 | ![圖](" .. url .. ") |" }, {
    max_width = width,
    indent = "　",
    buf_dir = vim.fn.getcwd(),
  })
  p = assert(content.image_placements[1], "fixture has no table image")
  assert(p.cell_cols)
  display.show_image_error(buf, ns, p, url == remote and "HTTP 404" or nil)
  local mark = failure()
  assert(mark[2] == p.line and vim.fn.strdisplaywidth(content.lines[p.line + 1]:sub(1, mark[3])) == p.col)
  assert(vim.trim(mark[4].virt_text[1][1]) == expected)
  assert(#mark[4].virt_text[1][1] <= p.cols, "failure covered a neighboring table cell")
  assert(vim.deep_equal(vim.api.nvim_buf_get_lines(buf, 0, -1, false), content.lines))
end

do
  local cells = build {
    "| First remote picture | Second remote picture |",
    "| --- | --- |",
    "| ![left](" .. remote .. ") | ![right](" .. remote .. ") |",
  }
  local left, right = unpack(cells.image_placements)
  assert(left.line == right.line and left.col < right.col)
  display.show_image_error(buf, ns, left, "HTTP 403")
  local original = failure()
  display.show_image_error(buf, ns, right, "HTTP 404")
  display.show_image_error(buf, ns, left, "HTTP 410")
  local labels = {}
  for _, m in ipairs(vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true, type = "virt_text" })) do
    local text = m[4].virt_text[1]
    if text[2] == "ErrorMsg" then labels[#labels + 1] = text[1]:match "HTTP %d+" end
  end
  assert(vim.deep_equal(labels, { "HTTP 410", "HTTP 404" }), "repainting one table cell changed another overlay")
  -- After a rebuild the same ID can belong to an unrelated highlight at the same byte.
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  vim.api.nvim_buf_set_extmark(buf, ns, original[2], original[3], {
    id = original[1],
    end_col = original[3] + 1,
    hl_group = "ErrorMsg",
  })
  local foreign = vim.api.nvim_buf_set_extmark(buf, ns, original[2], original[3], {
    virt_text = { { "application error", "ErrorMsg" } },
    virt_text_pos = "overlay",
  })
  display.show_image_error(buf, ns, left, "HTTP 403")
  local overlay = vim.api.nvim_buf_get_extmark_by_id(buf, ns, foreign, { details = true })
  assert(overlay[3].virt_text[1][1] == "application error", "a failure replaced the caller's overlay at the same cell")
  local highlight = vim.api.nvim_buf_get_extmark_by_id(buf, ns, original[1], { details = true })
  assert(highlight[3].hl_group == "ErrorMsg" and not highlight[3].virt_text, "a failure replaced a text highlight")
end

-- Cached diagrams reserve blank rows, so the image column may lie beyond EOL.
local cached = image.get_mermaid_cached
image.get_mermaid_cached = function()
  return png
end
content = build { "```mermaid", "graph LR", " A-->B", "```" }
p = content.image_placements[1]
local line = content.lines[p.line + 1]
assert(vim.fn.strdisplaywidth(line) < p.col, "cached fixture must place its image beyond EOL")
tick = vim.api.nvim_buf_get_changedtick(buf)
display.show_image_error(buf, ns, p)
local mark = failure()
local overlay = mark[4].virt_text[1][1]
assert(mark[2] == p.line and vim.fn.strdisplaywidth(line:sub(1, mark[3]) .. overlay:match "^ *") == p.col)
assert(overlay:find("!", 1, true), "tiny cached diagram must show a failure")
assert(vim.api.nvim_buf_get_changedtick(buf) == tick)
image.get_mermaid_cached = cached

-- A real attached UI verifies wrapped screen rows, not just extmark byte ranges.
local child = vim.fn.jobstart(
  { vim.v.progpath, "--embed", "--headless", "-n", "-u", "NONE", "--noplugin", "-i", "NONE" },
  { rpc = true }
)
local function child_lua(code, args)
  return vim.rpcrequest(child, "nvim_exec_lua", code, args or {})
end
local ok, err = pcall(function()
  vim.rpcrequest(child, "nvim_ui_attach", 16, 32, { rgb = true })
  child_lua [[
    package.path = vim.fn.getcwd() .. "/lua/?.lua;" .. vim.fn.getcwd() .. "/lua/?/init.lua;" .. package.path
    require("md-render.text_size").setup {enabled = false}
    local image = require "md-render.image"
    image._set_kitty_supported(true)
    image._test_cell_size = {cell_w = 8, cell_h = 16}
    image.has_mmdc = function() return true end
    image.render_mermaid_async = function(_, callback) callback(nil) end
    vim.bo.tabstop = 8
    vim.api.nvim_ui_send = function() end
    vim.wo.wrap, vim.wo.number, vim.wo.relativenumber = true, false, false
    vim.wo.signcolumn, vim.wo.foldcolumn = "no", "0"
    vim.o.laststatus, vim.o.showtabline = 0, 0
  ]]
  for _, case in ipairs {
    { 8, "  " },
    { 10, "  " },
    { 12, "  " },
    { 14, "  " },
    { 16, "  " },
    { 16, "　" },
    { 18, "│ 日本語 " },
    { 20, "\t", true },
    { 80, "  " },
  } do
    vim.rpcrequest(child, "nvim_ui_try_resize", case[1], 32)
    child_lua(
      [[
      local width, indent, details = ...
      local display = require "md-render.display_utils"
      if _G.failure_state then display.cleanup_images(_G.failure_state) end
      local b = require("md-render.content_builder").ContentBuilder.new()
      local source = {"before", "```mermaid", "graph LR", " A-->B", "```", "after"}
      if details then
        source = {"before", "<details open>", "<summary>M</summary>", "", "```mermaid", "A-->B", "```", "", "</details>", "after"}
      end
      b:render_document(source, {max_width=width, indent=indent})
      local content = b:result()
      local placement = content.image_placements[1]
      _G.failure_progress_row = placement.line + math.floor(placement.rows / 2)
      local ns = vim.api.nvim_create_namespace "failure-screen"
      vim.bo.modifiable = true
      vim.api.nvim_buf_clear_namespace(0, -1, 0, -1)
      display.apply_content_to_buffer(0, ns, content)
      vim.bo.modifiable, vim.bo.modified = false, false
      local buf, tick = vim.api.nvim_get_current_buf(), vim.api.nvim_buf_get_changedtick(0)
      _G.failure_state = display.setup_images(vim.api.nvim_get_current_win(), content, ns)
      assert(vim.wait(2000, function()
        for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, {details=true})) do
          if mark[4].virt_text and mark[4].virt_text[1][2] == "ErrorMsg" then return true end
        end
      end, 5), "missing UI failure overlay")
      assert(vim.api.nvim_buf_get_changedtick(buf) == tick and not vim.bo.modified)
      assert(vim.deep_equal(vim.api.nvim_buf_get_lines(buf, 0, -1, false), content.lines))
    ]],
      case
    )
    vim.rpcrequest(child, "nvim_command", "redraw!")
    local output = child_lua [[
      local lines = {}
      for row = 1, vim.o.lines do
        local cells = {}
        for col = 1, vim.o.columns do cells[#cells+1] = vim.fn.screenstring(row, col) end
        lines[#lines+1] = table.concat(cells)
      end
      local progress = vim.fn.screenpos(vim.api.nvim_get_current_win(), _G.failure_progress_row + 1, 1).row
      return { text = table.concat(lines, "\n"), progress = lines[progress] }
    ]]
    local screen = output.text
    assert(screen:find("failed", 1, true) or screen:find("Failed", 1, true) or screen:find("!", 1, true), screen)
    for _, progress in ipairs { "Ren", "mermaid", "diagram", "..." } do
      assert(not screen:find(progress, 1, true), "wrapped progress remains visible: " .. screen)
    end
    assert(
      output.progress and not output.progress:find("…", 1, true),
      "progress ellipsis remains visible: " .. screen
    )
    if case[3] then
      local prefix = string.rep(" ", vim.fn.strdisplaywidth(case[2])) .. "│ "
      assert(output.progress:sub(1, #prefix) == prefix, "failure moved or hid the details bar: " .. screen)
    end
    assert(screen:find("before", 1, true) and screen:find("after", 1, true), "adjacent content disappeared")
    if case[1] == 80 then assert(screen:find(":checkhealth md-render", 1, true), screen) end
  end
end)
vim.fn.jobstop(child)
assert(ok, err)

-- Grep navigation and layout refreshes keep failures until the preview is left or repurposed.
local root = vim.fn.tempname()
vim.fn.mkdir(root, "p")
local good_url = ("https://example.invalid/picker-ready-%s.png"):format(vim.uv.hrtime())
vim.fn.writefile({
  "![remote](https://example.invalid/picker-failure.png)",
  "",
  "![ready](" .. good_url .. ")",
  "",
  "first",
  "",
  "last",
  "",
  "---",
  "",
  "> - Station | Report",
  ">   --- | ---",
  ">   Harbor | Blue",
}, root .. "/readme.md")
local pending, resets = {}, 0
local finish_download, finish_transmission
image.download_preview_async = download_preview_async
image.set_download_fn(function(url, output, done)
  if url ~= good_url then return false end
  finish_download = function()
    assert(vim.uv.fs_copyfile(png, output))
    done(true)
  end
  return true
end)
vim.system = function(cmd, _, callback)
  assert(cmd[1] == "curl")
  pending[#pending + 1] = function(status)
    callback { code = 22, stdout = status, stderr = "" }
  end
  return { pid = 0 }
end
image.transmit_image_async = function(_, callback)
  finish_transmission = callback
end
_G.Snacks = { picker = { util = {
  path = function(item)
    return item.cwd .. "/" .. item.file
  end,
} } }
win = vim.api.nvim_open_win(
  buf,
  true,
  { relative = "editor", row = 0, col = 0, width = 72, height = 20, style = "minimal" }
)
local preview = { win = { win = win, buf = buf }, state = {} }
function preview:reset()
  resets = resets + 1
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, {})
  vim.api.nvim_buf_clear_namespace(buf, -1, 0, -1)
end
function preview:set_title() end
function preview:minimal() end
local ctx = {
  preview = preview,
  win = win,
  buf = buf,
  item = { cwd = root, file = "readme.md", pos = { 5, 0 } },
  picker = { preview = preview, opts = { previewers = { file = { max_size = 1024 } } } },
}
function ctx.picker:current()
  return ctx.item
end
local render = require("md-render.snacks").preview()
local function show()
  ctx.prev, preview.item = preview.item, ctx.item
  if ctx.item then return render(ctx) end
  preview:reset()
end
local function finish_old_request(index, status)
  local done = false
  image.download_async("https://example.invalid/picker-failure.png", function()
    done = true
  end)
  pending[index](status)
  wait_for(function()
    return done
  end, "old picker request did not finish")
end
local function picker_has_error(reason)
  for _, m in ipairs(vim.api.nvim_buf_get_extmarks(buf, -1, 0, -1, { details = true })) do
    local text = m[4].virt_text
    if text and text[1][2] == "ErrorMsg" and vim.trim(text[1][1]) == "Image failed: " .. reason then return true end
  end
end
show()
wait_for(function()
  return #pending == 1 and finish_download
end, "picker download did not start")
tick = vim.api.nvim_buf_get_changedtick(buf)
pending[1] "404"
wait_for(function()
  return picker_has_error "HTTP 404"
end, "picker failure had no feedback")
assert(vim.api.nvim_buf_get_changedtick(buf) == tick)
finish_download()
wait_for(function()
  return finish_transmission
end, "the picker did not reflow after the other image arrived")
tick = vim.api.nvim_buf_get_changedtick(buf)
finish_transmission(42, 4, 4)
wait_for(function()
  return vim.api.nvim_buf_get_changedtick(buf) > tick
end, "Kitty did not clear the placeholder after the rebuild")
ctx.item = { cwd = root, file = "readme.md", pos = { 7, 0 } }
show()
assert(resets == 1 and #pending == 1, "a different grep hit in the same file retried failed media")
assert(vim.trim(vim.api.nvim_get_current_line()) == "last", "same-file grep used the old layout")
ctx.item.pos = { 11, 0 }
show()
assert(vim.api.nvim_get_current_line():find("Report", 1, true), "same-file grep missed the table header after reflow")
assert(picker_has_error "HTTP 404", "the picker lost the failure after reflow")
for _, width in ipairs { 52, 52, 72 } do
  vim.api.nvim_win_set_width(win, width)
  -- Snacks Preview:refresh also resets at unchanged dimensions.
  preview.item = nil
  preview:reset()
  show()
  wait_for(function()
    return #pending > 1 or picker_has_error "HTTP 404"
  end, "layout refresh lost the failure")
  assert(#pending == 1, "Snacks layout refresh retried the failed download")
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local rule = assert(vim.tbl_filter(function(text)
    return text:find("─", 1, true)
  end, lines)[1])
  assert(vim.fn.strdisplaywidth(rule) == width - 4, "layout refresh reused an old rule width")
end
local layout_resets = resets
finish_transmission = nil
preview:reset()
show()
wait_for(function()
  return #pending == 2 and finish_transmission
end, "external reset did not rebuild media content")
assert(resets == layout_resets + 2 and vim.api.nvim_buf_line_count(buf) > 1)
-- Discard a transmission that finished after the picker scratch was repurposed.
vim.bo[buf].modifiable = true
vim.api.nvim_buf_set_lines(buf, -2, -1, false, { "external edit" })
vim.bo[buf].modifiable = false
tick = vim.api.nvim_buf_get_changedtick(buf)
local discarded_id, delete_image = nil, image.delete_image
image.delete_image = function(id)
  discarded_id = id
end
finish_transmission(43, 4, 4)
image.delete_image = delete_image
assert(discarded_id == 43 and vim.api.nvim_buf_get_changedtick(buf) == tick, "late transmission changed the scratch")
finish_old_request(2, "502")
assert(not picker_has_error "HTTP 502", "late failure painted over the repurposed scratch")
show()
assert(resets == layout_resets + 3, "a delayed transmission hid an external scratch edit")
wait_for(function()
  return #pending == 3
end, "new render of the edited scratch did not retry the request")
vim.fn.writefile({ "![next](https://example.invalid/picker-next.png)" }, root .. "/next.md")
ctx.item = { cwd = root, file = "next.md", pos = { 1, 0 } }
show()
wait_for(function()
  return #pending == 4
end, "next picker item did not start its download")
pending[4] "410"
wait_for(function()
  return picker_has_error "HTTP 410"
end, "next item lost its own error")
finish_old_request(3, "403")
assert(picker_has_error "HTTP 410" and not picker_has_error "HTTP 403", "a late failure changed the next picker item")
local selected = ctx.item
ctx.item = nil
show()
ctx.item = selected
show()
wait_for(function()
  return #pending == 5
end, "returning from an empty result kept the previous failure")
pending[5] "503"
wait_for(function()
  return picker_has_error "HTTP 503"
end, "the new preview lost its own failure")
-- Another writer can take the scratch between a layout reset and the next preview callback.
preview.item = nil
preview:reset()
vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "another preview" })
preview:reset()
show()
wait_for(function()
  return #pending == 6 or picker_has_error "HTTP 503"
end, "the next preview did not render")
assert(#pending == 6, "a layout reset concealed an external scratch write")
pending[6] "504"
wait_for(function()
  return picker_has_error "HTTP 504"
end, "the replacement preview lost its own failure")
vim.api.nvim_win_close(win, true)
vim.fn.delete(assert(image.get_cached(good_url)))
vim.fn.delete(root, "rf")
print "Image failure: reserved rows, narrow diagrams, UTF-8 table cells, unchanged ticks and picker reset/navigation OK"
