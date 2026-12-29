-- Test scaled heading placements (Kitty text sizing protocol, OSC 66)
-- Run: nvim --headless -u NONE --noplugin -l tests/text_size_test.lua

package.path = vim.fn.getcwd() .. "/lua/?.lua;" .. vim.fn.getcwd() .. "/lua/?/init.lua;" .. package.path

local ContentBuilder = require("md-render.content_builder").ContentBuilder
local text_size = require "md-render.text_size"
text_size.setup { backend = "native" }
local markdown = require "md-render.markdown"
vim.o.termguicolors = true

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

local function assert_eq(actual, expected, msg)
  if actual == expected then
    pass_count = pass_count + 1
  else
    fail_count = fail_count + 1
    print(string.format("FAIL: %s\n  expected: %s\n  actual:   %s", msg, vim.inspect(expected), vim.inspect(actual)))
  end
end

-- The real probe talks to the terminal, which is not available headless.
local real_supports = text_size.supports
local function with_support(supported, fn)
  text_size.supports = function()
    return supported
  end
  local ok, err = pcall(fn)
  text_size.supports = real_supports
  if not ok then error(err) end
end

local function render(lines, opts)
  local b = ContentBuilder.new()
  b:render_document(lines, opts or { max_width = 80, indent = "  " })
  return b:result()
end

-- ---------------------------------------------------------------------------
-- Gating
-- ---------------------------------------------------------------------------

-- Test 0: changing the renderer does not disable headings.
do
  assert_eq(text_size.config().enabled, true, "enabled by default")
end

