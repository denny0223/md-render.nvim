-- MdRenderSplit cursor sync: the source cursor must not be dragged around by
-- the render side's own echo.
--
-- The map between the two buffers is many-to-one wherever the render collapses
-- source lines. A folded `<details>` is the sharpest case: every line of the
-- block renders as the single "▶ summary" line, so mapping that rendered line
-- back picks the block's *first* source line. Feed that back into the source
-- window and a held `j` never leaves the block — it walks a line or two in and
-- gets pulled to the top, over and over.
--
-- Sending the echo back is the part these tests fake, because the real thing is
-- a race: `sync_from_source` writes the render window, the write fires
-- CursorMoved / WinScrolled there, and the 30 ms `_syncing` lock is supposed to
-- swallow them. Under a busy configuration the events arrive after the lock has
-- released — which is why this only ever showed up with a full plugin set and
-- not with a minimal one. `clear_sync_locks()` reproduces exactly that state,
-- deterministically, and both entry points on the render side end up in the
-- same `sync_from_render`.
--
-- Run: nvim --headless -u NONE --noplugin -l tests/split_cursor_sync_test.lua

package.path = vim.fn.getcwd() .. "/lua/?.lua;" .. vim.fn.getcwd() .. "/lua/?/init.lua;" .. package.path

local preview = require "md-render.preview"

local pass_count = 0
local fail_count = 0

local function assert_eq(actual, expected, msg)
  if vim.deep_equal(actual, expected) then
    pass_count = pass_count + 1
  else
    fail_count = fail_count + 1
    print("FAIL: " .. msg)
    print("  expected: " .. vim.inspect(expected))
    print("  actual:   " .. vim.inspect(actual))
  end
end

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

-- ----------------------------------------------------------------------
-- Fixture
-- ----------------------------------------------------------------------

--- A buffer with one collapsed `<details>` block in the middle, padded on
--- both sides so the window has somewhere to scroll.
---
--- Returns the buffer plus the source line numbers of the block, so the
--- assertions can talk about "inside the block" without counting by hand.
---@param before integer filler lines before the block
---@param hidden integer body lines inside it
---@param after integer filler lines after it
---@return integer buf, integer block_start, integer block_end
local function setup_details_buffer(before, hidden, after)
  local lines = { "# Title", "" }
  for i = 1, before do
    table.insert(lines, "before line " .. i)
    table.insert(lines, "")
  end
  local block_start = #lines + 1
  table.insert(lines, "<details>")
  table.insert(lines, "<summary><strong>collapsed block</strong></summary>")
  table.insert(lines, "")
  for i = 1, hidden do
    table.insert(lines, "hidden line " .. i)
    table.insert(lines, "")
  end
  table.insert(lines, "</details>")
  local block_end = #lines
  table.insert(lines, "")
  for i = 1, after do
    table.insert(lines, "after line " .. i)
    table.insert(lines, "")
  end

  local buf = vim.api.nvim_create_buf(false, false)
  vim.bo[buf].filetype = "markdown"
  vim.api.nvim_buf_set_name(buf, "/tmp/md-render-split-cursor-test-" .. buf .. ".md")
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.api.nvim_win_set_buf(0, buf)
  return buf, block_start, block_end
end

local function cleanup(source, render_win)
  if render_win and vim.api.nvim_win_is_valid(render_win) then vim.api.nvim_win_close(render_win, true) end
  if vim.api.nvim_buf_is_valid(source) then pcall(vim.api.nvim_buf_delete, source, { force = true }) end
end

local function find_render_win(source_buf)
  local session = preview._toggle_sessions[source_buf]
  if not session then return nil end
  local wins = vim.fn.win_findbuf(session.buf)
  return wins and wins[1] or nil
end

--- The sync lock releases via `vim.defer_fn`, which never fires in a
--- synchronous headless run. Clearing it by hand is also what makes these
--- tests model the bug: a real echo that outran the 30 ms timer.
local function clear_sync_locks()
  for _, session in pairs(preview._toggle_sessions or {}) do
    session._syncing = false
    if session._sync_unlock_timer then
      pcall(function()
        session._sync_unlock_timer:stop()
      end)
      session._sync_unlock_timer = nil
    end
  end
end

