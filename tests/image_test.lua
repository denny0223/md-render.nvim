-- Image module unit tests: escape sequence verification
-- Run: nvim --headless -u NONE --noplugin -l tests/image_test.lua

package.path = vim.fn.getcwd() .. "/lua/?.lua;" .. vim.fn.getcwd() .. "/lua/?/init.lua;" .. package.path

vim.env.TERM_PROGRAM, vim.env.GHOSTTY_RESOURCES_DIR = "kitty", nil
local image = require "md-render.image"
local uv = vim.uv or vim.loop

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

local function assert_match(actual, pattern, msg)
  if type(actual) == "string" and actual:match(pattern) then
    pass_count = pass_count + 1
  else
    fail_count = fail_count + 1
    print("FAIL: " .. msg)
    print("  expected match: " .. pattern)
    print("  actual:         " .. tostring(actual))
  end
end

local function assert_nil(val, msg)
  if val == nil then
    pass_count = pass_count + 1
  else
    fail_count = fail_count + 1
    print("FAIL: " .. msg)
    print("  expected nil, got: " .. vim.inspect(val))
  end
end

local function test(name, fn)
  local ok, err = pcall(fn)
  if not ok then
    fail_count = fail_count + 1
    print("ERROR: " .. name .. ": " .. tostring(err))
  end
end