-- Test 1: turning it off leaves no placements and no reserved rows
do
  text_size.setup { enabled = false }
  with_support(true, function()
    local out = render { "# Heading", "", "Body." }
    assert_eq(#out.text_placements, 0, "disabled: no text placements")
    assert_eq(out.lines[3], "  Body.", "disabled: body follows the separator without a reserved row")
  end)
end

-- Test 2: an unsupporting terminal must not reserve rows either, or every
-- heading would be followed by a stray blank line
do
  text_size.setup { enabled = true }
  with_support(false, function()
    local out = render { "# Heading", "", "Body." }
    assert_eq(#out.text_placements, 0, "unsupported terminal: no text placements")
    assert_eq(out.lines[3], "  Body.", "unsupported terminal: body follows the separator")
  end)
end

-- Test 3: every level scales, on a ladder that only ever descends. `s` stays
-- at 2 throughout so that no level reserves more than one extra row.
do
  text_size.setup { enabled = true }
  with_support(true, function()
    local prev
    for level = 1, 6 do
      local spec = text_size.spec_for(level)
      assert_true(spec ~= nil, "level " .. level .. " scales")
      if spec then
        assert_eq(spec.s, 2, "level " .. level .. " reserves exactly one extra row")
        assert_true(spec.ratio > 1, "level " .. level .. " is larger than plain text")
        if prev then assert_true(spec.ratio < prev, "level " .. level .. " is smaller than level " .. (level - 1)) end
        prev = spec.ratio
      end
    end
    assert_eq(text_size.spec_for(7), nil, "there is no level 7")
  end)
  text_size.setup { enabled = false }
end

-- Test 3b: the protocol bounds every value we send. `d` is capped at 15 and
-- `w` at 7, and exceeding either makes Kitty reject or mis-size the run.
do
  text_size.setup { enabled = true }
  with_support(true, function()
    for level = 1, 6 do
      local spec = text_size.spec_for(level)
      assert_true(spec.s >= 1 and spec.s <= 7, "level " .. level .. ": s within 1..7")
      if spec.n then
        assert_true(spec.d <= 15, "level " .. level .. ": d within the protocol's limit")
        assert_true(spec.n < spec.d, "level " .. level .. ": n < d")
        local runs = text_size.split_run(string.rep("x", 200), spec)
        for _, run in ipairs(runs) do
          assert_true(run.w >= 1 and run.w <= 7, "level " .. level .. ": w within 1..7")
        end
      end
    end
  end)
  text_size.setup { enabled = false }
end

-- Test 3c: a run's advertised width matches what it actually draws. The
-- terminal is told `w` cells per run, so the painted width is the sum of
-- those, not `strwidth(text) * ratio` — which is what the fit check relies on.
do
  text_size.setup { enabled = true }
  with_support(true, function()
    for level = 1, 6 do
      local spec = text_size.spec_for(level)
      for _, text in ipairs {
        "The quick brown fox jumps over the lazy dog",
        "あいうえおかきくけこさしすせそ",
      } do
        local runs, width = text_size.split_run(text, spec)
        local sum, joined = 0, {}
        for _, run in ipairs(runs) do
          sum = sum + (run.w > 0 and run.w * spec.s or vim.api.nvim_strwidth(run.text) * spec.s)
          table.insert(joined, run.text)
        end
        assert_eq(width, sum, "level " .. level .. ": reported width is the sum of the runs")
        assert_eq(table.concat(joined), text, "level " .. level .. ": splitting loses no text")
        -- Rounding `w` up can only ever add cells, and never more than one
        -- `s`-block's worth in total (see `heading_scale_plan`).
        local exact = vim.api.nvim_strwidth(text) * spec.ratio
        assert_true(width >= exact - 0.001, "level " .. level .. ": never narrower than the exact size")
        assert_true(width < exact + spec.s, "level " .. level .. ": no more than one block of slack")
      end
    end
  end)
  text_size.setup { enabled = false }
end

-- ---------------------------------------------------------------------------
-- Placements
-- ---------------------------------------------------------------------------

-- Test 4: a scaled heading reserves one row and registers one placement
do
  text_size.setup { enabled = true }
  with_support(true, function()
    local out = render { "# Heading", "", "Body." }
    assert_eq(#out.text_placements, 1, "one placement for one heading")
    local p = out.text_placements[1]
    assert_eq(p.line, 0, "placement anchored to the heading line")
    assert_eq(p.scale, 2, "placement scale")
    assert_eq(p.num, nil, "h1 needs no fractional scale")
    assert_eq(#p.runs, 1, "h1 goes out as a single run")
    assert_eq(p.runs[1].w, 0, "h1 lets the terminal work out the width")
    assert_eq(p.width, vim.api.nvim_strwidth(p.text) * 2, "h1 covers twice its plain width")
    assert_eq(p.hl, "MdRenderH1", "placement highlight group")
    assert_eq(out.lines[2], "", "one blank row reserved for the taller glyphs")
    assert_eq(out.lines[4], "  Body.", "body follows the reserved row and separator")
  end)
  text_size.setup { enabled = false }
end

-- Test 5: the reading experiment removes the icon from both text layers.
do
  text_size.setup { enabled = true }
  with_support(true, function()
    local out = render { "## Heading" }
    local p = out.text_placements[1]
    assert_eq(p.text, "Heading", "icon is not part of the scaled text")
    local icon = markdown.heading_icon(2)
    assert_true(not p.text:find(icon, 1, true), "icon glyph absent from the payload")
    local line = out.lines[p.line + 1]
    assert_true(line:find(icon, 1, true) == nil, "icon is absent from the buffer line")
    assert_eq(line:sub(p.col + 1, p.col + #p.text), p.text, "placement col points at the text")
  end)
  text_size.setup { enabled = false }
end

-- Test 6: a heading too wide to double gets wrapped, one placement per line,
-- and each scaled line fits within max_width
do
  text_size.setup { enabled = true }
  with_support(true, function()
    local max_width = 60
    local out = render({ "## " .. string.rep("word ", 20) }, { max_width = max_width, indent = "  " })
    assert_true(#out.text_placements > 1, "long heading wraps into several scaled blocks")
    for _, p in ipairs(out.text_placements) do
      local scaled = p.col + p.width
      assert_true(scaled <= max_width, string.format("scaled block fits (%d <= %d)", scaled, max_width))
      local line = out.lines[p.line + 1]
      assert_eq(line:sub(p.col + 1, p.col + #p.text), p.text, "wrapped placement anchored correctly")
      assert_eq(out.lines[p.line + 2], "", "each wrapped line reserves its own row")
    end
  end)
  text_size.setup { enabled = false }
end

-- Details insert a multibyte prefix after heading layout. Text anchors must
-- still point into the final buffer, including wrapped lines.
do
  text_size.setup { enabled = true }
  with_support(true, function()
    for level = 1, 6 do
      local lines = {
        "# Before",
        "<details open>",
        "<summary>Study</summary>",
        "",
        string.rep("#", level) .. " [共同研究](https://example.com/study)",
        string.rep("#", level) .. " " .. string.rep("文字 ", 20),
        "",
        "</details>",
        "",
        "# After",
      }
      local opts = { max_width = 42, indent = "    " }
      local out = render(lines, opts)
      assert_true(#out.text_placements > 4, "details heading wraps at level " .. level)
      for _, p in ipairs(out.text_placements) do
        local line = out.lines[p.line + 1]
        assert_eq(line:sub(p.col + 1, p.col + #p.text), p.text, "details text anchor matches the final buffer")
        assert_eq(p.icon, nil, "details heading has no level icon")
        if p.text == "Before" or p.text == "After" then
          assert_eq(p.col, #opts.indent, "details prefix does not move headings outside the block")
        end
      end
      assert_eq(#out.link_metadata, 1, "details heading retains its link")
      local link = out.link_metadata[1]
      assert_eq(
        out.lines[link.line + 1]:sub(link.col_start + 1, link.col_end),
        "共同研究",
        "link span stays aligned"
      )
      opts.fold_state = { [2] = true }
      assert_eq(#render(lines, opts).text_placements, 2, "closed details leave only the outside headings")
    end
  end)
  text_size.setup { enabled = false }
end

-- Test 7: a window too narrow to wrap sensibly leaves the heading plain
do
  text_size.setup { enabled = true }
  with_support(true, function()
    local out = render({ "# Heading" }, { max_width = 16, indent = "  " })
    assert_eq(#out.text_placements, 0, "no scaling when the halved width is too narrow")
    assert_eq(#out.lines, 2, "only the heading and its separator remain")
  end)
  text_size.setup { enabled = false }
end

-- Test 8: rich headings retain link bytes while scaling and wrapping.
do
  text_size.setup { enabled = true }
  with_support(true, function()
    local out = render({
      "# See [alpha](https://example.com/a) then [bravo](https://example.com/b) and more words here",
    }, { max_width = 60, indent = "  " })
    assert_true(#out.text_placements > 0, "linked headings retain native scaling")
    assert_true(#out.link_metadata >= 2, "both links survive")
    for _, p in ipairs(out.text_placements) do
      assert_eq(out.lines[p.line + 2], "", "rich headings reserve their scaled height")
      assert_true(p.width <= 58, "wrapped styled runs fit the window")
    end
    for _, l in ipairs(out.link_metadata) do
      local line = out.lines[l.line + 1] or ""
      assert_eq(line:sub(l.col_start + 1, l.col_end), l.url:sub(-1) == "a" and "alpha" or "bravo", "link byte range")
    end
  end)
  text_size.setup { enabled = false }
end

-- Test 9: a deeper heading scales too, and carries the fractional metadata
do
  text_size.setup { enabled = true }
  with_support(true, function()
    local out = render({ "#### Fourth Level" }, { max_width = 80, indent = "  " })
    assert_eq(#out.text_placements, 1, "h4 registers a placement")
    local p = out.text_placements[1]
    assert_eq(p.text, "Fourth Level", "icon stays out of the h4 payload")
    assert_eq(p.hl, "MdRenderH4", "h4 uses its own highlight group")
    assert_eq(p.num, 7, "h4 numerator")
    assert_eq(p.den, 10, "h4 denominator")
    assert_true(#p.runs >= 2, "h4 splits into several runs")
    assert_eq(out.lines[2], "", "h4 still reserves exactly one row")
  end)
  text_size.setup { enabled = false }
end

-- Test 10: a two-cell CJK character never straddles a run boundary, which
-- would leave the run a fraction of a cell wide and shift the rest of the
-- heading. Chunk sizes are even for exactly this reason.
do
  text_size.setup { enabled = true }
  with_support(true, function()
    for level = 2, 6 do
      local spec = text_size.spec_for(level)
      local runs = text_size.split_run(string.rep("あ", 40), spec)
      for i, run in ipairs(runs) do
        local w = vim.api.nvim_strwidth(run.text)
        assert_eq(w % 2, 0, string.format("level %d run %d ends on a whole CJK character", level, i))
        -- Only the trailing run is allowed to round its width up: it holds
        -- whatever is left over, which need not be a whole chunk.
        if i < #runs then
          assert_eq(run.w, w * spec.n / spec.d, string.format("level %d run %d asks for an exact width", level, i))
        end
      end
    end
  end)
  text_size.setup { enabled = false }
end

-- Test 11: rounding slack is pushed onto a word boundary. `w` is rounded up
-- because Kitty drops characters that do not fit, and the leftover cells paint
-- as background — a gap in mid-word if the run ends there, an unremarkably
-- wider space if it ends after one.
do
  text_size.setup { enabled = true }
  with_support(true, function()
    for level = 2, 6 do
      local spec = text_size.spec_for(level)
      -- CJK words separated by spaces: the chunk boundary lands mid-word
      -- unless the split goes looking for the space.
      local runs = text_size.split_run("あいうえお かきくけこ さしすせそ たちつてと", spec)
      for i, run in ipairs(runs) do
        local cw = vim.api.nvim_strwidth(run.text)
        local exact = (cw * spec.n) % spec.d == 0
        local at_word_end = run.text:sub(-1) == " "
        if i < #runs then
          assert_true(exact or at_word_end, string.format("level %d run %d hides its slack (%q)", level, i, run.text))
        end
      end
    end
  end)
  text_size.setup { enabled = false }
end

-- Test 12: hiding the slack costs cells, so a caller that cannot spare them
-- gets the compact split back instead.
do
  text_size.setup { enabled = true }
  with_support(true, function()
    local spec = text_size.spec_for(2)
    -- Short words: cutting after every one of them wastes more on rounding
    -- than filling each run to the chunk would.
    local text = "あい うえ おか きく けこ さし すせ"
    local _, pretty = text_size.split_run(text, spec)
    local compact_runs, compact = text_size.split_run(text, spec, pretty - 1)
    assert_true(compact < pretty, "the compact split is narrower than the pretty one")
    local joined = {}
    for _, run in ipairs(compact_runs) do
      table.insert(joined, run.text)
    end
    assert_eq(table.concat(joined), text, "the compact split loses no text either")
    local _, unchanged = text_size.split_run(text, spec, pretty)
    assert_eq(unchanged, pretty, "a budget that fits keeps the pretty split")
  end)
  text_size.setup { enabled = false }
end

-- Test 13: a caller that will never paint the runs (a picker previewer) opts
-- out at build time, so it does not get rows reserved for text nobody draws.
do
  text_size.setup { enabled = true }
  with_support(true, function()
    local out = render({ "# Heading", "", "Body." }, { max_width = 80, indent = "  ", text_scale = false })
    assert_eq(#out.text_placements, 0, "text_scale = false: no placements")
    assert_eq(out.lines[3], "  Body.", "text_scale = false: body follows the separator")
  end)
  text_size.setup { enabled = false }
end

-- Test 14: a full-screen repaint by another module is a hand-off, not a loss.
-- Kitty graphics placements and these OSC 66 runs both live outside Neovim's
-- grid and are both destroyed by a repaint neither module can observe, so
-- whoever repaints announces it and the other puts itself back.
do
  local display_utils = require "md-render.display_utils"
  text_size.setup { enabled = true }
  with_support(true, function()
    local out = render { "# Heading", "", "Body." }
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, out.lines)
    local win = vim.api.nvim_get_current_win()
    local prev_buf = vim.api.nvim_win_get_buf(win)
    vim.api.nvim_win_set_buf(win, buf)

    local painted = 0
    local real_paint = text_size.paint
    text_size.paint = function()
      painted = painted + 1
    end

    local state = text_size.attach(win, out)
    assert_true(state ~= nil, "attaches when there are placements")
    -- Repaints nobody announces still happen (other plugins, the terminal
    -- shifting cells on a mouse scroll), so the runs are re-asserted on a tick.
    assert_true(state.keepalive_timer ~= nil, "a keep-alive tick is running")

    painted = 0
    display_utils.announce_repaint "image"
    assert_eq(painted, 1, "an image repaint makes the scaled text repaint")

    painted = 0
    display_utils.announce_repaint "text_size"
    assert_eq(painted, 0, "our own repaint does not bounce back at us")

    text_size.paint = real_paint
    text_size.detach(state)
    assert_eq(state.keepalive_timer, nil, "detaching stops the keep-alive tick")
    vim.api.nvim_win_set_buf(win, prev_buf)
    vim.api.nvim_buf_delete(buf, { force = true })
  end)
  text_size.setup { enabled = false }
end

-- Test 15: a scroll destroys the runs in the same frame it happens, long
-- before any debounce could fire, so they are written again on the event
-- itself. Waiting left the headings plain-size for a measured 50 ms per wheel
-- notch, which is what the pulsing while scrolling was.
do
  text_size.setup { enabled = true }
  with_support(true, function()
    local out = render { "# Heading", "", "Body." }
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, out.lines)
    local win = vim.api.nvim_get_current_win()
    local prev_buf = vim.api.nvim_win_get_buf(win)
    vim.api.nvim_win_set_buf(win, buf)

    local writes = {}
    local real_send = vim.api.nvim_ui_send
    vim.api.nvim_ui_send = function(s)
      table.insert(writes, s)
    end

    local state = text_size.attach(win, out)
    assert_true(state ~= nil, "attaches when there are placements")

    -- Let the paint scheduled by attach() land, so what follows is only the
    -- scroll's doing.
    vim.wait(200, function()
      return #writes > 0
    end, 5)

    local before = #writes
    text_size._stats.invalidations = 0
    vim.api.nvim_exec_autocmds("WinScrolled", { modeline = false })
    -- Deliberately shorter than SETTLED_MS: the point is that the runs are
    -- back before the debounced paint has even been considered.
    vim.wait(60, function()
      return #writes > before
    end, 5)

    assert_true(#writes > before, "a scroll rewrites the runs without waiting for the debounce")
    assert_true(
      writes[#writes] ~= nil and writes[#writes]:find("\27]66;", 1, true) ~= nil,
      "and what it writes is the OSC 66 runs"
    )
    assert_eq(text_size._stats.invalidations, 0, "the immediate rewrite costs no full-screen repaint")

    -- Finish the scroll cleanup before checking cursor-only movement.
    text_size.paint(state)
    local invalidations = text_size._stats.invalidations
    vim.api.nvim_exec_autocmds("CursorMoved", { modeline = false })
    local finished = false
    vim.schedule(function()
      finished = true
    end)
    assert_true(
      vim.wait(1000, function()
        return finished
      end),
      "cursor feedback completes after the TUI flush"
    )
    assert_eq(text_size._stats.invalidations, invalidations, "unchanged cursor feedback needs no forced repaint")

    vim.api.nvim_ui_send = real_send
    text_size.detach(state)
    vim.api.nvim_win_set_buf(win, prev_buf)
    vim.api.nvim_buf_delete(buf, { force = true })
  end)
  text_size.setup { enabled = false }
end

-- Test 16: every placement begins at the indent without an icon or padding.
do
  text_size.setup { enabled = true }
  with_support(true, function()
    local out = render { "## Heading", "", "Body." }
    local p = out.text_placements[1]
    assert_eq(p.icon, nil, "the placement carries no level glyph")
    assert_eq(p.icon_col, nil, "the placement carries no icon column")
    assert_eq(p.col, 2, "text starts right after the indent")

    local wrapped = render({ "### " .. string.rep("word ", 40) }, { max_width = 40, indent = "  " })
    assert_true(#wrapped.text_placements > 1, "the long heading wraps into several placements")
    for _, placement in ipairs(wrapped.text_placements) do
      assert_eq(placement.icon, nil, "wrapped lines carry no icon")
      assert_eq(placement.col, 2, "wrapped text stays aligned")
    end
  end)
  text_size.setup { enabled = false }
end

-- Test 17: what actually goes to the terminal. Every level reserves a block
-- `s` rows tall while only `#` fills it, so the fractional levels are centered
-- inside it with `v=`. No level icon is sent alongside the text.
do
  text_size.setup { enabled = true }
  with_support(true, function()
    local out = render { "## Heading", "", "Body." }
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, out.lines)
    local win = vim.api.nvim_get_current_win()
    local prev_buf = vim.api.nvim_win_get_buf(win)
    vim.api.nvim_win_set_buf(win, buf)

    local writes = {}
    local real_send = vim.api.nvim_ui_send
    vim.api.nvim_ui_send = function(s)
      table.insert(writes, s)
    end

    local state = text_size.attach(win, out)
    vim.wait(300, function()
      return #writes > 0
    end, 5)
    local sent = table.concat(writes)

    local spec = text_size.spec_for(2)
    assert_true(
      sent:find(string.format(":n=%d:d=%d:", spec.n, spec.d), 1, true) ~= nil,
      "h2 goes out at its fractional scale"
    )
    assert_true(sent:find(":v=2;", 1, true) ~= nil, "and centered inside its block")
    assert_true(sent:find(markdown.heading_icon(2), 1, true) == nil, "no icon run is sent to the terminal")
    assert_eq(out.text_placements[1].col, 2, "the text needs no icon padding")

    vim.api.nvim_ui_send = real_send
    text_size.detach(state)
    vim.api.nvim_win_set_buf(win, prev_buf)
    vim.api.nvim_buf_delete(buf, { force = true })
  end)
  text_size.setup { enabled = false }
end

-- Test 18: `#` is the one level with no fraction, and Kitty ignores `v` unless
-- `n < d`. The text run does without it, and there is no separate icon run.
do
  text_size.setup { enabled = true }
  with_support(true, function()
    local out = render { "# Heading", "", "Body." }
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, out.lines)
    local win = vim.api.nvim_get_current_win()
    local prev_buf = vim.api.nvim_win_get_buf(win)
    vim.api.nvim_win_set_buf(win, buf)

    local writes = {}
    local real_send = vim.api.nvim_ui_send
    vim.api.nvim_ui_send = function(s)
      table.insert(writes, s)
    end

    local state = text_size.attach(win, out)
    vim.wait(300, function()
      return #writes > 0
    end, 5)
    local sent = table.concat(writes)

    assert_true(sent:find("\27]66;s=2;Heading", 1, true) ~= nil, "h1 goes out as a bare s=2 run")
    assert_true(sent:find(markdown.heading_icon(1), 1, true) == nil, "h1 sends no icon run")

    vim.api.nvim_ui_send = real_send
    text_size.detach(state)
    vim.api.nvim_win_set_buf(win, prev_buf)
    vim.api.nvim_buf_delete(buf, { force = true })
  end)
  text_size.setup { enabled = false }
end

-- Test 19: a window appearing or disappearing recomposes the screen and takes
-- the runs with it, the same way a scroll does. Plugins that follow the mouse
-- pointer churn floats constantly — one recording had the runs destroyed about
-- four times a second with no scrolling at all — so these two events put them
-- back at once rather than waiting for the `SafeState` rate limit.
do
  text_size.setup { enabled = true }
  with_support(true, function()
    local out = render { "# Heading", "", "Body." }
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, out.lines)
    local win = vim.api.nvim_get_current_win()
    local prev_buf = vim.api.nvim_win_get_buf(win)
    vim.api.nvim_win_set_buf(win, buf)

    local writes = {}
    local real_send = vim.api.nvim_ui_send
    vim.api.nvim_ui_send = function(s)
      table.insert(writes, s)
    end

    local state = text_size.attach(win, out)
    vim.wait(300, function()
      return #writes > 0
    end, 5)

    for _, event in ipairs { "WinNew", "WinClosed" } do
      local before = #writes
      text_size._stats.invalidations = 0
      vim.api.nvim_exec_autocmds(event, { modeline = false })
      -- Shorter than SETTLED_MS on purpose: the point is that it does not wait.
      vim.wait(60, function()
        return #writes > before
      end, 5)
      assert_true(#writes > before, event .. " puts the runs back without waiting for the debounce")
      assert_eq(text_size._stats.invalidations, 0, event .. " costs no full-screen repaint")
    end

    vim.api.nvim_ui_send = real_send
    text_size.detach(state)
    vim.api.nvim_win_set_buf(win, prev_buf)
    vim.api.nvim_buf_delete(buf, { force = true })
  end)
  text_size.setup { enabled = false }
end

-- A queued window redraw must not revive a detached renderer in a valid window.
do
  text_size.setup { enabled = true }
  with_support(true, function()
    local out = render { "# Heading", "", "Body." }
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, out.lines)
    local win = vim.api.nvim_get_current_win()
    local prev_buf = vim.api.nvim_win_get_buf(win)
    vim.api.nvim_win_set_buf(win, buf)

    local writes = {}
    local real_send = vim.api.nvim_ui_send
    vim.api.nvim_ui_send = function(s)
      table.insert(writes, s)
    end
    local state = text_size.attach(win, out)
    text_size.paint(state)
    assert_true(table.concat(writes):find("\27]66;", 1, true) ~= nil, "native headings were painted before detach")
    vim.api.nvim_exec_autocmds("WinNew", { modeline = false })
    text_size.detach(state)
    writes = {}
    vim.wait(100, function()
      return #writes > 0
    end, 5)
    assert_eq(#writes, 0, "queued redraw cannot write after detach")

    vim.api.nvim_ui_send = real_send
    vim.api.nvim_win_set_buf(win, prev_buf)
    vim.api.nvim_buf_delete(buf, { force = true })
  end)
  text_size.setup { enabled = false }
end

-- Test 20: a queued paint no longer blocks re-asserting an unchanged layout.
-- The old guard sat at the top of `reassert` and returned whenever a paint was
-- pending — which is for up to `BURST_MS` after any scroll or cursor movement,
-- exactly when somebody else's repaint is most likely. Re-sending bytes that
-- are already correct cannot make anything worse.
do
  text_size.setup { enabled = true }
  with_support(true, function()
    local out = render { "# Heading", "", "Body." }
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, out.lines)
    local win = vim.api.nvim_get_current_win()
    local prev_buf = vim.api.nvim_win_get_buf(win)
    vim.api.nvim_win_set_buf(win, buf)

    local writes = {}
    local real_send = vim.api.nvim_ui_send
    vim.api.nvim_ui_send = function(s)
      table.insert(writes, s)
    end

    local state = text_size.attach(win, out)
    vim.wait(300, function()
      return #writes > 0
    end, 5)

    -- Queue an event repaint, then ask for a re-assert before it can fire.
    vim.api.nvim_exec_autocmds("ModeChanged", { modeline = false })
    assert_true(state.redraw_timer ~= nil, "a paint is queued")
    local keepalives = text_size._stats.keepalives
    state.last_reassert_at = nil -- past the rate limit
    vim.api.nvim_exec_autocmds("SafeState", { modeline = false })
    assert_true(text_size._stats.keepalives > keepalives, "an unchanged layout is re-asserted even with a paint queued")

    vim.api.nvim_ui_send = real_send
    text_size.detach(state)
    vim.api.nvim_win_set_buf(win, prev_buf)
    vim.api.nvim_buf_delete(buf, { force = true })
  end)
  text_size.setup { enabled = false }
end

-- Test 21: after a scroll, `reassert` still recognises the layout.
--
-- This is what made the two changes above look like they had done nothing.
-- `restore_runs_now` used to leave `state.last_layout` pointing at where the
-- runs were *before* the scroll, so every later `reassert` saw a mismatch and
-- declined to re-send. A wheel being turned re-arms the debounce at BURST_MS
-- for as long as it keeps turning, so that mismatch could stand for the whole
-- scroll, and recovery fell to whatever else happened to repaint.
do
  text_size.setup { enabled = true }
  with_support(true, function()
    local out = render { "# Heading", "", "Body." }
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, out.lines)
    local win = vim.api.nvim_get_current_win()
    local prev_buf = vim.api.nvim_win_get_buf(win)
    vim.api.nvim_win_set_buf(win, buf)

    local writes = {}
    local real_send = vim.api.nvim_ui_send
    vim.api.nvim_ui_send = function(s)
      table.insert(writes, s)
    end

    local state = text_size.attach(win, out)
    vim.wait(300, function()
      return #writes > 0
    end, 5)

    vim.api.nvim_exec_autocmds("WinScrolled", { modeline = false })
    vim.wait(60, function()
      return state.owes_invalidate == true
    end, 5)
    assert_true(state.owes_invalidate == true, "the immediate write records that a clear is still owed")

    -- The re-assert must now take the cheap path even though a paint is queued.
    local keepalives = text_size._stats.keepalives
    state.last_reassert_at = nil
    vim.api.nvim_exec_autocmds("SafeState", { modeline = false })
    assert_true(
      text_size._stats.keepalives > keepalives,
      "and the layout it wrote is the one reassert compares against"
    )

    -- The clear itself is not lost: the debounced paint still performs it.
    text_size._stats.invalidations = 0
    text_size.paint(state)
    assert_eq(text_size._stats.invalidations, 1, "the owed full-screen repaint still happens")
    assert_true(state.owes_invalidate == false, "and is only owed once")

    vim.api.nvim_ui_send = real_send
    text_size.detach(state)
    vim.api.nvim_win_set_buf(win, prev_buf)
    vim.api.nvim_buf_delete(buf, { force = true })
  end)
  text_size.setup { enabled = false }
end

-- Test 22: the redraw notification does not depend on autocmds.
--
-- `'eventignore'` is the hole every event-based recovery falls into. A plugin
-- that wraps its work in `eventignore = "all"` — nvim-scrollview does, around
-- a refresh it runs about twenty times a second — silences every autocmd
-- while it opens, moves and closes windows, and each of those recomposes the
-- screen and takes the runs with it. A decoration provider is not an autocmd.
do
  text_size.setup { enabled = true }
  with_support(true, function()
    local out = render { "# Heading", "", "Body." }
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, out.lines)
    local win = vim.api.nvim_get_current_win()
    local prev_buf = vim.api.nvim_win_get_buf(win)
    vim.api.nvim_win_set_buf(win, buf)

    local state = text_size.attach(win, out)
    assert_true(state ~= nil, "attaches when there are placements")

    -- The provider is registered against a namespace, not against a window.
    local providers = 0
    for name in pairs(vim.api.nvim_get_namespaces()) do
      if name == "md_render_text_size_redraw" then providers = providers + 1 end
    end
    assert_eq(providers, 1, "attaching registers the redraw notification")

    -- Under `eventignore=all` the events it used to rely on say nothing.
    local seen = 0
    local id = vim.api.nvim_create_autocmd({ "WinNew", "WinClosed" }, {
      callback = function()
        seen = seen + 1
      end,
    })
    local saved = vim.o.eventignore
    vim.o.eventignore = "all"
    local scratch = vim.api.nvim_create_buf(false, true)
    local w = vim.api.nvim_open_win(scratch, false, {
      relative = "editor",
      row = 0,
      col = 0,
      width = 10,
      height = 3,
      style = "minimal",
    })
    vim.api.nvim_win_close(w, true)
    vim.o.eventignore = saved
    assert_eq(seen, 0, "a window opening and closing under eventignore fires no autocmd")

    vim.api.nvim_del_autocmd(id)
    vim.api.nvim_buf_delete(scratch, { force = true })
    text_size.detach(state)
    vim.api.nvim_win_set_buf(win, prev_buf)
    vim.api.nvim_buf_delete(buf, { force = true })
  end)
  text_size.setup { enabled = false }
end

-- Test 23: plain headings retain rank markers; scaled headings have no icon padding.
do
  local indent = "  "
  local long = "## Headings have a size now and this one is long enough to wrap"
  local prefix = markdown.heading_icon_prefix(2)

  assert_eq(prefix, "", "heading prefix is empty")
  text_size.setup { enabled = false }
  local plain = render({ long }, { max_width = 40, indent = indent })
  assert_true(#plain.lines > 1, "the heading wraps at this width")
  assert_true(plain.lines[1]:sub(#indent + 1):match "^## Headings" ~= nil, "plain: rank markers begin at the indent")
  assert_true(vim.api.nvim_strwidth(plain.lines[1]) <= 40, "plain: the wrapped line fits the window")
  local hl = plain.highlights[1]
  assert_eq(hl.line, 0, "plain: the heading highlight is on the first line")
  assert_eq(hl.groups[1].col, #indent, "plain: highlight begins at the text")
  assert_eq(hl.groups[1].end_col, #plain.lines[1], "plain: highlight covers the line")

  text_size.setup { enabled = true }
  with_support(true, function()
    local out = render({ long }, { max_width = 40, indent = indent })
    local p = out.text_placements[1]
    assert_true(#out.text_placements > 1, "scaled: the heading wraps into several placements")
    assert_eq(p.icon_col, nil, "scaled: no icon column remains")
    assert_eq(p.col, #indent, "scaled: text starts at the indent")
    assert_true(
      vim.api.nvim_strwidth(indent) + vim.api.nvim_strwidth(prefix) + p.width <= 40,
      "scaled: the painted runs fit the window"
    )
  end)
  text_size.setup { enabled = false }
end

-- Test 24: an emoji goes out in a run of its own. A run with `w > 0` is one
-- multicell character to Kitty and a multicell is shaped with a single font, so
-- an emoji sharing a run with text takes the whole run down with it — measured
-- on Kitty 0.48: every cell of the run becomes a missing-glyph box when the
-- emoji is in the middle of it, and the rest of the text is dropped when the
-- emoji is first. On its own it renders correctly.
do
  text_size.setup { enabled = true }
  with_support(true, function()
    -- One of every shape a single emoji grapheme comes in: a plain pictograph,
    -- one that needs U+FE0F to be an emoji at all, a keycap, a flag, a skin
    -- tone modifier and a ZWJ sequence.
    local emoji = { "🚀", "🗒️", "1️⃣", "🇯🇵", "👋🏻", "👨‍💻" }
    for level = 2, 6 do
      local spec = text_size.spec_for(level)
      for _, e in ipairs(emoji) do
        local text = "あいうえお " .. e .. " kk:mm"
        local runs, width = text_size.split_run(text, spec)
        local joined, sum, own = {}, 0, 0
        for _, run in ipairs(runs) do
          table.insert(joined, run.text)
          sum = sum + run.w * spec.s
          if run.text:find(e, 1, true) then
            own = own + 1
            assert_eq(run.text, e, string.format("level %d: %s is alone in its run", level, e))
            assert_true(run.w >= 1 and run.w <= 7, string.format("level %d: %s asks for a legal width", level, e))
          end
        end
        assert_eq(own, 1, string.format("level %d: %s ends up in exactly one run", level, e))
        assert_eq(table.concat(joined), text, string.format("level %d: %s splitting loses no text", level, e))
        assert_eq(width, sum, string.format("level %d: %s reported width is the sum of the runs", level, e))
        -- Isolating costs cells but must never lose any: the run has to be at
        -- least as wide as the emoji is at plain size, or Kitty clips it.
        assert_true(
          width >= vim.api.nvim_strwidth(text) * spec.ratio - 0.001,
          string.format("level %d: %s never narrower than the exact size", level, e)
        )
      end
    end
  end)
  text_size.setup { enabled = false }
end

-- Test 25: only emoji are isolated. Every character pulled out of the flow
-- pays for its own rounding, so a symbol the text font draws — an arrow, a
-- star, CJK — has to stay in the run it belongs to.
do
  text_size.setup { enabled = true }
  with_support(true, function()
    local spec = text_size.spec_for(4)
    for _, text in ipairs { "あいうえお", "abcdefghij", "★ → ± × あ" } do
      local plain = text_size.split_run(text, spec)
      local emoji = text_size.split_run(text .. "🚀", spec)
      assert_eq(#emoji, #plain + 1, string.format("%q gains exactly one run for the emoji", text))
    end
  end)
  text_size.setup { enabled = false }
end

-- Test 26: `#` is exempt. It scales with `s` alone, so its runs carry `w = 0`
-- and the terminal splits the text into cells itself, choosing a font per cell
-- — which is why an emoji is fine there and must not cost a run.
do
  text_size.setup { enabled = true }
  with_support(true, function()
    local spec = text_size.spec_for(1)
    local text = "Heading 🚀 with an emoji"
    local runs, width = text_size.split_run(text, spec)
    assert_eq(#runs, 1, "h1 stays a single run even with an emoji in it")
    assert_eq(runs[1].text, text, "and it carries the whole heading")
    assert_eq(runs[1].w, 0, "with the width left to the terminal")
    assert_eq(width, vim.api.nvim_strwidth(text) * spec.s, "h1 covers twice its plain width")
  end)
  text_size.setup { enabled = false }
end

-- Native fallback must not paint over the feedback provided by Neovim.
with_support(true, function()
  text_size.setup { enabled = true }
  local out = render { "# Feedback 共同", "", "Body." }
  local win, previous = vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf()
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, out.lines)
  vim.api.nvim_win_set_buf(win, buf)
  local send = vim.api.nvim_ui_send
  vim.api.nvim_ui_send = function() end
  local state = text_size.attach(win, out)
  local row = out.text_placements[1].line
  vim.cmd "nohlsearch"
  text_size.paint(state)
  assert_eq(#state.drawn, 1, "native heading is initially visible")
  vim.api.nvim_win_set_cursor(win, { row + 1, 0 })
  local cursorline, cursorlineopt = vim.wo[win].cursorline, vim.wo[win].cursorlineopt
  local col = out.text_placements[1].col
  for _, enabled in ipairs { false, true } do
    vim.wo[win].cursorline = enabled
    for option, highlights_text in pairs {
      line = true,
      screenline = true,
      both = true,
      number = false,
      [",number"] = false,
      ["number,"] = false,
      ["number,number"] = false,
      ["number,screenline"] = true,
      [",both,"] = true,
      [","] = true,
    } do
      vim.wo[win].cursorlineopt = option
      for _, case in ipairs {
        { row + 1, 0, 1 }, -- left margin
        { row + 1, col, 0 }, -- first text byte
        { row + 1, col + #"Feedback 共", 0 }, -- multibyte text
        { row + 2, 0, 1 }, -- lower-row margin
      } do
        vim.api.nvim_win_set_cursor(win, { case[1], case[2] })
        text_size.paint(state)
        assert_eq(#state.drawn, case[3], "cursor entry reveals text while heading margins retain scaling")
        local marks = state.cursorline_ns and vim.api.nvim_buf_get_extmarks(buf, state.cursorline_ns, 0, -1, {}) or {}
        if enabled and highlights_text and case[2] == 0 then
          assert_eq(#marks, 1, "only the sibling row needs an extra CursorLine")
          assert_eq(marks[1] and marks[1][2], case[1] == row + 1 and row + 1 or row, "correct CursorLine sibling")
        else
          assert_eq(#marks, 0, "ordinary text or number-only cursorline clears the band")
        end
      end
    end
  end
  local virtualedit = vim.wo[win].virtualedit
  vim.wo[win].virtualedit = "all"
  local pos = vim.fn.screenpos(win, row + 1, col + 1)
  for _, case in ipairs { { pos.col, 0 }, { pos.col + out.text_placements[1].width, 1 } } do
    vim.api.nvim_win_set_cursor(win, { row + 2, 0 })
    vim.cmd("normal! " .. case[1] .. "|")
    text_size.paint(state)
    assert_eq(#state.drawn, case[2], "virtual cursor entry protects the painted lower row but not its right margin")
  end
  vim.wo[win].virtualedit = virtualedit
  vim.api.nvim_win_set_cursor(win, { row + 1, 0 })
  vim.wo[win].cursorline, vim.wo[win].cursorlineopt = cursorline, cursorlineopt
  vim.cmd "normal! v$"
  text_size.paint(state)
  assert_eq(#state.drawn, 0, "Visual selection reveals native text")
  vim.cmd("normal! " .. vim.keycode "<Esc>")
  vim.api.nvim_win_set_cursor(win, { row + 1, 0 })
  local ns = vim.api.nvim_create_namespace "text-size-feedback-test"
  vim.api.nvim_buf_set_extmark(buf, ns, row, 0, { end_row = row + 1, end_col = 0, hl_group = "IncSearch" })
  text_size.paint(state)
  assert_eq(#state.drawn, 0, "external yank feedback stays visible")
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)

  local function band_row()
    return vim.api.nvim_buf_get_extmark_by_id(buf, state.cursorline_ns, 1, {})[1]
  end
  vim.wo[win].cursorline, vim.wo[win].cursorlineopt = true, "line"
  vim.api.nvim_win_set_cursor(win, { row + 2, 0 })
  text_size.paint(state)
  assert_eq(band_row(), row, "the lower margin highlights the heading above it")
  vim.api.nvim_buf_set_extmark(buf, ns, row, 0, { line_hl_group = "ErrorMsg", priority = 10 })
  text_size.paint(state)
  assert_eq(#state.drawn, 0, "line diagnostics remain visible under the heading text")
  assert_eq(band_row(), nil, "the extended cursor line yields to the diagnostic")
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  vim.api.nvim_buf_set_extmark(buf, ns, row, 0, { sign_text = "!" })
  text_size.paint(state)
  assert_eq(band_row(), row, "a gutter sign leaves the heading and cursor line intact")
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)

  vim.fn.sign_define("HeadingLine", { linehl = "ErrorMsg" })
  for _, offset in ipairs { 2, 0, 1 } do
    local id = vim.fn.sign_place(0, "", "HeadingLine", buf, { lnum = row + offset + 1 })
    text_size.paint(state)
    assert_eq(#state.drawn, offset == 2 and 1 or 0, "an ungrouped sign protects only its own rows")
    vim.fn.sign_unplace("", { buffer = buf, id = id })
  end
  vim.fn.sign_undefine "HeadingLine"

  vim.api.nvim_win_set_cursor(win, { row + 1, 0 })
  vim.api.nvim_buf_set_extmark(buf, ns, row, 0, { virt_lines = { { { "diagnostic", "ErrorMsg" } } } })
  text_size.paint(state)
  assert_eq(#state.drawn, 0, "scaled text cannot cover a virtual line between the two rows")
  assert_eq(band_row(), nil, "the band cannot jump over a virtual line")
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  text_size.paint(state)
  assert_eq(band_row(), row + 1, "adjacent heading rows recover their band")
  local line_hl = vim.api.nvim_get_hl(0, { name = "CursorLine", link = false })
  vim.api.nvim_set_hl(0, "CursorLine", { bg = 0x303030 })
  vim.wo[win].colorcolumn = "+1,999"
  text_size.paint(state)
  assert_eq(band_row(), row + 1, "inactive and offscreen column guides leave both rows highlighted")
  vim.bo[buf].textwidth = 40
  text_size.paint(state)
  assert_eq(band_row(), nil, "a low-priority band preserves the visible column guide")
  vim.api.nvim_set_hl(0, "CursorLine", { underline = true })
  text_size.paint(state)
  assert_eq(band_row(), row + 1, "an underline can extend without covering the column background")
  local guide = vim.api.nvim_get_hl(0, { name = "ColorColumn", link = false })
  vim.api.nvim_set_hl(0, "ColorColumn", { undercurl = true })
  text_size.paint(state)
  assert_eq(band_row(), nil, "a plain underline cannot replace a column guide's curl")
  vim.api.nvim_set_hl(0, "ColorColumn", { reverse = true })
  vim.api.nvim_set_hl(0, "CursorLine", { underline = true, nocombine = true })
  text_size.paint(state)
  assert_eq(band_row(), nil, "a non-combining underline must not erase a reverse column guide")
  vim.api.nvim_set_hl(0, "ColorColumn", { fg = 0x888888 })
  vim.api.nvim_set_hl(0, "CursorLine", { bg = 0x303030 })
  text_size.paint(state)
  assert_eq(band_row(), row + 1, "a foreground-only guide can coexist with the band")
  vim.api.nvim_set_hl(0, "ColorColumn", guide)
  vim.api.nvim_set_hl(0, "CursorLine", { bg = 0x303030, fg = 0xeeeeee })
  text_size.paint(state)
  assert_eq(band_row(), row + 1, "a high-priority cursor line already covers the column guide")
  vim.wo[win].colorcolumn, vim.bo[buf].textwidth = "", 0
  vim.api.nvim_set_hl(0, "CursorLine", line_hl)
  vim.wo[win].cursorline, vim.wo[win].cursorlineopt = cursorline, cursorlineopt

  local pattern, hlsearch = vim.fn.getreg "/", vim.v.hlsearch
  vim.fn.setreg("/", "Feedback")
  vim.v.hlsearch = 1
  text_size.paint(state)
  assert_eq(#state.drawn, 0, "search highlights stay visible")
  vim.cmd "nohlsearch"
  text_size.paint(state)
  assert_eq(#state.drawn, 1, "scaled text returns after feedback")
  local style = vim.api.nvim_get_hl(0, { name = "MdRenderH1", link = false })
  vim.api.nvim_set_hl(0, "MdRenderH1", { fg = 0x123456 })
  text_size.paint(state)
  assert_true(state.drawn[1].sgr:find("38;2;18;52;86", 1, true), "native colors update after :highlight")
  vim.api.nvim_set_hl(0, "MdRenderH1", { reverse = true })
  text_size.paint(state)
  assert_eq(#state.drawn, 0, "unsupported heading effects retain real Neovim styling")
  vim.api.nvim_set_hl(0, "MdRenderH1", style)
  vim.o.termguicolors = false
  text_size.paint(state)
  assert_eq(#state.drawn, 0, "indexed colors must not be replaced with RGB")
  vim.o.termguicolors = true
  local custom = vim.api.nvim_create_namespace "native-heading-theme-test"
  vim.api.nvim_set_hl(custom, "MdRenderH1", { fg = 0x112233 })
  vim.api.nvim_set_hl_ns(custom)
  text_size.paint(state)
  assert_eq(#state.drawn, 0, "global highlight namespace keeps native text")
  vim.api.nvim_set_hl_ns(0)

  -- Search may run before a shorter document replaces the old placements.
  local shorter = render { "# Kept", "", "## Removed" }
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, shorter.lines)
  state = text_size.refresh(state, win, shorter)
  text_size.paint(state)
  vim.api.nvim_buf_set_lines(buf, shorter.text_placements[2].line, -1, false, {})
  vim.fn.setreg("/", "Removed")
  vim.v.hlsearch = 1
  text_size.paint(state)
  assert_eq(#state.drawn, 1, "a search skips removed heading rows during a rebuild")
  vim.cmd "nohlsearch"

  local wrapped = render({ "# " .. string.rep("wrapped heading ", 5) }, { max_width = 38, indent = "  " })
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, wrapped.lines)
  state = text_size.refresh(state, win, wrapped)
  local second = wrapped.text_placements[2].line
  vim.wo[win].cursorline, vim.wo[win].cursorlineopt = true, "line"
  vim.api.nvim_win_set_cursor(win, { second + 1, 0 })
  text_size.paint(state)
  local line_style = vim.api.nvim_get_hl(0, { name = "CursorLine", link = false })
  vim.api.nvim_set_hl(0, "MdRenderH1", { bg = 0x848484 })
  for _, high in ipairs { false, true } do
    vim.api.nvim_set_hl(0, "CursorLine", { bg = 0x303030, fg = high and 0xa0a0a0 or nil })
    text_size.paint(state)
    assert_eq(state.drawn[2].p, wrapped.text_placements[2], "the current segment stays enlarged")
    for _, drawn in ipairs(state.drawn) do
      local expected = high and drawn.p == wrapped.text_placements[2] and "48;2;48;48;48" or "48;2;132;132;132"
      assert_true(drawn.styles[1]:find(expected, 1, true), "cursorline color respects both heading priority and wrap")
    end
  end
  vim.api.nvim_set_hl(0, "MdRenderH1", { fg = 0x123456, bold = true, nocombine = true })
  vim.api.nvim_set_hl(0, "CursorLine", { bg = 0x303030, underline = true })
  text_size.paint(state)
  local sgr = state.drawn[2].styles[1]
  assert_true(sgr:find("48;2;48;48;48", 1, true), "nocombine still inherits the cursor line background")
  assert_true(not sgr:find("\27[4m", 1, true), "nocombine suppresses the lower priority underline")
  vim.api.nvim_set_hl(0, "CursorLine", { fg = 0xa0a0a0, underline = true, nocombine = true })
  text_size.paint(state)
  sgr = state.drawn[2] and state.drawn[2].styles[1]
  assert_true(sgr and sgr:find("\27[4m", 1, true), "a foreground raises the cursor line above the heading")
  assert_true(sgr and not sgr:find("\27[1m", 1, true), "the higher priority nocombine suppresses heading bold")
  vim.api.nvim_set_hl(0, "CursorLine", line_style)
  vim.api.nvim_set_hl(0, "MdRenderH1", style)
  text_size.paint(state)
  local nsid = state.cursorline_ns
  assert_eq(vim.api.nvim_buf_get_extmarks(buf, nsid, 0, -1, {})[1][2], second + 1, "wrapped heading's own row pair")
  vim.cmd "vsplit"
  text_size.paint(state)
  assert_eq(#vim.api.nvim_buf_get_extmarks(buf, nsid, 0, -1, {}), 0, "inactive split releases its extended band")
  vim.cmd "close"
  text_size.paint(state)
  assert_true(vim.deep_equal(vim.api.nvim__ns_get(nsid).wins, { win }), "band applies only to the owner window")
  vim.cmd "normal! v"
  text_size.paint(state)
  assert_eq(#vim.api.nvim_buf_get_extmarks(buf, nsid, 0, -1, {}), 0, "Visual mode from the margin clears the band")
  vim.cmd("normal! " .. vim.keycode "<Esc>")
  vim.wo[win].cursorline, vim.wo[win].cursorlineopt = cursorline, cursorlineopt
  vim.fn.setreg("/", pattern)
  vim.v.hlsearch = hlsearch
  text_size.detach(state)
  vim.api.nvim_ui_send = send
  vim.api.nvim_win_set_buf(win, previous)
  vim.api.nvim_buf_delete(buf, { force = true })
end)

-- In a split, the source shadow belongs to the preview. Unlike a diagnostic
-- it must not shrink the heading as the user moves through the source.
with_support(true, function()
  text_size.setup { enabled = true }
  local preview = require "md-render.preview"
  local previous, send = vim.api.nvim_get_current_buf(), vim.api.nvim_ui_send
  vim.api.nvim_ui_send = function() end
  local source = vim.api.nvim_create_buf(false, false)
  vim.api.nvim_win_set_buf(0, source)
  vim.bo.filetype = "markdown"
  vim.api.nvim_buf_set_lines(source, 0, -1, false, {
    "<details open>",
    "<summary>Title</summary>",
    "",
    "# First",
    "",
    "</details>",
    "",
    "## Second",
  })
  vim.api.nvim_win_set_cursor(0, { 4, 0 })
  preview.split()
  local session = preview._toggle_sessions[source]
  local state = session.text_size_state
  local row = session.content.text_placements[1].line
  local shadow = vim.api.nvim_create_namespace "md_render_shadow"
  session._shadow_recompute()
  local marks = vim.api.nvim_buf_get_extmarks(session.buf, shadow, { row, 0 }, { row, -1 }, {})
  assert_eq(#marks, 1, "source shadow covers the first heading")
  text_size.paint(state)
  assert_eq(#state.drawn, 2, "moving the source cursor onto a heading keeps both headings enlarged")

  -- Changing CursorLine in place must update the priority of the other row.
  vim.api.nvim_set_current_win(session.win)
  vim.wo.cursorline, vim.wo.cursorlineopt = true, "line"
  vim.api.nvim_win_set_cursor(0, { row + 1, 0 })
  local line = vim.api.nvim_get_hl(0, { name = "CursorLine", link = false })
  local bg = vim.api.nvim_get_hl(0, { name = "MdRenderDetailsBg", link = false })
  vim.api.nvim_set_hl(0, "MdRenderDetailsBg", { bg = 0x223344 })
  vim.api.nvim__inspect_cell(1, 0, 0) -- enable hlstate before drawing
  for _, high in ipairs { false, true, false } do
    vim.api.nvim_set_hl(0, "CursorLine", { bg = 0x432112, fg = high and 0xeeeeee or nil })
    text_size.paint(state)
    local expected = high and "48;2;67;33;18" or "48;2;34;51;68"
    assert_true(state.drawn[1].styles[1]:find(expected, 1, true), "scaled text follows the details margin")
    vim.cmd "redraw!"
    local pos = vim.fn.screenpos(0, row + 1, session.content.text_placements[1].col + 1)
    local top = pos.row
    local glyph = vim.api.nvim__inspect_cell(1, top - 1, pos.col - 1)
    assert_eq(glyph[2].background, high and 0x432112 or 0x223344, "Neovim and scaled heading backgrounds agree")
    for r = top - 1, top do
      local cell = vim.api.nvim__inspect_cell(1, r, vim.fn.screenpos(0, row + 1, 1).col - 1)
      assert_eq(cell[2].background, high and 0x432112 or 0x223344, "CursorLine priority in the details margin")
    end
  end
  vim.api.nvim_set_hl(0, "CursorLine", line)
  vim.api.nvim_set_hl(0, "MdRenderDetailsBg", bg)

  -- :edit! clears the buffer before the preview restores it and rejects the reload.
  text_size.paint(state)
  local ok, err = pcall(vim.cmd, "edit!")
  assert_true(not ok and err:find("reload the source buffer", 1, true), "the preview rejects a direct reload")
  text_size.paint(state)
  marks = vim.api.nvim_buf_get_extmarks(session.buf, state.cursorline_ns, 0, -1, {})
  assert_eq(marks[1] and marks[1][2], row + 1, "a restored buffer needs a fresh band at the same position")

  -- Deleting a later heading must not stop cleanup or the surviving band.
  -- A redraw callback can report E966 after the surviving heading has passed its check.
  local screenpos = vim.fn.screenpos
  local removed_row
  vim.fn.screenpos = function(win, row, col)
    if win == session.win and row > vim.api.nvim_buf_line_count(session.buf) then removed_row = row end
    return screenpos(win, row, col)
  end

  vim.api.nvim_buf_set_lines(source, 6, -1, false, {})
  session:refresh_source()
  session:rebuild()
  session:refresh_images()
  vim.cmd "redraw!"
  text_size.paint(state)
  vim.fn.screenpos = screenpos
  assert_eq(removed_row, nil, "redraw must not query a deleted preview row")
  assert_eq(#state.drawn, 1, "a shorter document keeps the surviving heading enlarged")
  marks = vim.api.nvim_buf_get_extmarks(session.buf, state.cursorline_ns, 0, -1, {})
  assert_eq(marks[1] and marks[1][2], row + 1, "the remaining heading recovers its extended band")
  vim.api.nvim_win_close(session.win, true)
  vim.api.nvim_win_set_buf(0, previous)
  vim.api.nvim_buf_delete(source, { force = true })
  vim.api.nvim_ui_send = send
end)

-- A float over a heading is Neovim's to draw. Writing the run there painted
-- the heading over the float, and every repaint wrote it back (#72), so a
-- covered heading is left at plain size until the float goes away.
do
  text_size.setup { enabled = true }
  with_support(true, function()
    local out = render { "# Heading", "", "Body." }
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, out.lines)
    local win = vim.api.nvim_get_current_win()
    local prev_buf = vim.api.nvim_win_get_buf(win)
    vim.api.nvim_win_set_buf(win, buf)
    local real_send = vim.api.nvim_ui_send
    vim.api.nvim_ui_send = function() end

    local state = text_size.attach(win, out)
    text_size.paint(state)
    local d = state.drawn and state.drawn[1]
    assert_true(d ~= nil, "the heading is drawn with nothing over it")

    --- Open a float on the screen cells given (1-based), paint, and close it.
    local function with_float(row, col, width, height, extra, fn)
      local fbuf = vim.api.nvim_create_buf(false, true)
      local fwin = vim.api.nvim_open_win(
        fbuf,
        false,
        vim.tbl_extend(
          "force",
          { relative = "editor", row = row - 1, col = col - 1, width = width, height = height },
          extra or {}
        )
      )
      text_size.paint(state)
      fn()
      vim.api.nvim_win_close(fwin, true)
      vim.api.nvim_buf_delete(fbuf, { force = true })
      text_size.paint(state)
    end

    with_float(d.row + 1, d.col + 2, 5, 1, nil, function()
      assert_eq(#state.drawn, 0, "a float over the heading's lower row leaves it plain")
    end)
    assert_eq(#state.drawn, 1, "and it is drawn again once the float closes")

    with_float(d.row - 1, d.col, 3, 1, { border = "single" }, function()
      assert_eq(#state.drawn, 0, "a float's border counts as covering")
    end)

    with_float(d.row, d.col - 2, 1, 1, nil, function()
      assert_eq(#state.drawn, 1, "a float over only the heading margin keeps the heading")
    end)

    with_float(d.row + 3, d.col, 5, 1, nil, function()
      assert_eq(#state.drawn, 1, "a float elsewhere changes nothing")
    end)

    vim.api.nvim_ui_send = real_send
    text_size.detach(state)
    vim.api.nvim_win_set_buf(win, prev_buf)
    vim.api.nvim_buf_delete(buf, { force = true })
  end)
  text_size.setup { enabled = false }
end

-- A preview in a float only yields to floats at least as high as itself.
do
  text_size.setup { enabled = true }
  with_support(true, function()
    local out = render { "# Heading", "", "Body." }
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, out.lines)
    local real_send = vim.api.nvim_ui_send
    vim.api.nvim_ui_send = function() end
    local pwin = vim.api.nvim_open_win(buf, false, {
      relative = "editor",
      row = 2,
      col = 2,
      width = 60,
      height = 8,
      zindex = 50,
    })
    local state = text_size.attach(pwin, out)
    text_size.paint(state)
    local d = state.drawn and state.drawn[1]
    assert_true(d ~= nil, "a heading in a float preview is drawn")

    vim.api.nvim_win_set_config(pwin, { hide = true })
    text_size.paint(state)
    assert_eq(#state.drawn, 0, "hiding the preview withdraws its native headings")
    vim.api.nvim_win_set_config(pwin, { hide = false })
    text_size.paint(state)
    assert_eq(#state.drawn, 1, "showing the preview restores its native headings")

    local fbuf = vim.api.nvim_create_buf(false, true)
    local low = vim.api.nvim_open_win(fbuf, false, {
      relative = "editor",
      row = d.row - 1,
      col = d.col - 1,
      width = 5,
      height = 1,
      zindex = 10,
    })
    text_size.paint(state)
    assert_eq(#state.drawn, 1, "a float below the preview does not cover it")
    vim.api.nvim_win_close(low, true)

    local high = vim.api.nvim_open_win(fbuf, false, {
      relative = "editor",
      row = d.row - 1,
      col = d.col - 1,
      width = 5,
      height = 1,
      zindex = 60,
    })
    text_size.paint(state)
    assert_eq(#state.drawn, 0, "a float above the preview does")
    vim.api.nvim_win_close(high, true)

    vim.api.nvim_ui_send = real_send
    text_size.detach(state)
    vim.api.nvim_win_close(pwin, true)
    vim.api.nvim_buf_delete(fbuf, { force = true })
    vim.api.nvim_buf_delete(buf, { force = true })
  end)
  text_size.setup { enabled = false }
end

-- Erasing a block covers every row of it, in the given background: Kitty leaves
-- the heading's background on the rows below the first, and Neovim does not
-- redraw them when it has a blank line there before and after.
do
  local with_icon = { p = { width = 18, scale = 2 }, row = 8, col = 6, icon_col = 3 }
  assert_eq(
    text_size._erase_blocks({ with_icon }, "<bg>"),
    "\x1b7<bg>\x1b[8;6H\x1b[18X\x1b[8;3H\x1b[2X\x1b[9;3H\x1b[21X\x1b8",
    "both rows, and the separator on the lower one"
  )
  local plain = { p = { width = 4, scale = 2 }, row = 1, col = 1 }
  assert_eq(
    text_size._erase_blocks({ plain }, "<bg>"),
    "\x1b7<bg>\x1b[1;1H\x1b[4X\x1b[2;1H\x1b[4X\x1b8",
    "without an icon"
  )
  assert_eq(text_size._erase_blocks({}, "<bg>"), "", "nothing drawn, nothing sent")
end

-- Scroll an enlarged heading completely off screen. Neither its own color nor
-- the cursor line should tint the blank rows that replace it.
with_support(true, function()
  text_size.setup { enabled = true }
  local saved, send = {}, vim.api.nvim_ui_send
  for _, name in ipairs { "Normal", "NormalFloat", "MdRenderH1", "CursorLine" } do
    saved[name] = vim.api.nvim_get_hl(0, { name = name })
  end
  vim.api.nvim_set_hl(0, "MdRenderH1", { bg = 0x337799 })
  vim.api.nvim_set_hl(0, "CursorLine", { fg = 0xffffff, bg = 0xcc3300 })
  local writes = {}
  vim.api.nvim_ui_send = function(bytes)
    writes[#writes + 1] = bytes
  end

  local function check(float, normal, floating, expected, mode)
    local source = vim.api.nvim_get_current_win()
    local source_hl = vim.wo[source].winhighlight
    local cursorline = mode == "cursorline"
    vim.api.nvim_set_hl(0, "Normal", { bg = normal })
    vim.api.nvim_set_hl(0, "NormalFloat", { bg = floating })
    local out = render({ "Intro", "", "# Title", "", "Body" }, {
      max_width = 40,
      indent = "  ",
      heading_normal = float and "NormalFloat" or "Normal",
    })
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, vim.list_extend(out.lines, vim.fn["repeat"]({ "" }, 100)))
    local win = vim.api.nvim_open_win(
      buf,
      true,
      float and { relative = "editor", row = 2, col = 4, width = 44, height = 8, border = "single" }
        or { split = "below" }
    )
    vim.wo[win].cursorline, vim.wo[win].cursorlineopt = cursorline, "line"
    vim.cmd "redraw!"
    local state = text_size.attach(win, out)
    text_size.paint(state)
    local p = out.text_placements[1]
    local title = "48;2;51;119;153m\27]66;s=2;Title"
    assert_true(writes[#writes]:find(title, 1, true), "heading text keeps its own background")
    if cursorline then
      vim.api.nvim_win_set_cursor(win, { p.line + 2, 0 })
      text_size.paint(state)
      assert_true(writes[#writes]:find("48;2;204;51;0m\27]66;", 1, true), "the lower margin uses CursorLine")
      assert_eq(state.cursorline_peer.row, p.line, "the band covers the upper row too")
    elseif mode == "inactive" then
      -- Cursor sync can scroll the preview while the source has its own colors.
      vim.wo[source].winhighlight = "Normal:CursorLine,NormalFloat:CursorLine"
      vim.api.nvim_set_current_win(source)
      vim.cmd "redraw!"
      text_size.paint(state)
      assert_eq(vim.api.nvim_get_current_win(), source, "the source keeps focus during a preview paint")
    end
    local d = state.drawn[1]

    writes = {}
    vim.api.nvim_win_call(win, function()
      vim.cmd "normal! 60Gzt"
    end)
    vim.cmd "redraw"
    assert_eq(vim.fn.screenpos(win, p.line + 1, p.col + 1).row, 0, "the old anchor is off screen")
    local function erase(row)
      return string.format("\27[%d;%dH\27[%dX", row, d.col, p.width)
    end
    assert_eq(
      table.concat(writes),
      "\0277" .. expected .. erase(d.row) .. erase(d.row + 1) .. "\0278",
      "erase only the previous heading cells in the window background"
    )
    text_size.paint(state)
    assert_eq(state.cursorline_peer, nil, "the cursor line extension retires after a scroll")
    if mode == "inactive" then
      vim.wo[source].winhighlight = source_hl
      vim.api.nvim_set_current_win(win)
    end
    vim.cmd "normal! gg"
    text_size.paint(state)
    assert_true(writes[#writes]:find(title, 1, true), "scrolling back restores both title and heading color")
    vim.wo[win].winhighlight = float and "NormalFloat:Special" or "Normal:Special"
    text_size.paint(state)
    assert_eq(#state.drawn, 0, "custom window colors still use Neovim text")
    text_size.detach(state)
    vim.api.nvim_win_close(win, true)
    vim.api.nvim_buf_delete(buf, { force = true })
  end

  check(false, 0x102030, 0x405060, "\27[0;48;2;16;32;48m")
  check(true, 0x102030, 0x405060, "\27[0;48;2;64;80;96m", "cursorline")
  check(true, 0x102030, nil, "\27[0;48;2;16;32;48m")
  check(false, nil, 0x405060, "\27[0m", "cursorline")
  check(false, 0x102030, 0x405060, "\27[0;48;2;16;32;48m", "inactive")
  check(true, 0x102030, 0x405060, "\27[0;48;2;64;80;96m", "inactive")
  for name, hl in pairs(saved) do
    vim.api.nvim_set_hl(0, name, hl)
  end
  vim.api.nvim_ui_send = send
  text_size.setup { enabled = false }
end)

print(string.format("\ntext_size_test: %d passed, %d failed", pass_count, fail_count))
if fail_count > 0 then os.exit(1) end