--- Deliver a CursorMoved for the render window as the render window, which
--- is how the echo of our own write arrives.
local function echo_from_render(session, render_win)
  clear_sync_locks()
  vim.api.nvim_win_call(render_win, function()
    vim.api.nvim_exec_autocmds("CursorMoved", { buffer = session.buf })
  end)
end

--- `{ topline, cursor_line }`, read the same way the sync records it:
--- `winsaveview()` reports the stored topline, `line('w0')` recomputes it, and
--- the two disagree until the next redraw — which never comes in a headless
--- run.
local function view_of(win)
  return vim.api.nvim_win_call(win, function()
    local v = vim.fn.winsaveview()
    return { v.topline, v.lnum }
  end)
end

--- Move the source cursor and let the sync run, as a user keystroke would.
---
--- `feedkeys` moves the cursor but fires nothing: a headless `-l` run never
--- gets back to the main loop, which is where Neovim notices the cursor has
--- moved. The event has to be raised by hand, the way the other split tests
--- do it.
local function press_j(source_win)
  vim.api.nvim_set_current_win(source_win)
  vim.api.nvim_feedkeys("j", "nx", false)
  clear_sync_locks()
  vim.cmd "doautocmd CursorMoved"
end

-- ----------------------------------------------------------------------
-- Test 1: the echo must not drag the source cursor to the top of a block
-- ----------------------------------------------------------------------
test("render echo leaves a cursor inside a collapsed <details> alone", function()
  local source, block_start = setup_details_buffer(6, 4, 6)
  local source_win = vim.api.nvim_get_current_win()

  preview.split()
  local session = preview._toggle_sessions[source]
  local render_win = find_render_win(source)
  assert_true(render_win ~= nil, "render window should exist after split")

  -- Four lines into the block: `<details>`, `<summary>`, blank, body.
  local inside = block_start + 3
  vim.api.nvim_set_current_win(source_win)
  vim.api.nvim_win_set_cursor(source_win, { inside, 0 })
  clear_sync_locks()
  vim.cmd "doautocmd CursorMoved"

  -- Precondition: this is a spot the round trip cannot preserve. The whole
  -- block shares one rendered line, and that line maps back to the start of
  -- the run — above the cursor, which is what dragged it backwards.
  local rendered = math.floor(session:source_to_rendered_f(inside) + 0.5)
  local back = math.floor(session:rendered_to_source_f(rendered) + 0.5)
  assert_true(
    back < inside and back >= block_start,
    "fixture precondition: source " .. inside .. " round-trips to " .. back .. ", inside the block and above it"
  )

  echo_from_render(session, render_win)

  assert_eq(vim.api.nvim_win_get_cursor(source_win)[1], inside, "source cursor stays where the user put it")

  cleanup(source, render_win)
end)