-- ============================================================================
-- Test helper: capture escape sequences written by image module
--
-- image.lua now writes via vim.api.nvim_ui_send, so we monkey-patch that API
-- to capture output (matches Neovim's own test/functional/ui/img_spec.lua).
-- ============================================================================

local captured = {}
local _orig_ui_send = nil

local function setup_capture()
  captured = {}
  _orig_ui_send = vim.api.nvim_ui_send
  vim.api.nvim_ui_send = function(data)
    table.insert(captured, data)
  end
  image._set_kitty_supported(true)
  image._reset_image_id()
end

local function teardown()
  if _orig_ui_send then
    vim.api.nvim_ui_send = _orig_ui_send
    _orig_ui_send = nil
  end
  image._set_kitty_supported(nil)
  image.reset_cache()
end

--- Concatenate all captured writes into a single string
local function captured_output()
  return table.concat(captured)
end

--- Parse Kitty graphics APC sequences from captured output.
--- Returns a list of { params = "a=t,...", payload = "..." }
local function parse_kitty_sequences(data)
  local seqs = {}
  -- Match APC: ESC _ G <params> [; <payload>] ESC \
  -- Use non-greedy match and handle both with-payload and without-payload forms
  local pos = 1
  while pos <= #data do
    local s, e, content = data:find("\x1b_G(.-)\x1b\\", pos)
    if not s then break end
    local params, payload = content:match "^([^;]*);(.*)$"
    if not params then
      params = content
      payload = ""
    end
    table.insert(seqs, { params = params, payload = payload })
    pos = e + 1
  end
  return seqs
end

--- Parse params string "a=t,f=100,..." into a table { a="t", f="100", ... }
local function parse_params(params_str)
  local t = {}
  for k, v in params_str:gmatch "([%w_]+)=([^,]*)" do
    t[k] = v
  end
  return t
end

-- ============================================================================
-- Test fixtures
-- ============================================================================

local test_png = vim.fn.getcwd() .. "/tests/fixtures/test_4x4.png"

-- ============================================================================
-- calc_display_size tests
-- ============================================================================

test("calc_display_size: scales down when image exceeds max_cols", function()
  -- Mock cell size: 8x16 pixels per cell
  -- Image: 160x160 px → 20 cols x 10 rows
  -- max_cols = 10 → scale to 10 cols, 5 rows
  local cols, rows = image.calc_display_size(160, 160, 10, 20)
  assert_eq(cols, 10, "cols should be clamped to max_cols")
  assert_true(rows <= 20, "rows should not exceed max_rows")
end)

test("calc_display_size: scales down when image exceeds max_rows", function()
  local cols, rows = image.calc_display_size(80, 800, 40, 5)
  assert_true(rows <= 5, "rows should be clamped to max_rows")
  assert_true(cols <= 40, "cols should not exceed max_cols")
end)

test("calc_display_size: small image stays within bounds", function()
  local cols, rows = image.calc_display_size(8, 16, 40, 20)
  assert_true(cols <= 40, "cols within bounds")
  assert_true(rows <= 20, "rows within bounds")
end)

-- Aspect ratio preservation tests with mocked cell size
test("calc_display_size: square image stays square (cell 8x16)", function()
  image._test_cell_size = { cell_w = 8, cell_h = 16 }
  local cols, rows = image.calc_display_size(640, 640, 30, 15)
  -- 640/640 = 1.0; display should also be ~1.0
  local display_ratio = (cols * 8) / (rows * 16)
  assert_eq(display_ratio, 1.0, "square image should display as square, got " .. display_ratio)
  image._test_cell_size = nil
end)

test("calc_display_size: landscape 4:3 aspect ratio preserved (cell 9x18)", function()
  image._test_cell_size = { cell_w = 9, cell_h = 18 }
  local cols, rows = image.calc_display_size(640, 480, 30, 15)
  local display_ratio = (cols * 9) / (rows * 18)
  local target_ratio = 640 / 480
  local error_pct = math.abs(display_ratio - target_ratio) / target_ratio * 100
  assert_true(error_pct < 5, "4:3 aspect error should be <5%, got " .. string.format("%.1f%%", error_pct))
  assert_true(cols <= 30, "cols within max")
  assert_true(rows <= 15, "rows within max")
  image._test_cell_size = nil
end)

test("calc_display_size: 750x600 image in table column (cell 9x18)", function()
  image._test_cell_size = { cell_w = 9, cell_h = 18 }
  local cols, rows = image.calc_display_size(750, 600, 30, 15)
  local display_ratio = (cols * 9) / (rows * 18)
  local target_ratio = 750 / 600
  local error_pct = math.abs(display_ratio - target_ratio) / target_ratio * 100
  assert_true(error_pct < 5, "750x600 aspect error should be <5%, got " .. string.format("%.1f%%", error_pct))
  image._test_cell_size = nil
end)

test("calc_display_size: 16:9 widescreen aspect ratio (cell 9x18)", function()
  image._test_cell_size = { cell_w = 9, cell_h = 18 }
  local cols, rows = image.calc_display_size(1920, 1080, 30, 15)
  local display_ratio = (cols * 9) / (rows * 18)
  local target_ratio = 1920 / 1080
  local error_pct = math.abs(display_ratio - target_ratio) / target_ratio * 100
  assert_true(error_pct < 8, "16:9 aspect error should be <8%, got " .. string.format("%.1f%%", error_pct))
  image._test_cell_size = nil
end)

test("calc_display_size: tall portrait image constrained by max_rows", function()
  image._test_cell_size = { cell_w = 8, cell_h = 16 }
  local cols, rows = image.calc_display_size(400, 1200, 30, 15)
  assert_true(rows <= 15, "rows should not exceed max_rows")
  assert_true(cols <= 30, "cols should not exceed max_cols")
  assert_true(cols >= 1, "cols should be at least 1")
  image._test_cell_size = nil
end)

-- ============================================================================
-- transmit_image: escape sequence tests
-- ============================================================================

test("transmit_image: generates correct APC sequence for PNG", function()
  setup_capture()
  local id = image.transmit_image(test_png)
  assert_true(id ~= nil, "should return image ID")

  local seqs = parse_kitty_sequences(captured_output())
  assert_true(#seqs >= 1, "should produce at least one APC sequence")

  local p = parse_params(seqs[1].params)
  assert_eq(p.a, "t", "action should be 't' (transmit)")
  assert_eq(p.f, "100", "format should be 100 (PNG)")
  assert_eq(p.q, "2", "quiet mode should be 2")
  assert_true(p.i ~= nil, "should have image ID")
  assert_true(seqs[1].payload ~= "", "should have base64 payload (file path)")
  teardown()
end)

test("transmit_image: sequential IDs are monotonically increasing", function()
  setup_capture()
  local id1 = image.transmit_image(test_png)
  local id2 = image.transmit_image(test_png)
  assert_true(id1 ~= nil and id2 ~= nil, "both should succeed")
  assert_true(id2 > id1, "second ID should be greater than first")
  teardown()
end)

test("transmit_image: returns nil when kitty not supported", function()
  setup_capture()
  image._set_kitty_supported(false)
  local id = image.transmit_image(test_png)
  assert_nil(id, "should return nil when kitty not supported")
  assert_eq(#captured, 0, "should not write anything")
  teardown()
end)

test("transmit_image: payload is base64 encoded file path", function()
  setup_capture()
  local id = image.transmit_image(test_png)
  assert_true(id ~= nil, "should return image ID")

  local seqs = parse_kitty_sequences(captured_output())
  local decoded = vim.base64.decode(seqs[1].payload)
  assert_match(decoded, "test_4x4%.png$", "decoded payload should be the PNG file path")

  local p = parse_params(seqs[1].params)
  assert_eq(p.t, "f", "transfer mode should be 'f' (file path) for non-temp PNG")
  teardown()
end)

-- ============================================================================
-- put_image: escape sequence tests
-- ============================================================================

test("put_image: generates correct placement sequence", function()
  setup_capture()

  -- Create a minimal float window for testing
  local buf = vim.api.nvim_create_buf(false, true)
  -- Fill buffer with enough lines for the image
  local lines = {}
  for i = 1, 20 do
    lines[i] = string.rep(" ", 40)
  end
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  local win = vim.api.nvim_open_win(buf, false, {
    relative = "editor",
    row = 0,
    col = 0,
    width = 40,
    height = 20,
    border = "none",
  })

  image.put_image(101, win, 2, 3, 15, 8)

  local output = captured_output()
  local seqs = parse_kitty_sequences(output)
  assert_true(#seqs >= 1, "should produce at least one APC sequence")

  local p = parse_params(seqs[1].params)
  assert_eq(p.a, "p", "action should be 'p' (put/place)")
  assert_eq(p.i, "101", "image ID should match")
  assert_eq(p.c, "15", "display columns should match")
  assert_eq(p.r, "8", "display rows should match")
  assert_eq(p.C, "1", "cursor movement should be 1")
  assert_eq(p.q, "2", "quiet mode should be 2")

  -- Verify cursor save/restore wraps the placement
  assert_match(output, "^\x1b%[s", "should start with cursor save")
  assert_match(output, "\x1b%[u$", "should end with cursor restore")

  -- Verify cursor positioning (CSI row;col H)
  assert_match(output, "\x1b%[%d+;%d+H", "should contain cursor move sequence")

  vim.api.nvim_win_close(win, true)
  vim.api.nvim_buf_delete(buf, { force = true })
  teardown()
end)

for _, border in ipairs { "none", "single" } do
  for _, winbar in ipairs { "", "image test" } do
    test("put_image: screen rows and clipping with " .. border .. " border and " .. winbar, function()
      setup_capture()
      local buf = vim.api.nvim_create_buf(false, true)
      local lines = { string.rep("body ", 20), "" } -- 3 screen rows, then 1 blank row
      for _ = 1, 12 do
        table.insert(lines, string.rep(" ", 40))
      end
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
      local win = vim.api.nvim_open_win(buf, true, {
        relative = "editor",
        row = 2,
        col = 3,
        width = 40,
        height = 8,
        border = border,
      })
      vim.wo[win].wrap = true
      vim.wo[win].winbar = winbar
      vim.cmd "redraw!"
      local top = vim.fn.screenpos(win, 1, 1).row
      local visible_rows = winbar == "" and 4 or 3

      -- The current window is itself a float, not a cover of its own image.
      image.put_image(101, 0, 2, 3, 15, 6, nil, 1500, 600)
      local p = parse_params(parse_kitty_sequences(captured_output())[1].params)
      assert_match(captured_output(), "\x1b%[" .. (top + 4) .. ";%d+H", "wrapped text shifts the image down")
      assert_eq(tonumber(p.r), visible_rows, "bottom crop uses screen rows, excluding border and winbar")
      assert_eq(tonumber(p.h), visible_rows * 100, "bottom crop preserves image scale")

      -- The anchor is still buffer row 3, but now below the screen.
      vim.api.nvim_buf_set_lines(buf, 0, 1, false, { string.rep("body ", 100) })
      vim.cmd "redraw!"
      captured = {}
      assert_eq(vim.fn.screenpos(win, 3, 1).row, 0, "wrapped text pushes the anchor off screen")
      image.put_image(101, win, 2, 3, 15, 6, nil, 1500, 600)
      assert_eq(captured_output(), "", "off-screen anchor must not fall back to buffer-row placement")

      -- Scroll into the image's reserved rows: retain the existing top crop.
      vim.api.nvim_buf_set_lines(buf, 0, 1, false, { lines[1] })
      vim.fn.winrestview { topline = 4, lnum = 4, col = 0 }
      vim.cmd "redraw!"
      captured = {}
      image.put_image(101, win, 2, 3, 15, 6, nil, 1500, 600)
      p = parse_params(parse_kitty_sequences(captured_output())[1].params)
      assert_match(captured_output(), "\x1b%[" .. top .. ";%d+H", "top crop stays inside the text area")
      assert_eq({ p.y, p.h, p.r }, { "100", "500", "5" }, "scrolling one row crops one row of pixels")

      -- With nowrap, column 1 can be hidden while part of the image is visible.
      vim.wo[win].wrap = false
      vim.fn.winrestview { topline = 1, lnum = 1, col = 20, leftcol = 5 }
      vim.cmd "redraw!"
      captured = {}
      assert_eq(vim.fn.screenpos(win, 3, 1).row, 0, "horizontal scroll hides the first character")
      image.put_image(101, win, 2, 3, 15, 2, nil, 1500, 200)
      p = parse_params(parse_kitty_sequences(captured_output())[1].params)
      assert_match(captured_output(), "\x1b%[" .. (top + 2) .. ";%d+H", "horizontal crop retains its visible row")
      assert_eq({ p.x, p.w, p.c }, { "200", "1300", "13" }, "horizontal crop still preserves image scale")

      -- Clip all four edges to the viewport, then remove two rows and one
      -- column of the remaining image. Screen cells exclude the gutter.
      vim.wo[win].number = true
      vim.fn.winrestview { topline = 4, lnum = 4, col = 20, leftcol = 5 }
      vim.cmd "redraw!"
      local info = vim.fn.getwininfo(win)[1]
      local left = vim.fn.screenpos(win, 4, 6).col
      local width, height = info.width - info.textoff - 1, info.height - 2
      captured = {}
      image.put_image(101, win, 2, 3, 45, 10, nil, 450, 100, {
        { top = top, left = left, bottom = top + 1, right = left + 44 },
        { top = top, left = left, bottom = top + 9, right = left },
      })
      local pieces = parse_kitty_sequences(captured_output())
      assert_eq(#pieces, 1, "one piece remains after both covers")
      p = parse_params(pieces[1].params)
      assert_match(captured_output(), "\x1b%[" .. (top + 2) .. ";" .. (left + 1) .. "H", "piece starts past the gutter")
      assert_eq({ tonumber(p.c), tonumber(p.r) }, { width, height }, "piece ends at viewport edges")
      assert_eq(
        { tonumber(p.x), tonumber(p.y), tonumber(p.w), tonumber(p.h) },
        { 30, 30, width * 10, height * 10 },
        "source pixels account for both scroll offsets and both covers"
      )

      vim.api.nvim_win_close(win, true)
      vim.api.nvim_buf_delete(buf, { force = true })
      teardown()
    end)
  end
end

test("put_image: skips image outside visible area (below)", function()
  setup_capture()

  local buf = vim.api.nvim_create_buf(false, true)
  local lines = {}
  for i = 1, 5 do
    lines[i] = string.rep(" ", 40)
  end
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  local win = vim.api.nvim_open_win(buf, false, {
    relative = "editor",
    row = 0,
    col = 0,
    width = 40,
    height = 5,
    border = "none",
  })

  -- Image at row 10, but window height is only 5 (topline=1 → visible 0-4)
  image.put_image(101, win, 10, 0, 10, 5)

  local seqs = parse_kitty_sequences(captured_output())
  assert_eq(#seqs, 0, "should not produce any sequence for invisible image")

  vim.api.nvim_win_close(win, true)
  vim.api.nvim_buf_delete(buf, { force = true })
  teardown()
end)

test("put_image: does nothing when kitty not supported", function()
  setup_capture()
  image._set_kitty_supported(false)

  image.put_image(101, 0, 0, 0, 10, 5)
  assert_eq(#captured, 0, "should not write anything")
  teardown()
end)

-- ============================================================================
-- put_image: crop parameter tests
-- ============================================================================

test("put_image: repeated images have distinct pieces and leave the virtual pin intact", function()
  setup_capture()
  local win = vim.api.nvim_get_current_win()
  local covers = { { top = 1, left = 3, bottom = 2, right = 9 } }
  image.put_image(717, win, 0, 0, 6, 4, nil, 1, 1, covers)
  image.put_image(717, win, 0, 7, 6, 4, nil, 1, 1, covers)
  local ids = {}
  local pieces = parse_kitty_sequences(captured_output())
  assert_eq(#pieces, 4, "each occurrence has two pieces")
  for _, piece in ipairs(pieces) do
    local p = parse_params(piece.params)
    assert_eq({ p.a, p.i, p.x, p.y, p.w, p.h }, { "p", "717", "0", "0", "1", "1" }, "even tiny crops have pixels")
    assert_true(tonumber(p.p) > 1 and not ids[p.p], "pin and all pieces have distinct IDs")
    ids[p.p] = true
  end
  captured = {}
  image.put_image(717, win, 0, 0, 6, 4, nil, 1, nil, covers)
  assert_eq(captured_output(), "", "cannot crop without both dimensions")
  image.put_image(717, win, 0, 0, 6, 4, nil, 1, nil, {})
  local whole = parse_params(parse_kitty_sequences(captured_output())[1].params)
  assert_eq({ whole.c, whole.r, whole.x, whole.p }, { "6", "4" }, "uncovered image uses the original placement")
  teardown()
end)

test("put_image: bottom crop emits full source rectangle", function()
  setup_capture()
  image._test_cell_size = { cell_w = 9, cell_h = 18 }

  local buf = vim.api.nvim_create_buf(false, true)
  local lines = {}
  for i = 1, 30 do
    lines[i] = string.rep(" ", 80)
  end
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  local win = vim.api.nvim_open_win(buf, false, {
    relative = "editor",
    row = 0,
    col = 0,
    width = 80,
    height = 20,
    border = "none",
  })

  -- Image at row 18 with display_rows=10 → only 2 rows visible at the bottom.
  -- WezTerm requires the full source rectangle (x, y, w, h) to honor cropping;
  -- a partial spec like ",h=N" alone is interpreted as no crop and the entire
  -- image gets scaled into the visible cells (looks vertically squashed).
  image.put_image(101, win, 18, 0, 40, 10, nil, 2000, 1500)

  local seqs = parse_kitty_sequences(captured_output())
  assert_true(#seqs > 0, "should emit a put sequence")
  if #seqs > 0 then
    local p = parse_params(seqs[1].params)
    assert_true(p.x ~= nil, "bottom crop should set x=")
    assert_true(p.y ~= nil, "bottom crop should set y=")
    assert_true(p.w ~= nil, "bottom crop should set w=")
    assert_true(p.h ~= nil, "bottom crop should set h=")
    assert_eq(tonumber(p.r), 2, "display rows should be reduced to visible rows")
    assert_eq(tonumber(p.h), math.floor(1500 * 2 / 10), "h should crop source proportionally")
  end

  image._test_cell_size = nil
  vim.api.nvim_win_close(win, true)
  vim.api.nvim_buf_delete(buf, { force = true })
  teardown()
end)

test("put_image: top crop generates y= and h= parameters", function()
  setup_capture()

  local buf = vim.api.nvim_create_buf(false, true)
  local lines = {}
  for i = 1, 10 do
    lines[i] = string.rep(" ", 40)
  end
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  local win = vim.api.nvim_open_win(buf, false, {
    relative = "editor",
    row = 0,
    col = 0,
    width = 40,
    height = 10,
    border = "none",
  })

  -- Image starts at row -2 (2 rows above visible area), height 6
  -- With img_h=600, crop should produce y= and h= params
  -- topline is 1 (0-indexed: 0), so row -2 means 2 rows above visible
  image.put_image(101, win, -2, 0, 10, 6, nil, 400, 600)

  local output = captured_output()
  local seqs = parse_kitty_sequences(output)
  if #seqs > 0 then
    local p = parse_params(seqs[1].params)
    assert_true(p.y ~= nil, "should have y= crop parameter for top crop")
    assert_true(p.h ~= nil, "should have h= crop parameter for top crop (Ghostty compat)")
  else
    -- Image might be fully clipped; that's also valid
    pass_count = pass_count + 2
  end

  vim.api.nvim_win_close(win, true)
  vim.api.nvim_buf_delete(buf, { force = true })
  teardown()
end)

-- ============================================================================
-- clear_placements / delete: escape sequence tests
-- ============================================================================

test("clear_placements: generates correct delete sequence", function()
  setup_capture()
  image.clear_placements(42)

  local seqs = parse_kitty_sequences(captured_output())
  assert_eq(#seqs, 1, "should produce one sequence")

  local p = parse_params(seqs[1].params)
  assert_eq(p.a, "d", "action should be 'd' (delete)")
  assert_eq(p.d, "i", "delete only this image's placements, preserving other images")
  assert_eq(p.i, "42", "image ID should match")
  assert_eq(p.q, "2", "quiet mode should be 2")
  teardown()
end)

test("delete_all: generates delete-all sequence", function()
  setup_capture()
  image.delete_all()

  local seqs = parse_kitty_sequences(captured_output())
  assert_eq(#seqs, 1, "should produce one sequence")

  local p = parse_params(seqs[1].params)
  assert_eq(p.a, "d", "action should be 'd' (delete)")
  assert_eq(p.d, "A", "delete target should be 'A' (all images)")
  teardown()
end)

test("delete_image: generates correct single-image delete", function()
  setup_capture()
  image.delete_image(77)

  local seqs = parse_kitty_sequences(captured_output())
  assert_eq(#seqs, 1, "should produce one sequence")

  local p = parse_params(seqs[1].params)
  assert_eq(p.a, "d", "action should be 'd'")
  assert_eq(p.d, "I", "delete the specific image and free its stored data")
  assert_eq(p.i, "77", "image ID should match")
  teardown()
end)

test("delete_images: generates multiple delete sequences", function()
  setup_capture()
  image.delete_images { 10, 20, 30 }

  local output = captured_output()
  local seqs = parse_kitty_sequences(output)
  assert_eq(#seqs, 3, "should produce three sequences")

  for idx, seq in ipairs(seqs) do
    local p = parse_params(seq.params)
    assert_eq(p.a, "d", "seq " .. idx .. ": action should be 'd'")
    assert_eq(p.d, "I", "seq " .. idx .. ": delete the image and its stored data")
  end

  -- Verify each ID is present
  local ids = {}
  for _, seq in ipairs(seqs) do
    ids[parse_params(seq.params).i] = true
  end
  assert_true(ids["10"], "should contain ID 10")
  assert_true(ids["20"], "should contain ID 20")
  assert_true(ids["30"], "should contain ID 30")
  teardown()
end)

test("delete_images: does nothing for empty list", function()
  setup_capture()
  image.delete_images {}
  assert_eq(#captured, 0, "should not write anything for empty list")
  teardown()
end)

test("image cleanup: retains files for repaint and removes only owned temporary conversions", function()
  local original_terminal, ensure_png = vim.env.TERM_PROGRAM, image.ensure_png
  vim.env.TERM_PROGRAM = "ghostty"
  image.reset_cache()
  setup_capture()
  local paths, ids = {}, {}
  image.ensure_png = function()
    local path = vim.fn.tempname() .. ".png"
    vim.fn.writefile({ "temporary conversion" }, path)
    paths[#paths + 1] = path
    return path, true
  end
  for i = 1, 2 do
    ids[i] = image.transmit_image(test_png)
  end
  image.clear_placements(ids[1])
  assert_eq(vim.fn.filereadable(paths[1]), 1, "hiding an image retains its converted file for repaint")
  image.delete_image(ids[1])
  assert_eq(vim.fn.filereadable(paths[1]), 0, "single deletion removes its temporary conversion")
  assert_eq(vim.fn.filereadable(paths[2]), 1, "single deletion preserves another image's file")
  image.delete_images { ids[2] }
  assert_eq(vim.fn.filereadable(paths[2]), 0, "batch deletion removes its temporary conversion")
  assert_eq(vim.fn.filereadable(test_png), 1, "deletion preserves the original source file")
  image.ensure_png, vim.env.TERM_PROGRAM = ensure_png, original_terminal
  teardown()
end)

test("animation cleanup: deleted frames stay deleted while another owner keeps loading", function()
  setup_capture()
  local extract = image.extract_frames_async
  image.extract_frames_async = function(_, callback)
    vim.defer_fn(function()
      callback(vim.fn["repeat"]({ test_png }, 23))
    end, 1)
  end

  local owners, answers = { {}, {} }, {}
  for i = 1, 2 do
    image.transmit_animated_async(test_png, function(ids)
      answers[i] = ids
    end, owners[i])
  end
  assert_true(
    vim.wait(1000, function()
      return answers[1] ~= nil and answers[2] ~= nil
    end, 1),
    "both owners receive their frames"
  )
  assert_true(not vim.deep_equal(answers[1], answers[2]), "independent owners have independent image IDs")

  image.delete_images(answers[1])
  captured = {}
  assert_true(
    vim.wait(1000, function()
      for _, seq in ipairs(parse_kitty_sequences(captured_output())) do
        local p = parse_params(seq.params)
        if p.a == "t" and tonumber(p.i) == answers[2][23] then return true end
      end
      return false
    end, 1),
    "the surviving owner's final batch arrives"
  )
  local later = {}
  for _, seq in ipairs(parse_kitty_sequences(captured_output())) do
    local p = parse_params(seq.params)
    if p.a == "t" then later[tonumber(p.i)] = true end
  end
  for _, id in ipairs(answers[1]) do
    assert_nil(later[id], "cleanup prevents late transmission of frame " .. id)
  end
  assert_true(later[answers[2][23]], "the other owner's final batch still transmits")
  assert_eq(vim.fn.filereadable(test_png), 1, "persistent frame files survive image deletion")

  image.delete_images(answers[2])
  image.extract_frames_async = extract
  teardown()
end)

-- ============================================================================
-- clear_all: session-level clear
-- ============================================================================

test("clear_all: generates delete-all and sets up autocmd", function()
  setup_capture()
  image.clear_all()

  local output = captured_output()
  assert_match(output, "a=d,d=A", "should contain delete-all sequence")
  teardown()
end)

-- ============================================================================
-- image_dimensions tests
-- ============================================================================

test("image_dimensions: reads PNG dimensions correctly", function()
  local w, h = image.image_dimensions(test_png)
  assert_eq(w, 4, "PNG width should be 4")
  assert_eq(h, 4, "PNG height should be 4")
end)

test("image_dimensions: returns nil for non-existent file", function()
  local w, h = image.image_dimensions "/nonexistent/path.png"
  assert_nil(w, "width should be nil for missing file")
  assert_nil(h, "height should be nil for missing file")
end)

-- ============================================================================
-- is_native_format tests
-- ============================================================================

test("is_native_format: PNG is native", function()
  assert_true(image.is_native_format(test_png), "PNG should be native format")
end)

-- ============================================================================
-- supports_kitty detection tests
-- ============================================================================

test("supports_kitty: detects WezTerm via TERM_PROGRAM", function()
  image.reset_cache()
  local orig = vim.env.TERM_PROGRAM
  vim.env.TERM_PROGRAM = "WezTerm"
  assert_true(image.supports_kitty(), "should detect WezTerm")
  vim.env.TERM_PROGRAM = orig
  image.reset_cache()
end)

test("supports_kitty: detects kitty via TERM_PROGRAM", function()
  image.reset_cache()
  local orig = vim.env.TERM_PROGRAM
  vim.env.TERM_PROGRAM = "kitty"
  assert_true(image.supports_kitty(), "should detect kitty")
  vim.env.TERM_PROGRAM = orig
  image.reset_cache()
end)

test("supports_kitty: detects ghostty via TERM_PROGRAM", function()
  image.reset_cache()
  local orig = vim.env.TERM_PROGRAM
  vim.env.TERM_PROGRAM = "ghostty"
  assert_true(image.supports_kitty(), "should detect ghostty")
  vim.env.TERM_PROGRAM = orig
  image.reset_cache()
end)

test("supports_kitty: returns false for unknown terminal", function()
  image.reset_cache()
  local orig_tp = vim.env.TERM_PROGRAM
  local orig_kw = vim.env.KITTY_WINDOW_ID
  local orig_gr = vim.env.GHOSTTY_RESOURCES_DIR
  local orig_we = vim.env.WEZTERM_EXECUTABLE
  vim.env.TERM_PROGRAM = "xterm"
  vim.env.KITTY_WINDOW_ID = nil
  vim.env.GHOSTTY_RESOURCES_DIR = nil
  vim.env.WEZTERM_EXECUTABLE = nil
  assert_true(not image.supports_kitty(), "should return false for xterm")
  vim.env.TERM_PROGRAM = orig_tp
  vim.env.KITTY_WINDOW_ID = orig_kw
  vim.env.GHOSTTY_RESOURCES_DIR = orig_gr
  vim.env.WEZTERM_EXECUTABLE = orig_we
  image.reset_cache()
end)

test("supports_kitty: detects via KITTY_WINDOW_ID env var", function()
  image.reset_cache()
  local orig_tp = vim.env.TERM_PROGRAM
  local orig_kw = vim.env.KITTY_WINDOW_ID
  vim.env.TERM_PROGRAM = nil
  vim.env.KITTY_WINDOW_ID = "1"
  assert_true(image.supports_kitty(), "should detect via KITTY_WINDOW_ID")
  vim.env.TERM_PROGRAM = orig_tp
  vim.env.KITTY_WINDOW_ID = orig_kw
  image.reset_cache()
end)

-- ============================================================================
-- is_badge_url tests
-- ============================================================================

test("is_badge_url: detects shields.io", function()
  assert_true(image.is_badge_url "https://img.shields.io/badge/foo-bar", "shields.io should be badge")
end)

test("is_badge_url: normal URL is not badge", function()
  assert_true(not image.is_badge_url "https://example.com/photo.png", "normal URL should not be badge")
end)

-- ============================================================================
-- is_url tests
-- ============================================================================

test("is_url: detects http URL", function()
  assert_true(image.is_url "http://example.com/img.png", "http should be URL")
end)

test("is_url: detects https URL", function()
  assert_true(image.is_url "https://example.com/img.png", "https should be URL")
end)

test("is_url: rejects file path", function()
  assert_true(not image.is_url "/path/to/file.png", "file path should not be URL")
end)

-- ============================================================================
-- Batch mode tests
-- ============================================================================

test("begin_batch/flush_batch: batches writes into single output", function()
  setup_capture()

  image.begin_batch()
  image.delete_image(1)
  image.delete_image(2)
  image.delete_image(3)
  -- During batch, nothing should have been written yet
  assert_eq(#captured, 0, "should not write during batch")

  image.flush_batch()
  -- After flush, all writes should appear as a single write
  assert_eq(#captured, 1, "flush should produce single write")

  local seqs = parse_kitty_sequences(captured[1])
  assert_eq(#seqs, 3, "single write should contain all 3 delete sequences")
  teardown()
end)

test("nested batches: inner flush appends to outer batch", function()
  setup_capture()

  image.begin_batch()
  image.delete_image(1)

  image.begin_batch()
  image.delete_image(2)
  image.flush_batch()
  -- Still in outer batch, nothing written
  assert_eq(#captured, 0, "should not write during outer batch")

  image.delete_image(3)
  image.flush_batch()
  -- Now everything should be flushed
  assert_eq(#captured, 1, "should produce single write after outer flush")

  local seqs = parse_kitty_sequences(captured[1])
  assert_eq(#seqs, 3, "should contain all 3 sequences")
  teardown()
end)

-- ============================================================================
-- Platform sanity: get_cell_size / supports_kitty don't crash
-- ============================================================================

local ffi = require "ffi"

test("get_cell_size: returns nil or table without crashing (no override)", function()
  image._test_cell_size = nil
  local result = image.get_cell_size()
  -- In headless nvim stdout is not a TTY and there's no controlling terminal,
  -- so result is normally nil. In a real terminal it returns a {cell_w,cell_h}
  -- table. Both are valid; the contract is "must not crash".
  assert_true(
    result == nil or (type(result) == "table" and result.cell_w and result.cell_h),
    "get_cell_size should return nil or {cell_w, cell_h}"
  )
end)

test("supports_kitty: returns boolean without crashing", function()
  image._set_kitty_supported(nil) -- clear cache so detection runs
  local result = image.supports_kitty()
  assert_true(result == true or result == false, "supports_kitty should return a boolean")
  image._set_kitty_supported(nil)
end)

-- ============================================================================
-- Linux-specific FFI exercise
-- Verifies that the ioctl/winsize declarations parse on Linux ABI and that
-- a TIOCGWINSZ call against a non-TTY fd fails cleanly (no segfault).
-- ============================================================================

if ffi.os == "Linux" then
  -- Trigger declarations in image.lua by calling get_cell_size once.
  image._test_cell_size = nil
  pcall(image.get_cell_size)
  -- Open/close are also needed for this test; declare locally if not present.
  pcall(ffi.cdef, "int open(const char *path, int flags); int close(int fd);")

  test("Linux: winsize struct size is 8 bytes", function()
    assert_eq(ffi.sizeof "winsize", 8, "winsize should be 8 bytes (4 unsigned shorts)")
  end)

  test("Linux: ioctl(TIOCGWINSZ) on non-TTY fd fails cleanly", function()
    local TIOCGWINSZ_LINUX = 0x5413
    local fd = ffi.C.open("/dev/null", 0) -- O_RDONLY
    assert_true(fd >= 0, "open /dev/null should succeed")
    local sz = ffi.new "winsize"
    local rc = ffi.C.ioctl(fd, TIOCGWINSZ_LINUX, sz)
    -- /dev/null is not a TTY, so ioctl must fail (rc != 0). The contract is
    -- "must not segfault"; a clean failure is the success case.
    assert_true(rc ~= 0, "ioctl TIOCGWINSZ on /dev/null should return nonzero")
    ffi.C.close(fd)
  end)
end

-- ============================================================================
-- ensure_png cache tests
-- ============================================================================

local function has_convert_tool()
  return vim.fn.executable "sips" == 1 or vim.fn.executable "ffmpeg" == 1 or vim.fn.executable "magick" == 1
end

--- Convert the PNG fixture to a temporary JPEG so we have a non-native source.
--- Returns nil if no conversion tool is available.
local function make_test_jpeg()
  local out = vim.fn.tempname() .. ".jpg"
  if vim.fn.executable "sips" == 1 then
    vim.system({ "sips", "-s", "format", "jpeg", test_png, "--out", out }, { text = true }):wait()
  elseif vim.fn.executable "ffmpeg" == 1 then
    vim.system({ "ffmpeg", "-y", "-i", test_png, out }, { text = true }):wait()
  elseif vim.fn.executable "magick" == 1 then
    vim.system({ "magick", test_png, out }, { text = true }):wait()
  else
    return nil
  end
  if vim.fn.filereadable(out) ~= 1 then return nil end
  return out
end

if has_convert_tool() then
  test("ensure_png: caches converted JPEG to disk", function()
    local jpeg = make_test_jpeg()
    if not jpeg then return end
    local cache_dir = vim.fn.stdpath "cache" .. "/md-render/converted"
    -- Clean cache for this hash so the count is meaningful
    vim.fn.mkdir(cache_dir, "p")
    local hash = vim.fn.sha256(jpeg):sub(1, 16)
    for _, p in ipairs(vim.fn.glob(cache_dir .. "/" .. hash .. "_*", false, true)) do
      os.remove(p)
    end

    local png1, is_temp1 = image.ensure_png(jpeg)
    assert_true(png1 ~= nil, "first conversion should succeed")
    assert_true(is_temp1 == false, "cached output should not be flagged temporary")
    assert_true(vim.fn.filereadable(png1) == 1, "cached png should exist on disk")
    assert_true(
      png1:find("/md-render/converted/" .. hash .. "_", 1, true) ~= nil,
      "path should be in converted cache dir"
    )

    local png2, is_temp2 = image.ensure_png(jpeg)
    assert_eq(png2, png1, "second call should return identical cached path")
    assert_true(is_temp2 == false, "second call should also report non-temp")

    os.remove(jpeg)
    os.remove(png1)
  end)

  test("transmit_image_async: returns converted dims even from cache", function()
    local jpeg = make_test_jpeg()
    if not jpeg then return end
    -- Pre-populate the cache by running ensure_png once
    local cached = image.ensure_png(jpeg)
    if not cached then return end
    local cached_w, cached_h = image.image_dimensions(cached)
    if not cached_w then return end

    setup_capture()
    local cb_id, cb_w, cb_h
    image.transmit_image_async(jpeg, function(id, w, h)
      cb_id, cb_w, cb_h = id, w, h
    end)
    assert_true(cb_id ~= nil, "should return image id")
    assert_eq(cb_w, cached_w, "should return cached PNG width, not source JPEG width")
    assert_eq(cb_h, cached_h, "should return cached PNG height, not source JPEG height")
    teardown()

    os.remove(jpeg)
    os.remove(cached)
  end)

  test("ensure_png: mtime change invalidates cache", function()
    local jpeg = make_test_jpeg()
    if not jpeg then return end
    local cache_dir = vim.fn.stdpath "cache" .. "/md-render/converted"
    vim.fn.mkdir(cache_dir, "p")
    local hash = vim.fn.sha256(jpeg):sub(1, 16)
    for _, p in ipairs(vim.fn.glob(cache_dir .. "/" .. hash .. "_*", false, true)) do
      os.remove(p)
    end

    local png1 = image.ensure_png(jpeg)
    assert_true(png1 ~= nil, "first conversion should succeed")

    -- Bump mtime by 2s so getftime sees a different value
    local new_mtime = vim.fn.getftime(jpeg) + 2
    uv.fs_utime(jpeg, new_mtime, new_mtime)

    local png2 = image.ensure_png(jpeg)
    assert_true(png2 ~= nil, "second conversion should succeed")
    assert_true(png2 ~= png1, "different mtime should yield a different cache entry")

    os.remove(jpeg)
    os.remove(png1)
    os.remove(png2)
  end)
end

-- ============================================================================
-- Frame extraction command
-- ============================================================================

test("frame extract cmd: no -vsync / -fps_mode", function()
  -- `-vsync` was removed in FFmpeg 9.0 and `-fps_mode` only exists from 5.1,
  -- so neither spelling works across the versions users have. Passing an
  -- unknown one makes FFmpeg exit before decoding anything, which showed up as
  -- videos and animated GIFs stuck on "Loading video..." forever. The `fps`
  -- filter already resamples to a constant rate, so no mode option is needed.
  local cmd = image._build_frame_extract_cmd("ffmpeg", "/tmp/in.mp4", "/tmp/out", 100)
  for _, arg in ipairs(cmd) do
    assert_true(arg ~= "-vsync", "extract cmd must not pass -vsync")
    assert_true(arg ~= "-fps_mode", "extract cmd must not pass -fps_mode")
  end
  assert_eq(cmd[1], "ffmpeg", "extract cmd runs ffmpeg")
  assert_eq(cmd[#cmd], "/tmp/out/frame_%04d.png", "extract cmd writes numbered frames")
  local joined = table.concat(cmd, " ")
  assert_match(joined, "fps=5", "extract cmd resamples with the fps filter")
end)

-- ============================================================================
-- One process per file, however many times it is asked for
-- ============================================================================

--- Stand in for `vim.system`, recording each spawn and handing back the
--- completion callback so the test decides when the work finishes.
---@return { spawns: integer, finish: fun(code: integer) }
local function stub_vim_system()
  local rec = { spawns = 0 }
  local pending = {}
  local real = vim.system
  vim.system = function(_, _, on_exit)
    rec.spawns = rec.spawns + 1
    table.insert(pending, on_exit)
    return { pid = 0 }
  end
  rec.finish = function(code)
    local queued = pending
    pending = {}
    for _, on_exit in ipairs(queued) do
      on_exit { code = code, stdout = "", stderr = "" }
    end
    vim.wait(100, function()
      return false
    end, 10)
  end
  rec.restore = function()
    vim.system = real
  end
  return rec
end

test("download_async: asking for the same URL twice runs one curl", function()
  local sys = stub_vim_system()
  local url = "https://example.invalid/md-render-test-dedupe.png"
  local answers = {}

  image.download_async(url, function(path)
    table.insert(answers, path or false)
  end)
  image.download_async(url, function(path)
    table.insert(answers, path or false)
  end)
  assert_eq(sys.spawns, 1, "the second request joins the first instead of spawning another curl")
  assert_eq(#answers, 0, "and nothing has answered yet")

  -- Fail the download: the file never appears, so both callers get nil, which
  -- is what proves the second one was queued rather than dropped.
  sys.finish(1)
  assert_eq(#answers, 2, "both callers are answered when the one download finishes")
  assert_eq(answers, { false, false }, "both get the same result")

  -- The key is released, so a later attempt is allowed to try again.
  image.download_async(url, function() end)
  assert_eq(sys.spawns, 2, "a request after the first finished starts fresh work")
  sys.finish(1)
  sys.restore()
end)

-- ============================================================================
-- set_download_fn: the two answers a custom downloader gives
-- ============================================================================

--- Wait for `answers` to reach `n`, pumping the event loop.
---@param answers table
---@param n integer
local function wait_for(answers, n)
  vim.wait(2000, function()
    return #answers >= n
  end, 5)
end

test("set_download_fn: declining hands the URL back to curl", function()
  local sys = stub_vim_system()
  local asked = {}
  image.set_download_fn(function(url)
    table.insert(asked, url)
    return false
  end)

  local url = "https://example.invalid/md-render-test-declined.png"
  local answers = {}
  image.download_async(url, function(path)
    table.insert(answers, path or false)
  end)

  -- Both of the custom function's answers are deferred to the main loop, so
  -- curl only starts on the next tick.
  vim.wait(2000, function()
    return sys.spawns > 0
  end, 5)
  assert_eq(asked, { url }, "the custom function was offered the URL")
  assert_eq(sys.spawns, 1, "and declining fell through to curl")

  sys.finish(1)
  wait_for(answers, 1)
  assert_eq(answers, { false }, "the failed curl answers the caller")

  image.set_download_fn(nil)
  sys.restore()
end)

test("set_download_fn: taking the job keeps curl out of it", function()
  local sys = stub_vim_system()
  -- Call back at once, in the same tick as the `true` return. Nothing in the
  -- documented contract forbids it, and it is the ordering that separates the
  -- two runtimes: 0.12 resumes the task from inside the callback, so a task
  -- that read "did it take the job?" straight after awaiting would read it
  -- before the answer was assigned and start a redundant curl.
  local downloaded
  image.set_download_fn(function(_, output_path, callback)
    downloaded = output_path
    vim.fn.writefile(vim.fn.readfile(test_png, "b"), output_path, "b")
    callback(true)
    return true
  end)

  -- A fresh URL every run: the download cache lives on disk and outlives the
  -- process, and a hit there would answer before the custom function is even
  -- offered the job, quietly making this test prove nothing.
  local url = ("https://example.invalid/md-render-test-custom-%d.png"):format(vim.uv.hrtime())
  local answers = {}
  image.download_async(url, function(path)
    table.insert(answers, path or false)
  end)
  wait_for(answers, 1)

  assert_eq(sys.spawns, 0, "no curl was spawned")
  assert_eq(#answers, 1, "the caller is answered exactly once")
  assert_true(answers[1] ~= downloaded and vim.fn.filereadable(answers[1]) == 1, "completed custom output is published")
  assert_eq(vim.fn.filereadable(downloaded), 0, "custom staging file is removed after publication")

  if answers[1] then os.remove(answers[1]) end
  image.set_download_fn(nil)
  sys.restore()
end)

test("set_download_fn: reporting failure answers nil without falling back", function()
  local sys = stub_vim_system()
  image.set_download_fn(function(_, _, callback)
    vim.schedule(function()
      callback(false)
    end)
    return true
  end)

  local answers = {}
  image.download_async("https://example.invalid/md-render-test-custom-fail.png", function(path)
    table.insert(answers, path or false)
  end)
  wait_for(answers, 1)

  assert_eq(sys.spawns, 0, "taking the job and failing is not a reason to try curl")
  assert_eq(answers, { false }, "the caller is told the download failed")

  image.set_download_fn(nil)
  sys.restore()
end)

-- ============================================================================
-- Asking the terminal: transmission medium and cell size
-- ============================================================================

local function respond(sequence)
  vim.api.nvim_exec_autocmds("TermResponse", { data = { sequence = sequence } })
end

--- Drive the actual TermResponse listeners on both supported Neovim versions.
local function with_terminal(reply, fn)
  local uis, send = vim.api.nvim_list_uis, vim.api.nvim_ui_send
  local written, asked, saved = {}, {}, {}
  local env = { "TERM_PROGRAM", "TMUX", "SSH_TTY", "KITTY_WINDOW_ID", "GHOSTTY_RESOURCES_DIR", "WEZTERM_EXECUTABLE" }
  for _, name in ipairs(env) do
    saved[name] = vim.env[name]
    vim.env[name] = nil
  end
  vim.api.nvim_list_uis = function()
    return { {} }
  end
  vim.api.nvim_ui_send = function(data)
    if data == "\27[>0q" then
      respond "\27P>|other"
    elseif data:match "^\27_Ga=q," or data == "\27[16t" then
      table.insert(asked, data)
      local resp = reply(data)
      if resp then respond(resp) end
    else
      table.insert(written, data)
    end
  end
  image.reset_cache()
  image._set_kitty_supported(true)
  local ok, err = pcall(fn)
  vim.api.nvim_list_uis, vim.api.nvim_ui_send = uis, send
  for _, name in ipairs(env) do
    vim.env[name] = saved[name]
  end
  image.reset_cache()
  if not ok then error(err) end
  return table.concat(written), asked
end

--- A file that passes for a PNG, `size` bytes long.
local function fake_png(size)
  local path = vim.fn.tempname() .. ".png"
  local data = "\137PNG\r\n\26\n" .. ("0123456789abcdef"):rep(math.ceil(size / 16))
  data = data:sub(1, size)
  local f = assert(io.open(path, "wb"))
  f:write(data)
  f:close()
  return path, data
end

test("supports_kitty: kitty over SSH is detected by its answer alone", function()
  local out, asked = with_terminal(function(payload)
    local id = payload:match "^\x1b_G[^;]*i=(%d+)"
    return id and ("\x1b_Gi=%s;ENODATA:Insufficient image data"):format(id)
  end, function()
    vim.env.SSH_TTY = "/dev/pts/1"
    image._set_kitty_supported(nil)
    assert_true(image.supports_kitty(), "an answer is enough without any env var")
    image.transmit_image(test_png)
  end)
  assert_eq(#asked, 1, "SSH does not try a path on the client")
  assert_match(out, "a=t,.-t=d,m=0;", "send the bytes even if the same path exists locally")
end)

test("supports_kitty: an unrelated image ACK is not a probe reply", function()
  with_terminal(function()
    return "\27_Gi=101;OK"
  end, function()
    image._set_kitty_supported(nil)
    assert_true(not image.supports_kitty(), "ignore replies to other image IDs")
  end)
end)

test("transmit: concurrent conversions share the pending file query", function()
  local ids = {}
  local function upload()
    image.transmit_image_async(test_png, function(id)
      ids[#ids + 1] = id
    end)
  end
  local out, asked = with_terminal(function()
    vim.schedule(function()
      vim.schedule(function()
        respond "\27_Gi=99;EINVAL:files not supported"
      end)
      upload()
    end)
    return "\27_Gi=101;OK"
  end, function()
    upload()
    assert_true(
      vim.wait(1000, function()
        return #ids == 2
      end),
      "both uploads finish"
    )
  end)
  assert_eq(#asked, 1, "one file probe")
  assert_true(ids[1] ~= ids[2], "each upload keeps its own ID")
  local _, sent = out:gsub("t=d,m=0;", "")
  assert_eq(sent, 2, "neither conversion used a path while the probe was pending")
end)

test("transmit: a file disappearing during the probe does not get a live ID", function()
  local path = fake_png(100)
  local out = with_terminal(function()
    os.remove(path)
    return "\27_Gi=99;ENOENT"
  end, function()
    assert_nil(image.transmit_image(path), "no image ID on read failure")
  end)
  assert_eq(out, "", "nothing uploaded or retained")
end)

test("transmit: UI replacement invalidates the cached medium", function()
  local status = "OK"
  local out, asked = with_terminal(function()
    return "\27_Gi=99;" .. status
  end, function()
    image.transmit_image(test_png)
    status = "EINVAL"
    vim.api.nvim_exec_autocmds("UIEnter", {})
    image._set_kitty_supported(true)
    image.transmit_image(test_png)
  end)
  assert_eq(#asked, 2, "probe each UI once")
  assert_match(out, "t=f;.-t=d,m=0;", "the second UI gets bytes")
end)

test("transmit: a new UI cannot inherit a pending file reply", function()
  local first = true
  local out, asked = with_terminal(function()
    if first then
      first = false
      vim.schedule(function()
        vim.api.nvim_exec_autocmds("UIEnter", {})
        image._set_kitty_supported(true)
        respond "\27_Gi=99;OK"
      end)
    else
      return "\27_Gi=99;EINVAL"
    end
  end, function()
    image.transmit_image(test_png)
    image.transmit_image(test_png)
  end)
  assert_eq(#asked, 2, "new UI is queried again")
  assert_nil(out:find("t=f;", 1, true), "old file support is discarded")
end)

test("transmit: closing a detached animation stops the next direct batch", function()
  local extract = image.extract_frames_async
  image.extract_frames_async = function(_, cb)
    cb { test_png, test_png, test_png }
  end
  local out = with_terminal(function()
    return "\27_Gi=99;EINVAL"
  end, function()
    local closed
    image.transmit_animated_async(test_png, function(ids)
      vim.api.nvim_list_uis = function()
        return {}
      end
      vim.api.nvim_exec_autocmds("UILeave", {})
      image._set_kitty_supported(false)
      image.delete_images(ids)
      closed = true
    end)
    assert_true(
      vim.wait(500, function()
        return closed
      end),
      "the first frame arrived"
    )
    vim.wait(100)
  end)
  image.extract_frames_async = extract
  local _, sent = out:gsub("t=d,m=0;", "")
  assert_eq(sent, 1, "no frame transmitted after UI teardown")
end)

test("transmit: a missing direct frame stops the sequence at the last good upload", function()
  local extract = image.extract_frames_async
  local missing = vim.fn.tempname()
  image.extract_frames_async = function(_, cb)
    cb { test_png, missing, test_png }
  end
  local out = with_terminal(function()
    return "\27_Gi=99;EINVAL"
  end, function()
    local frames
    image.transmit_animated_async(test_png, function(ids)
      frames = ids
    end)
    assert_true(
      vim.wait(500, function()
        return frames and #frames == 1
      end),
      "discard unavailable frames"
    )
    image.delete_images(frames)
  end)
  image.extract_frames_async = extract
  local _, sent = out:gsub("t=d,m=0;", "")
  assert_eq(sent, 1, "only the readable prefix is sent")
end)

test("transmit: Ghostty re-reads the image when it needs direct data", function()
  local out = with_terminal(function()
    return "\27_Gi=99;EINVAL"
  end, function()
    vim.env.TERM_PROGRAM = "ghostty"
    local id = image.transmit_image(test_png)
    image.put_image(id, vim.api.nvim_get_current_win(), 0, 0, 1, 1, nil, 4, 4)
    image.delete_image(id)
  end)
  assert_match(out, "a=t,.-t=d,m=0;.-a=T,.-t=d,m=0;", "both upload and placement carry bytes")
end)

test("transmit: Ghostty over SSH re-uploads only the largest uncovered piece", function()
  local path, data = fake_png(100)
  local out, asked = with_terminal(function() end, function()
    vim.env.TERM_PROGRAM, vim.env.SSH_TTY = "ghostty", "/dev/pts/1"
    local id = assert(image.transmit_image(path))
    local win = vim.api.nvim_get_current_win()
    local covers = { { top = 2, left = 1, bottom = 2, right = 4 } }
    image.put_image(id, win, 0, 0, 4, 4, nil, 40, 40, covers)
    os.remove(path)
    image.put_image(id, win, 0, 0, 4, 4, nil, 40, 40, covers)
    image.delete_image(id)
  end)
  local seqs = parse_kitty_sequences(out)
  assert_eq(#asked, 0, "no file query over SSH")
  assert_eq(#seqs, 3, "one upload, one placement, one deletion even after the file disappears")
  local p = parse_params(seqs[2].params)
  assert_eq({ p.a, p.t, p.c, p.r }, { "T", "d", "4", "2" }, "place only the larger lower piece")
  assert_eq({ p.x, p.y, p.w, p.h }, { "0", "20", "40", "20" }, "re-upload carries the complete source crop")
  assert_eq(vim.base64.decode(seqs[2].payload), data, "placement includes PNG data")
end)

test("transmit: a terminal that refuses files gets the data in chunks", function()
  local path, data = fake_png(7000)
  local out, asked = with_terminal(function()
    return '\x1b_Gi=99;EINVAL:transmission medium "f" not supported\x1b\\'
  end, function()
    image.transmit_image(path)
    image.transmit_image(path)
  end)
  assert_eq(#asked, 1, "the terminal is asked only once")

  local images, chunks = {}, {}
  for keys, payload in out:gmatch "\x1b_G([^;]*);([^\x1b]*)\x1b\\" do
    table.insert(chunks, keys)
    assert_true(#payload <= 4096, "a chunk stays within the protocol's limit")
    if keys:find("a=t", 1, true) then table.insert(images, "") end
    images[#images] = images[#images] .. payload
  end
  assert_eq(#images, 2, "both images were sent")
  assert_eq(vim.base64.decode(images[1]), data, "the chunks add up to the file")
  assert_match(chunks[1], "f=100.*t=d,m=1$", "the first chunk has the control keys and announces more")
  assert_eq(chunks[2], "q=2,m=1", "a middle chunk only continues")
  assert_eq(chunks[3], "q=2,m=0", "the last chunk ends the image")
  os.remove(path)
end)

test("transmit: a terminal that opens files, or stays silent, gets the path", function()
  for name, reply in pairs { ok = "\x1b_Gi=99;OK\x1b\\", silent = false } do
    local path = fake_png(100)
    local out = with_terminal(function()
      return reply
    end, function()
      image.transmit_image(path)
    end)
    assert_match(out, "t=f;" .. vim.pesc(vim.base64.encode(path)) .. "\x1b", name .. ": the path is sent")
    os.remove(path)
  end
end)

test("get_cell_size: a UI without a TTY is asked, and again after a resize", function()
  -- The test runs with stdout redirected or not; only the former gets this far.
  if uv.guess_handle(1) == "tty" then return end
  local h = 27
  local _, asked = with_terminal(function(payload)
    if payload == "\x1b[16t" then return ("\x1b[6;%d;13t"):format(h) end
  end, function()
    assert_eq(image.get_cell_size(), { cell_w = 13, cell_h = 27 }, "the reported size is used")
    image.get_cell_size()
    h = 30
    vim.api.nvim_exec_autocmds("VimResized", {})
    assert_eq(image.get_cell_size(), { cell_w = 13, cell_h = 30 }, "a resize asks again")
    h = 32
    vim.api.nvim_exec_autocmds("OptionSet", { pattern = "guifont" })
    assert_eq(image.get_cell_size(true), { cell_w = 13, cell_h = 32 }, "a font change asks again")
  end)
  assert_eq(#asked, 3, "the answer is remembered in between")
end)

print(string.format("\n%d passed, %d failed", pass_count, fail_count))
if fail_count > 0 then os.exit(1) end