-- ----------------------------------------------------------------------
-- Test 2: holding `j` walks out of the block instead of circling in it
-- ----------------------------------------------------------------------
test("held j walks out of a collapsed <details> instead of looping", function()
  local source, block_start, block_end = setup_details_buffer(6, 6, 8)
  local source_win = vim.api.nvim_get_current_win()

  preview.split()
  local session = preview._toggle_sessions[source]
  local render_win = find_render_win(source)

  vim.api.nvim_set_current_win(source_win)
  vim.api.nvim_win_set_cursor(source_win, { block_start - 1, 0 })
  clear_sync_locks()
  vim.cmd "doautocmd CursorMoved"

  local seen = { vim.api.nvim_win_get_cursor(source_win)[1] }
  local presses = block_end - block_start + 4
  for _ = 1, presses do
    press_j(source_win)
    -- Every keystroke's sync writes the render window, and every write comes
    -- back late. This is the loop as recorded: `j`, echo, `j`, echo.
    echo_from_render(session, render_win)
    table.insert(seen, vim.api.nvim_win_get_cursor(source_win)[1])
  end

  local monotonic = true
  for i = 2, #seen do
    if seen[i] ~= seen[i - 1] + 1 then monotonic = false end
  end
  assert_true(monotonic, "every j advances exactly one line, got " .. table.concat(seen, " "))
  assert_true(
    seen[#seen] > block_end,
    "the cursor gets past </details> at " .. block_end .. ", reached " .. seen[#seen]
  )

  cleanup(source, render_win)
end)

-- ----------------------------------------------------------------------
-- Test 3: a source cursor that really is out of sync still gets corrected
-- ----------------------------------------------------------------------
test("render -> source still moves a cursor that is genuinely elsewhere", function()
  local source, block_start = setup_details_buffer(6, 4, 8)
  local source_win = vim.api.nvim_get_current_win()

  preview.split()
  local session = preview._toggle_sessions[source]
  local render_win = find_render_win(source)

  -- Park the source at the top and the render cursor on the block's line:
  -- the two sides disagree, so the sync has real work to do.
  vim.api.nvim_set_current_win(source_win)
  vim.api.nvim_win_set_cursor(source_win, { 1, 0 })
  clear_sync_locks()
  vim.cmd "doautocmd CursorMoved"

  local block_render_line = math.floor(session:source_to_rendered_f(block_start) + 0.5)
  vim.api.nvim_win_set_cursor(render_win, { block_render_line, 0 })
  local expected = math.max(1, math.floor(session:rendered_to_source_f(block_render_line) + 0.5))
  assert_true(expected > 1, "fixture precondition: the mapped source line is not where the cursor already is")

  clear_sync_locks()
  vim.api.nvim_win_call(render_win, function()
    vim.api.nvim_exec_autocmds("CursorMoved", { buffer = session.buf })
  end)

  assert_eq(vim.api.nvim_win_get_cursor(source_win)[1], expected, "source cursor follows the render cursor")

  cleanup(source, render_win)
end)

-- ----------------------------------------------------------------------
-- Test 4: an untouched render window is recognised as our own write
-- ----------------------------------------------------------------------
-- Not just the cursor: the echo used to rewrite the source *view* as well, so
-- the whole thing — topline included — has to survive it.
test("an echo from an untouched render window changes nothing on the source", function()
  local source, block_start = setup_details_buffer(20, 4, 20)
  local source_win = vim.api.nvim_get_current_win()

  preview.split()
  local session = preview._toggle_sessions[source]
  local render_win = find_render_win(source)

  vim.api.nvim_set_current_win(source_win)
  vim.api.nvim_win_set_cursor(source_win, { block_start + 3, 0 })
  clear_sync_locks()
  vim.cmd "doautocmd CursorMoved"

  local before = view_of(source_win)
  assert_true(
    session._synced_views ~= nil and session._synced_views[render_win] ~= nil,
    "the sync records the view it wrote into the render window"
  )
  -- `{ topline, cursor_line, written_at }`; the timestamp is not part of the
  -- view, so compare the two fields that are.
  local record = session._synced_views and session._synced_views[render_win] or {}
  assert_eq({ record[1], record[2] }, view_of(render_win), "and the record matches what the window holds")

  echo_from_render(session, render_win)

  assert_eq(view_of(source_win), before, "source topline and cursor both survive the echo")

  cleanup(source, render_win)
end)

-- ----------------------------------------------------------------------
-- Test 5: the preview is not scrolled back over its own scrolling
-- ----------------------------------------------------------------------
-- Placing the cursor scrolls the render window forward by a line on its own.
-- The next sync derives a topline from the source's range through a rounded
-- map, so it comes out a line behind, and writing it scrolls the window back.
-- Held down, that is the preview shuddering once every couple of keystrokes —
-- 11 such writes in 59 on a `j` sweep through this repo's README.ja.md.
--
-- Faked here by nudging the render window forward the way its own cursor
-- placement would, since a headless run never redraws and so never scrolls a
-- window by itself.
local function setup_tall_md_buffer(count)
  local lines = {}
  for i = 1, count do
    if i % 6 == 1 then
      table.insert(lines, "## section " .. i)
    else
      table.insert(lines, string.rep("word ", 12) .. "(" .. i .. ")")
    end
    table.insert(lines, "")
  end
  local buf = vim.api.nvim_create_buf(false, false)
  vim.bo[buf].filetype = "markdown"
  vim.api.nvim_buf_set_name(buf, "/tmp/md-render-split-jitter-test-" .. buf .. ".md")
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.api.nvim_win_set_buf(0, buf)
  return buf
end

test("a preview that scrolled itself a line ahead is left where it is", function()
  local source = setup_tall_md_buffer(120)
  local source_win = vim.api.nvim_get_current_win()

  preview.split()
  local render_win = find_render_win(source)

  vim.api.nvim_set_current_win(source_win)
  vim.api.nvim_win_set_cursor(source_win, { 80, 0 })
  clear_sync_locks()
  vim.cmd "doautocmd CursorMoved"

  local settled = view_of(render_win)[1]
  assert_true(settled > 1, "precondition: the sync scrolled the preview into the middle of the buffer")

  -- One line forward, cursor untouched: what the render window does to itself.
  vim.api.nvim_win_call(render_win, function()
    vim.fn.winrestview { topline = settled + 1 }
  end)
  clear_sync_locks()
  vim.api.nvim_set_current_win(source_win)
  vim.cmd "doautocmd CursorMoved"

  assert_eq(view_of(render_win)[1], settled + 1, "the sync does not drag the preview back a line")

  cleanup(source, render_win)
end)

-- ...but the tolerance is a line, not a licence to drift.
test("a preview that is really out of position is still scrolled back", function()
  local source = setup_tall_md_buffer(120)
  local source_win = vim.api.nvim_get_current_win()

  preview.split()
  local render_win = find_render_win(source)
  local session = preview._toggle_sessions[source]

  vim.api.nvim_set_current_win(source_win)
  vim.api.nvim_win_set_cursor(source_win, { 80, 0 })
  clear_sync_locks()
  vim.cmd "doautocmd CursorMoved"

  local settled = view_of(render_win)[1]
  local render_lines = vim.api.nvim_buf_line_count(session.buf)
  local far = math.min(settled + 20, render_lines)
  vim.api.nvim_win_call(render_win, function()
    vim.fn.winrestview { topline = far }
  end)
  clear_sync_locks()
  vim.api.nvim_set_current_win(source_win)
  vim.cmd "doautocmd CursorMoved"

  local top = view_of(render_win)[1]
  assert_true(
    math.abs(top - settled) <= 1,
    "the preview is put back where the source says it belongs: " .. settled .. " vs " .. top
  )

  cleanup(source, render_win)
end)

-- ----------------------------------------------------------------------
-- Test 7-9: the cursor sits at the same height on both sides
-- ----------------------------------------------------------------------
-- The two buffers spend screen rows very differently. A source line packed
-- with wiki links wraps over several rows, while the preview shortens each
-- link and fits the same line in one or two. So a source window can show only
-- a handful of buffer lines whose rendered counterpart is much shorter than the
-- preview window. Aligning the visible ranges cannot satisfy both ends then;
-- the bottom clamp used to win, and a heading at the top of the source showed
-- up in the middle of the preview.
--
-- What has to agree is where the cursor is: if it is on the top row of the
-- source, its counterpart is on the top row of the preview.

--- Short list items, a heading, then lines long enough to wrap many times.
---@return integer buf, integer heading_line
local function setup_wrapped_tail_buffer()
  local lines = {}
  for i = 1, 40 do
    table.insert(lines, "- item " .. i)
  end
  table.insert(lines, "")
  table.insert(lines, "## Target heading")
  local heading = #lines
  table.insert(lines, "")
  for i = 1, 12 do
    table.insert(lines, "- **long " .. i .. "** " .. string.rep("[[note-" .. i .. "|alias]] ", 20))
  end
  local buf = vim.api.nvim_create_buf(false, false)
  vim.bo[buf].filetype = "markdown"
  vim.api.nvim_buf_set_name(buf, "/tmp/md-render-split-anchor-test-" .. buf .. ".md")
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.api.nvim_win_set_buf(0, buf)
  return buf, heading
end

--- Screen rows between the top of `win` and the first row of `line`.
local function rows_above(win, line)
  local top = view_of(win)[1]
  if line <= top then return 0 end
  return vim.api.nvim_win_text_height(win, { start_row = top - 1, end_row = line - 2 }).all
end

local function render_line_of(session, pattern)
  for i, l in ipairs(vim.api.nvim_buf_get_lines(session.buf, 0, -1, false)) do
    if l:find(pattern, 1, true) then return i end
  end
end

test("a heading at the top of a wrapped source is at the top of the preview", function()
  local source, heading = setup_wrapped_tail_buffer()
  local source_win = vim.api.nvim_get_current_win()
  vim.wo[source_win].wrap = true

  preview.split { mods = { vertical = true } }
  local session = preview._toggle_sessions[source]
  local render_win = find_render_win(source)

  vim.api.nvim_set_current_win(source_win)
  vim.fn.winrestview { topline = heading, lnum = heading, col = 0 }
  assert_true(
    vim.fn.line "w$" < vim.api.nvim_buf_line_count(source),
    "fixture precondition: the source is not at the end of the file"
  )
  clear_sync_locks()
  vim.cmd "doautocmd CursorMoved"

  local target = session:source_to_rendered(heading)
  assert_eq(target, render_line_of(session, "Target heading"), "the source heading maps to its visible text")
  assert_eq(vim.api.nvim_win_get_cursor(render_win)[1], target, "the preview cursor is on the heading")
  assert_true(
    rows_above(render_win, target) <= 1,
    "the heading is on the top row of the preview, got row " .. rows_above(render_win, target)
  )

  cleanup(source, render_win)
end)

test("a cursor a third of the way down the source is there on the preview too", function()
  local source = setup_tall_md_buffer(120)
  local source_win = vim.api.nvim_get_current_win()

  preview.split { mods = { vertical = true } }
  local session = preview._toggle_sessions[source]
  local render_win = find_render_win(source)

  vim.api.nvim_set_current_win(source_win)
  local height = vim.api.nvim_win_get_height(source_win)
  local cursor = 121
  vim.fn.winrestview { topline = cursor - math.floor(height / 3), lnum = cursor, col = 0 }
  clear_sync_locks()
  vim.cmd "doautocmd CursorMoved"

  local src_frac = rows_above(source_win, cursor) / height
  local render_cursor = vim.api.nvim_win_get_cursor(render_win)[1]
  local dst_frac = rows_above(render_win, render_cursor) / vim.api.nvim_win_get_height(render_win)
  assert_true(
    math.abs(src_frac - dst_frac) <= 2 / height,
    ("the cursor is at the same height: source %.2f, preview %.2f"):format(src_frac, dst_frac)
  )
  assert_eq(render_cursor, render_line_of(session, "section 61"), "the preview cursor lands on the heading text")

  cleanup(source, render_win)
end)

test("a render cursor at the top puts a wrapped source line at the top", function()
  local source, heading = setup_wrapped_tail_buffer()
  local source_win = vim.api.nvim_get_current_win()
  vim.wo[source_win].wrap = true

  preview.split { mods = { vertical = true } }
  local session = preview._toggle_sessions[source]
  local render_win = find_render_win(source)

  -- The second long item, on the top row of the preview.
  local target = render_line_of(session, "long 2")
  vim.api.nvim_set_current_win(render_win)
  vim.fn.winrestview { topline = target, lnum = target, col = 0 }
  clear_sync_locks()
  vim.cmd "doautocmd CursorMoved"

  local src_cursor = vim.api.nvim_win_get_cursor(source_win)[1]
  assert_eq(src_cursor, heading + 3, "the source cursor is on the second long item")
  assert_true(
    rows_above(source_win, src_cursor) <= 1,
    "the item is on the top row of the source, got row " .. rows_above(source_win, src_cursor)
  )

  cleanup(source, render_win)
end)

test("the split opens with the cursor at the same height as in the source", function()
  local source, heading = setup_wrapped_tail_buffer()
  local source_win = vim.api.nvim_get_current_win()
  vim.wo[source_win].wrap = true
  vim.fn.winrestview { topline = heading, lnum = heading, col = 0 }

  preview.split { mods = { vertical = true } }
  local session = preview._toggle_sessions[source]
  local render_win = find_render_win(source)

  local target = session:source_to_rendered(heading)
  assert_true(
    rows_above(render_win, target) <= 1,
    "the heading is on the top row of the new preview, got row " .. rows_above(render_win, target)
  )

  cleanup(source, render_win)
end)

local function open_split(lines)
  local source = vim.api.nvim_create_buf(false, false)
  vim.bo[source].filetype = "markdown"
  vim.api.nvim_buf_set_lines(source, 0, -1, false, lines)
  local source_win = vim.api.nvim_get_current_win()
  vim.api.nvim_win_set_buf(source_win, source)
  preview.split { max_width = 28, mods = { vertical = true } }
  local render_win = find_render_win(source)
  vim.api.nvim_set_current_win(render_win)
  return source, source_win, render_win, preview._toggle_sessions[source]
end

test("a definition moved to the footer leaves source navigation on the requested row", function()
  local source, source_win, render_win, session = open_split {
    "# Inspection",
    "",
    "Measurement [^t].",
    "",
    "[^t]: Monday night shift.",
    "",
    "## Route Plan",
    "",
    "> Location | Duty",
    "> --- | ---",
    "> Taipei | Ready",
    "",
    "Closing text.",
  }
  for _, hit in ipairs { { 9, "Location" }, { 11, "Taipei" }, { 5, "Monday" }, { 13, "Closing" } } do
    local row = assert(render_line_of(session, hit[2]))
    assert_eq(session:source_to_rendered(hit[1]), row, "source row for " .. hit[2])
    vim.api.nvim_win_set_cursor(source_win, { hit[1], 0 })
    session._sync_from_source(source_win)
    assert_eq(vim.api.nvim_win_get_cursor(render_win)[1], row, "split selects " .. hit[2])
  end
  cleanup(source, render_win)
end)

test("wrapped footnotes still point to their definitions and earlier HTML stays interpolated", function()
  local source, source_win, render_win, session = open_split {
    "Read [^first] and [^second].",
    "",
    "[^first]: Monday spare parts must go aboard before the last evening TAIL.",
    "",
    "<table>",
    "<tr><th>Desk</th></tr>",
    "<tr><td>Quay</td></tr>",
    "</table>",
    "",
    "[^second]: Tuesday.",
    "",
    "Closing.",
  }
  local tail = assert(render_line_of(session, "TAIL"))
  local first = assert(render_line_of(session, "Monday"))
  assert_true(tail > first, "the first definition has multiple rendered fragments")
  vim.api.nvim_win_set_cursor(render_win, { tail, 0 })
  echo_from_render(session, render_win)
  assert_eq(vim.api.nvim_win_get_cursor(source_win)[1], 3, "the last fragment belongs to the first definition")
  local html = assert(render_line_of(session, "Quay"))
  vim.api.nvim_win_set_cursor(render_win, { html, 0 })
  echo_from_render(session, render_win)
  local interpolated = math.floor(session:rendered_to_source_f(html) + 0.5)
  assert_true(interpolated > 5 and interpolated <= 8, "the HTML table retains its interior source positions")
  assert_eq(vim.api.nvim_win_get_cursor(source_win)[1], interpolated, "the HTML row follows interpolation")
  cleanup(source, render_win)
end)

test("a Setext title shares a display row but each word retains its physical source", function()
  local source, source_win, render_win, session =
    open_split { "Intro.", "", "[route]: contacts.md", "    2. Ledger", "Shift board", "---", "", "Tail." }
  local title = assert(render_line_of(session, "Ledger"))
  for _, hit in ipairs { { 4, "Ledger" }, { 5, "Shift" } } do
    assert_eq(session:source_to_rendered(hit[1]), title, "source selects the visible title for " .. hit[2])
    vim.api.nvim_win_set_cursor(source_win, { hit[1], 0 })
    session._sync_from_source(source_win)
    assert_eq(
      session:rendered_to_source(unpack(vim.api.nvim_win_get_cursor(render_win))),
      hit[1],
      "the initial title cursor can return to " .. hit[2]
    )
  end
  for _, hit in ipairs { { 4, "Ledger" }, { 5, "Shift" } } do
    local col = session.content.lines[title]:find(hit[2], 1, true) - 1
    vim.api.nvim_win_set_cursor(render_win, { title, col })
    echo_from_render(session, render_win)
    assert_eq(vim.api.nvim_win_get_cursor(source_win)[1], hit[1], "cursor inside " .. hit[2])
  end
  vim.api.nvim_win_set_cursor(render_win, { title, session.content.lines[title]:find("Ledger", 1, true) - 1 })
  vim.cmd.close()
  assert_eq(vim.api.nvim_win_get_cursor(0)[1], 4, "closing immediately returns to the selected word")
  cleanup(source)
end)

test("source navigation chooses a shared table header and preserves its active fragment", function()
  local source, source_win, render_win, session = open_split {
    "Dispatch",
    "",
    "> - Route north south east west TAIL | Lead",
    ">   --- | ---",
    ">   Banyan | Wren",
  }
  local first, tail = assert(render_line_of(session, "Route")), assert(render_line_of(session, "TAIL"))
  assert_true(tail > first, "the header wraps to another row")
  local marker = first - 1
  assert_eq(session.content.source_line_map[marker], 3, "the marker shares the header source")
  assert_eq(session:source_to_rendered(3), first, "opening the preview targets the header")
  vim.api.nvim_win_set_cursor(source_win, { 3, 0 })
  vim.api.nvim_win_set_cursor(render_win, { marker, 0 })
  session._sync_from_source(source_win)
  assert_eq(vim.api.nvim_win_get_cursor(render_win)[1], first, "source sync moves off the marker")
  local position = { tail, session.content.lines[tail]:find("TAIL", 1, true) - 1 }
  vim.api.nvim_win_set_cursor(render_win, position)
  session._sync_from_source(source_win)
  assert_eq(vim.api.nvim_win_get_cursor(render_win), position, "source sync keeps the reader's header fragment")
  cleanup(source, render_win)
end)

test("both split cursors stay on the physical row of a wrapped pipe-table cell", function()
  local source, source_win, render_win, session = open_split {
    "# Handoff",
    "",
    "> 資產負責團隊 | 值班主管狀態 | 文件",
    "> --- | --- | ---",
    "> A|B|[夜班備援交接聯絡表尾](phones.md#night)",
    "> C|D|第二筆",
  }
  local tail = render_line_of(session, "尾")
  vim.api.nvim_win_set_cursor(render_win, { tail, 0 })
  echo_from_render(session, render_win)
  assert_eq(vim.api.nvim_win_get_cursor(source_win)[1], 5, "the last cell fragment belongs to record A")
  local marks = vim.api.nvim_buf_get_extmarks(source, vim.api.nvim_create_namespace "md_render_shadow", 0, -1, {})
  assert_eq(marks[1] and marks[1][2] + 1, 5, "the shadow highlights the same record")

  -- A fresh source sync must also recognize the last fragment as part of A.
  vim.api.nvim_win_set_cursor(source_win, { 5, 0 })
  session._sync_from_source(source_win)
  assert_eq(vim.api.nvim_win_get_cursor(render_win)[1], tail, "the preview stays on the same fragment")

  -- A search followed immediately by :q may leave no time for CursorMoved.
  vim.api.nvim_win_set_cursor(source_win, { 6, 0 })
  session._sync_from_source(source_win)
  vim.api.nvim_win_set_cursor(render_win, { tail, 0 })
  vim.cmd.close()
  assert_eq(vim.api.nvim_win_get_cursor(0)[1], 5, "closing the split leaves the source on A")
  cleanup(source)
end)

test("a converted HTML table keeps its source interpolation when a footnote moves to the footer", function()
  local lines = {
    "# Handoff",
    "",
    "<!-- no definition -->",
    "",
    "<table>",
    "<tr><th>Team</th><th>Contact</th></tr>",
    "<tr><td>A</td><td>Primary</td></tr>",
    '<tr><td>B</td><td><a href="notes.md">Reserve</a></td></tr>',
    "</table>",
    "",
    "After",
  }
  local source, source_win, render_win, session = open_split(lines)
  local line = render_line_of(session, "Reserve")
  assert_true(session.content.table_lines[line - 1], "Reserve is displayed in a table")
  local interpolated = math.floor(session:rendered_to_source_f(line) + 0.5)
  assert_true(interpolated > session:rendered_to_source(line), "HTML rows share the opening tag's source")
  local col = session.content.lines[line]:find("Reserve", 1, true) - 1
  vim.api.nvim_win_set_cursor(render_win, { line, col })
  assert_eq(require("md-render.links").at(session.buf, session.ns, line - 1, col), "notes.md", "Reserve is a link")
  echo_from_render(session, render_win)
  assert_eq(vim.api.nvim_win_get_cursor(source_win)[1], interpolated, "the source cursor advances inside the HTML")
  local projection = {}
  for src = 5, 9 do
    projection[src] = session:source_to_rendered_f(src)
  end
  cleanup(source, render_win)

  lines[3] = "[^shift]: Monday."
  local with_note, _, note_win, note_session = open_split(lines)
  for src = 5, 9 do
    assert_eq(note_session:source_to_rendered_f(src), projection[src], "the HTML projection is stable at " .. src)
  end
  cleanup(with_note, note_win)
end)

test("a joined link keeps each label byte on its physical source line in a split", function()
  local source, source_win, render_win, session = open_split {
    "# Handoff",
    "",
    "> [Bin](#end) [NORTH",
    "> WEST brass anchor parts replacement TAIL](#end) ready.",
    "",
    "## End",
  }
  local function read(word)
    assert(vim.fn.search(word, "cw") > 0, word)
    echo_from_render(session, render_win)
    return vim.api.nvim_win_get_cursor(render_win)
  end
  local function source_line()
    return vim.api.nvim_win_get_cursor(source_win)[1]
  end
  local function shadow_line()
    local ns = vim.api.nvim_create_namespace "md_render_shadow"
    local marks = vim.api.nvim_buf_get_extmarks(source, ns, 0, -1, {})
    return marks[1] and marks[1][2] + 1
  end

  vim.api.nvim_win_set_cursor(source_win, { 3, 0 })
  session._sync_from_source(source_win)
  local first = read "NORTH"
  assert_eq(source_line(), 3, "first label word belongs to the opening line")
  local second = read "WEST"
  assert_eq(second[1], first[1], "both source lines share this rendered row")
  assert_eq(source_line(), 4, "moving horizontally follows the word on the second line")
  assert_eq(shadow_line(), 4, "source shadow follows the same word")
  session._sync_from_source(source_win)
  assert_eq(vim.api.nvim_win_get_cursor(render_win), second, "source sync keeps the byte already on this line")
  read "Bin"
  assert_eq(source_line(), 3, "the other link on this row keeps its own source")
  local tail = read "TAIL"
  assert_true(tail[1] > second[1], "the label wraps")
  assert_eq(source_line(), 4, "the final wrapped label fragment belongs to the second source line")
  local plain = read "ready"
  local interpolated = math.floor(session:rendered_to_source_f(plain[1]) + 0.5)
  assert_true(interpolated ~= 4, "ordinary text and the label have different mappings on this row")
  assert_eq(source_line(), interpolated, "text after the link keeps interpolated scrolling")

  vim.api.nvim_win_set_cursor(source_win, { 3, 0 })
  session._sync_from_source(source_win)
  vim.api.nvim_win_set_cursor(render_win, second)
  vim.cmd.close()
  assert_eq(source_line(), 4, "closing before CursorMoved still returns to the active label byte")
  cleanup(source)
end)

test("rapid render motions keep the last physical source line while echoes preserve editor columns", function()
  local source, source_win, render_win, session = open_split {
    "| Radio | Item |",
    "| --- | --- |",
    "| North | A |",
    "| South | B |",
    "",
    "Read [first](#end)",
    "or [second](#end).",
    "",
    "# End",
  }
  local function read(word)
    assert(vim.fn.search(word, "cw") > 0, word)
    vim.api.nvim_exec_autocmds("CursorMoved", { buffer = session.buf })
    return vim.api.nvim_win_get_cursor(source_win)[1]
  end

  vim.api.nvim_set_current_win(source_win)
  vim.api.nvim_win_set_cursor(source_win, { 3, 4 })
  clear_sync_locks()
  vim.api.nvim_exec_autocmds("CursorMoved", { buffer = source })
  assert_true(session._syncing, "source sync still holds its lock")
  vim.api.nvim_set_current_win(render_win)
  vim.api.nvim_exec_autocmds("CursorMoved", { buffer = session.buf })
  assert_eq(vim.api.nvim_win_get_cursor(source_win), { 3, 4 }, "the renderer's own write preserves the editor column")

  assert_eq(read "South", 4, "a new table record inside the lock moves the source")
  assert_eq(read "North", 3, "returning to a previously written record is another reader motion")
  assert_eq(read "first", 6, "the first label on a joined row owns its source")
  assert_eq(read "second", 7, "moving to the next label on the same row keeps the final source")
  vim.api.nvim_set_current_win(source_win)
  assert_eq(vim.api.nvim_win_get_cursor(0)[1], 7, "returning to the editor starts on that final label")
  vim.api.nvim_win_set_cursor(source_win, { 9, 2 })
  assert(
    vim.wait(250, function()
      return not session._syncing
    end),
    "split sync unlocks"
  )
  assert_eq(vim.api.nvim_win_get_cursor(source_win), { 9, 2 }, "the unlock preserves the user's new editor position")
  cleanup(source, render_win)
end)

print(string.format("split_cursor_sync_test: %d passed, %d failed", pass_count, fail_count))
if fail_count > 0 then os.exit(1) end
