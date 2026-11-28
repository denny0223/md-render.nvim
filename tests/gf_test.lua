-- Real parser -> render -> Session -> keyboard navigation.
-- Run: nvim --headless -u NONE --noplugin -i NONE -l tests/gf_test.lua
package.path = vim.fn.getcwd() .. "/lua/?.lua;" .. vim.fn.getcwd() .. "/lua/?/init.lua;" .. package.path

local preview = require "md-render.preview"
local links = require "md-render.links"
local image = require "md-render.image"
local root = vim.fn.tempname()
vim.fn.mkdir(root, "p")
-- Match buffer names when the temporary directory contains symlinks (macOS).
root = assert(vim.uv.fs_realpath(root))
vim.o.hidden = true
vim.o.swapfile = false
image._set_kitty_supported(true)
vim.api.nvim_ui_send = function() end
local puts = {}
local original_put = image.put_image
image.put_image = function(id, win, ...)
  puts[#puts + 1] = vim.api.nvim_win_get_buf(win)
  return original_put(id, win, ...)
end
local warnings = {}
vim.notify = function(message)
  warnings[#warnings + 1] = message
end
local checks = 0
local function eq(actual, expected, message)
  checks = checks + 1
  assert(vim.deep_equal(actual, expected), message .. ": " .. vim.inspect(actual) .. " ~= " .. vim.inspect(expected))
end
local function feed(keys)
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(keys, true, false, true), "x", false)
  vim.wait(30)
end
local function follow(url, at_top, key)
  local buf = vim.api.nvim_get_current_buf()
  local session = assert(preview._sessions[buf], "expected rendered Session")
  for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(buf, session.ns, 0, -1, { details = true })) do
    if mark[4].url == url then
      vim.api.nvim_win_set_cursor(0, { mark[2] + 1, mark[3] })
      if at_top then vim.fn.winrestview { lnum = mark[2] + 1, col = mark[3], topline = mark[2] } end
      local view = vim.fn.winsaveview()
      feed(key or "gf")
      return view
    end
  end
  error("missing rendered URL: " .. url)
end
local serial = 0
local function open(mode, lines, opts)
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    if vim.api.nvim_win_get_config(win).relative ~= "" then vim.api.nvim_win_close(win, true) end
  end
  vim.cmd "silent! tabonly!"
  vim.cmd "silent! only!"
  serial = serial + 1
  local dir = root .. "/" .. serial
  vim.fn.mkdir(dir, "p")
  vim.fn.writefile(lines, dir .. "/source.md")
  vim.cmd.edit(dir .. "/source.md")
  vim.bo.filetype = "markdown"
  vim.wo.number = true
  vim.wo.relativenumber = true
  vim.wo.list = true
  vim.wo.statusline = "editor status"
  vim.wo.winbar = "editor bar"
  local source, source_win = vim.api.nvim_get_current_buf(), vim.api.nvim_get_current_win()
  if mode == "float" then
    preview.show(opts)
  elseif mode == "tab" then
    preview.show_tab(opts)
  elseif mode == "pager" then
    preview.show_pager(opts)
  elseif mode == "split" then
    preview.split(opts)
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
      if win ~= source_win then
        vim.api.nvim_set_current_win(win)
        break
      end
    end
  else
    preview.toggle(opts)
  end
  return dir, source, source_win, vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf()
end

for _, mode in ipairs { "toggle", "split", "float", "tab", "pager" } do
  local lines =
    { "# Source", "", "> [!NOTE]- Details", "> Keep this fold", "", "```", string.rep("code ", 40), "```", "" }
  for i = 1, 65 do
    lines[#lines + 1] = "Paragraph " .. i .. "."
    lines[#lines + 1] = ""
  end
  vim.list_extend(lines, {
    '[wrong.txt](<target.md> "Title")',
    "",
    "[editor](target.txt)",
    "",
    "![image](" .. vim.fn.getcwd() .. "/tests/fixtures/test_4x4.png)",
  })
  local dir, source, source_win, render_win, render = open(mode, lines)
  vim.fn.writefile({ "# Wrong label" }, dir .. "/wrong.txt")
  vim.fn.writefile({ "# Target", "", "[third](third.md)" }, dir .. "/target.md")
  vim.fn.writefile({ "# Third" }, dir .. "/third.md")
  vim.fn.writefile({ "ordinary editor" }, dir .. "/target.txt")
  local session = assert(preview._sessions[render])
  local fold = assert(session.content.callout_folds[1])
  vim.api.nvim_win_set_cursor(0, { fold.header_line + 1, 0 })
  feed "za"
  local folds = vim.deepcopy(session.fold_state)
  local region = assert(session.content.expandable_regions[1])
  vim.api.nvim_win_set_cursor(0, { region.start_line + 1, 0 })
  feed "za"
  local expansions = vim.deepcopy(session.expand_state)
  -- Existing modified source/target buffers must be reused intact.
  vim.api.nvim_buf_set_lines(source, -1, -1, false, { "UNSAVED SOURCE" })
  local target_source = vim.fn.bufadd(dir .. "/target.md")
  vim.fn.bufload(target_source)
  vim.api.nvim_buf_set_lines(target_source, -1, -1, false, { "UNSAVED TARGET" })
  vim.wait(100)
  local old_images = session.image_state
  local saved_view = follow "target.md"
  local target_render = vim.api.nvim_get_current_buf()
  eq(vim.api.nvim_get_current_win(), render_win, mode .. " keeps preview window")
  eq(preview._sessions[target_render].source_bufnr, target_source, mode .. " follows href and retains rendering")
  eq(old_images and old_images.closed, true, mode .. " releases old image callbacks")
  follow "third.md"
  feed "<C-o>"
  eq(vim.api.nvim_get_current_buf(), target_render, mode .. " multi-hop return")
  feed "<C-o>"
  eq(vim.api.nvim_get_current_buf(), render, mode .. " returns rendered source")
  eq(vim.fn.winsaveview(), saved_view, mode .. " restores reading view")
  eq(session.fold_state, folds, mode .. " preserves fold state")
  eq(session.expand_state, expansions, mode .. " preserves expansion state")
  eq(vim.bo[source].modified, true, mode .. " preserves modified source")
  eq(
    vim.api.nvim_buf_get_lines(target_source, -1 - 1, -1, false)[1],
    "UNSAVED TARGET",
    mode .. " preserves target content"
  )

  follow "target.txt"
  local editor = vim.api.nvim_get_current_buf()
  eq(vim.api.nvim_buf_get_name(editor), dir .. "/target.txt", mode .. " opens other files normally")
  eq(vim.api.nvim_get_current_win(), source_win, mode .. " uses original source editor")
  eq(vim.bo[editor].modifiable, true, mode .. " target is editable")
  eq(vim.wo.number, true, mode .. " restores editor number option")
  eq(vim.wo.list, true, mode .. " restores editor list option")
  eq(vim.wo.statusline, "editor status", mode .. " restores statusline")
  eq(vim.wo.winbar, "editor bar", mode .. " restores winbar")
  if mode == "float" or mode == "tab" then
    eq(vim.api.nvim_win_is_valid(render_win), false, mode .. " closes temporary preview")
  end
  puts = {}
  vim.api.nvim_exec_autocmds("CursorMoved", { buffer = editor })
  vim.wait(150)
  eq(vim.tbl_contains(puts, editor), false, mode .. " images never draw into editor")
  vim.api.nvim_buf_set_lines(editor, -1, -1, false, { "UNSAVED EDITOR" })
  feed "<C-o>"
  eq(vim.api.nvim_get_current_buf(), render, mode .. " editing return restores render")
  eq(session.fold_state, folds, mode .. " editing return retains folds")
  eq(session.expand_state, expansions, mode .. " editing return retains expansions")
  eq(vim.fn.maparg("q", "n") ~= "", mode == "pager", mode .. " restores presentation's exit mapping")
  eq(vim.bo[editor].modified, true, mode .. " preserves editor changes")
  feed "<C-i>"
  eq(vim.api.nvim_get_current_buf(), editor, mode .. " forward returns to editor")
  if mode == "split" then
    eq(session.win, render_win, "retained split regains image attachment")
    eq(session.image_state ~= nil, true, "retained split still renders images")
  end
end

-- Help-style link activation retains rendering and native return history.
for _, mode in ipairs { "toggle", "split", "float", "tab", "pager" } do
  local dir, _, _, render_win, render =
    open(mode, { "[target](target%20file.md)", "", "[edit](notes.txt)", "", "[missing](missing.md)" })
  vim.fn.writefile({ "# Target" }, dir .. "/target file.md")
  vim.fn.writefile({ "notes" }, dir .. "/notes.txt")
  local view = follow("target%20file.md", true, "<C-]>")
  local target = preview._sessions[vim.api.nvim_get_current_buf()]
  eq(
    target and vim.api.nvim_buf_get_name(target.source_bufnr),
    dir .. "/target file.md",
    mode .. " Ctrl-] follows href"
  )
  eq(vim.api.nvim_get_current_win(), render_win, mode .. " Ctrl-] keeps preview window")
  feed "<C-o>"
  eq(vim.api.nvim_get_current_buf(), render, mode .. " Ctrl-] retains rendered return")
  eq(vim.fn.winsaveview(), view, mode .. " Ctrl-] retains reading position")
  local before = #warnings
  follow("missing.md", false, "<C-]>")
  eq(vim.api.nvim_get_current_buf(), render, mode .. " Ctrl-] missing target leaves preview intact")
  eq(#warnings, before + 1, mode .. " Ctrl-] missing target reports failure")
  follow("notes.txt", false, "<C-]>")
  eq(vim.api.nvim_buf_get_name(0), dir .. "/notes.txt", mode .. " Ctrl-] opens ordinary files")
  eq(vim.api.nvim_get_current_win(), render_win, mode .. " Ctrl-] uses operated window")
  eq(vim.fn.maparg("<C-]>", "n"), "", mode .. " editor keeps native Ctrl-]")
  feed "<C-t>"
  eq(vim.api.nvim_get_current_buf(), render, mode .. " Ctrl-] returns from editor")
end

-- Repeated visits must not replace an older native jump's cursor or viewport.
for _, mode in ipairs { "toggle", "split", "float", "tab", "pager" } do
  local lines = { "# A", "" }
  for i = 1, 20 do
    vim.list_extend(lines, { "Early paragraph " .. i, "" })
  end
  vim.list_extend(lines, { "[B](b.md)", "" })
  for i = 1, 60 do
    vim.list_extend(lines, { "Paragraph " .. i, "" })
  end
  lines[#lines + 1] = "[C](c.md)"
  local cycle_dir, _, _, cycle_win, cycle_render = open(mode, lines)
  vim.fn.writefile({ "# B", "", "[A](source.md)" }, cycle_dir .. "/b.md")
  vim.fn.writefile({ "# C" }, cycle_dir .. "/c.md")
  vim.cmd.clearjumps()
  local first_view = follow("b.md", true)
  follow "source.md"
  follow "c.md"
  local last_render = vim.api.nvim_get_current_buf()
  feed "3<C-o>"
  eq(vim.api.nvim_get_current_buf(), cycle_render, mode .. " counted return to earlier visit")
  eq(vim.fn.winsaveview(), first_view, mode .. " earlier visit keeps its own viewport")
  feed "3<C-i>"
  eq(vim.api.nvim_get_current_buf(), last_render, mode .. " counted forward follows native history")
  feed "<C-o>"
  feed "<C-o>"
  feed "<C-o>"
  eq(vim.fn.winsaveview(), first_view, mode .. " successive return keeps earlier viewport")
  feed "3<C-i>"
  feed "3<C-o>3<C-i>3<C-o>"
  eq(vim.fn.winsaveview(), first_view, mode .. " rapid jumps never cache a transient viewport")
  feed "3<C-i>"
  feed "3<C-o><C-e>"
  eq(vim.fn.winsaveview().topline, first_view.topline + 1, mode .. " return precedes a macro's explicit scroll")
end

-- Native window copies share the associated source editor, without inheriting
-- temporary close keys or treating render options as editor options.
for _, mode in ipairs { "toggle", "split", "float", "tab" } do
  local copy_dir, _, source_win, original_win, original_render = open(mode, { "[edit](target.txt)" })
  vim.fn.writefile({ "target" }, copy_dir .. "/target.txt")
  vim.cmd.split()
  local copy_win = vim.api.nvim_get_current_win()
  -- No vim.wait here: gf must also work within the same macro as :split.
  follow "target.txt"
  eq(vim.api.nvim_get_current_win(), source_win, mode .. " copied preview uses associated editor")
  eq(vim.api.nvim_buf_get_name(0), copy_dir .. "/target.txt", mode .. " native split gf opens target")
  eq(vim.wo.number, true, mode .. " native split preserves editor options")
  eq(vim.api.nvim_win_get_buf(copy_win), original_render, mode .. " native copy stays rendered")
  if mode ~= "toggle" then
    eq(vim.api.nvim_win_get_buf(original_win), original_render, mode .. " original preview stays rendered")
  end
end

-- Window creation may switch away from its inherited render before deferred
-- attachment. Editor options must already be registered for that transition.
for _, command in ipairs { "split", "tab split", "new", "tabnew" } do
  local native_dir, _, _, _, native_render = open("toggle", { "target.txt" })
  vim.fn.writefile({ "target" }, native_dir .. "/target.txt")
  vim.bo[native_render].path = native_dir
  local original_images = preview._sessions[native_render].image_state
  vim.cmd(command)
  if command:find("split", 1, true) then
    feed "gf"
    eq(vim.api.nvim_buf_get_name(0), native_dir .. "/target.txt", command .. " native gf opens editor")
  else
    vim.wait(30)
  end
  eq(vim.wo.number, true, command .. " does not leave render options in an ordinary editor")
  eq(preview._sessions[native_render].image_state, original_images, command .. " keeps original image attachment")
end

local reverse_dir, _, reverse_render_win, _, reverse_render = open("toggle", { "[edit](target.txt)" })
vim.fn.writefile({ "target" }, reverse_dir .. "/target.txt")
preview.split()
local reverse_source_win = vim.api.nvim_get_current_win()
vim.api.nvim_set_current_win(reverse_render_win)
follow "target.txt"
eq(vim.api.nvim_get_current_win(), reverse_source_win, "split from render pairs the new source editor")
eq(vim.api.nvim_win_get_buf(reverse_render_win), reverse_render, "reverse split retains render")

local handback_dir, _, _, handback_win, handback_render =
  open("split", { "[edit](target.txt)", "", "![image](" .. vim.fn.getcwd() .. "/tests/fixtures/test_4x4.png)" })
vim.fn.writefile({ "target" }, handback_dir .. "/target.txt")
follow "target.txt"
feed "<C-o>"
preview.toggle()
local handback_session = preview._sessions[handback_render]
eq(handback_session.win, handback_win, "toggle back to source returns image ownership to retained split")
eq(handback_session.image_state ~= nil, true, "retained split keeps image resources")

-- The original source window can be reused while its float stays open. Seeding
-- a return jump must release the other document and retain its current view.
local reuse_dir, _, reuse_source_win, reuse_float = open("float", { "[edit](target.txt)" })
vim.fn.writefile({ "target" }, reuse_dir .. "/target.txt")
vim.fn.writefile({ "# B", "", "![image](" .. vim.fn.getcwd() .. "/tests/fixtures/test_4x4.png)" }, reuse_dir .. "/b.md")
vim.api.nvim_set_current_win(reuse_source_win)
vim.cmd.edit(reuse_dir .. "/b.md")
preview.toggle()
local displaced = preview._sessions[vim.api.nvim_get_current_buf()]
local displaced_images = displaced.image_state
local displaced_view = vim.fn.winsaveview()
vim.api.nvim_set_current_win(reuse_float)
follow "target.txt"
eq(displaced_images.closed, true, "reused source editor closes displaced image callbacks")
eq(displaced.win, nil, "hidden displaced preview releases its window")
eq(displaced.views[reuse_source_win], displaced_view, "seeding remembers displaced document view")
puts = {}
vim.api.nvim_exec_autocmds("CursorMoved", { buffer = vim.api.nvim_get_current_buf() })
vim.wait(100)
eq(#puts, 0, "displaced document cannot paint into target editor")

-- Exact supported destinations, real inline/reference parsing, unrelated cwd.
for _, destination in ipairs {
  "linked%20%23file.md#heading",
  '<linked%20%23file.md> "Title"',
  '<linked%20%23file.md> "Title with )"',
  "FILE_URI",
  "ABSOLUTE",
  "REFERENCE",
} do
  local dir, _, _, _, render = open("toggle", { "placeholder" })
  local source = preview._sessions[render].source_bufnr
  local target = dir .. "/linked #file.md"
  vim.fn.writefile({ "# Destination" }, target)
  local href = destination
  if href == "FILE_URI" then href = "file://" .. dir .. "/linked%20%23file.md?query#heading" end
  if href == "ABSOLUTE" then href = dir .. "/linked%20%23file.md" end
  local markdown = href == "REFERENCE" and { "[label][ref]", "", '[ref]: <linked%20%23file.md> "Title"' }
    or { "[label](" .. href .. ")" }
  vim.api.nvim_buf_set_lines(source, 0, -1, false, markdown)
  preview._sessions[render]:refresh_source()
  preview._sessions[render]:rebuild()
  eq(vim.trim(preview._sessions[render].content.lines[1]), "label", "link syntax and title are hidden")
  local marks = vim.api.nvim_buf_get_extmarks(render, preview._sessions[render].ns, 0, -1, { details = true })
  for _, mark in ipairs(marks) do
    if mark[4].url then
      vim.api.nvim_win_set_cursor(0, { mark[2] + 1, mark[3] })
      feed "gf"
      break
    end
  end
  eq(vim.api.nvim_buf_get_name(preview._sessions[vim.api.nvim_get_current_buf()].source_bufnr), target, destination)
end

do
  local dir, source, _, _, render = open("split", {
    "plain",
    "[link](missing.md)",
    "",
    "before [web](https://example.com) after",
    "",
    "[private directory](private-dir/)",
    "",
    "[private](private.md)",
    "",
    "[invalid slash](private.md/)",
    "",
    "[NUL](private.md%00extra)",
    "",
    "[device](/dev/null)",
  })
  local session = preview._sessions[render]
  for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(render, session.ns, 0, -1, { details = true })) do
    if mark[4].url then
      eq(links.at(render, session.ns, mark[2], mark[3]), mark[4].url, "link starts inclusive")
      eq(links.at(render, session.ns, mark[2], mark[4].end_col), nil, "link ends exclusive")
      if mark[3] > 0 then eq(links.at(render, session.ns, mark[2], mark[3] - 1), nil, "text before link") end
      if mark[2] > 0 then
        eq(links.at(render, session.ns, mark[2] - 1, 0), nil, "previous row does not activate link")
      end
    end
  end
  vim.fn.mkdir(dir .. "/private-dir", "p")
  vim.fn.setfperm(dir .. "/private-dir", "---------")
  vim.fn.writefile({ "secret" }, dir .. "/private.md")
  vim.fn.setfperm(dir .. "/private.md", "---------")
  for _, href in ipairs {
    "missing.md",
    "https://example.com",
    "private-dir/",
    "private.md",
    "private.md/",
    "private.md%00extra",
    "/dev/null",
  } do
    local before = #warnings
    follow(href)
    eq(vim.api.nvim_get_current_buf(), render, href .. " leaves preview unchanged")
    eq(#warnings, before + 1, href .. " reports actionable failure")
  end
  vim.fn.setfperm(dir .. "/private-dir", "rwx------")
  vim.fn.setfperm(dir .. "/private.md", "rw-------")
  eq(vim.fn.bufnr(dir .. "/missing.md"), -1, "missing link creates no buffer")
end

-- Filesystem traversal after a symlink is not lexical .. elimination.
local symlink_dir = open("toggle", { "[exact](link/../target.md)" })
vim.fn.mkdir(symlink_dir .. "/real/inner", "p")
assert(vim.uv.fs_symlink(symlink_dir .. "/real/inner", symlink_dir .. "/link"))
vim.fn.writefile({ "# Correct destination" }, symlink_dir .. "/real/target.md")
vim.fn.writefile({ "# Wrong lexical destination" }, symlink_dir .. "/target.md")
follow "link/../target.md"
eq(preview._sessions[vim.api.nvim_get_current_buf()].source_lines[1], "# Correct destination", "symlink traversal")

local paren_dir = open("toggle", { '[version](<version(1).md> "A (title)")' })
vim.fn.writefile({ "# Version one" }, paren_dir .. "/version(1).md")
follow "version(1).md"
eq(preview._sessions[vim.api.nvim_get_current_buf()].source_lines[1], "# Version one", "parentheses in destination")

for _, reference in ipairs { false, true } do
  local line = reference and "[exact][file]" or "[exact](<two  spaces.md>)"
  local exact_dir = open("toggle", { line, "", "[file]: <two  spaces.md>" })
  vim.fn.writefile({ "# Exact destination" }, exact_dir .. "/two  spaces.md")
  vim.fn.writefile({ "# Wrong destination" }, exact_dir .. "/two spaces.md")
  follow "two  spaces.md"
  eq(preview._sessions[vim.api.nvim_get_current_buf()].source_lines[1], "# Exact destination", "literal href spaces")
end

-- Quoted HTML attributes own comment-looking bytes through real file dispatch.
do
  local target = "two>part<!--keep-->spaces.md"
  local source_lines = {
    "before",
    "",
    '<div title="a > b">',
    '<a title=\'href="trap.md"\' href="' .. target .. '">',
    "*別*",
    "</a>",
    "</div>",
    "",
    "after",
  }
  local dir, source, _, _, render = open("toggle", source_lines, { text_scale = false })
  local tick = vim.api.nvim_buf_get_changedtick(source)
  vim.fn.writefile({ "expected file" }, dir .. "/" .. target)
  vim.fn.writefile({ "wrong file" }, dir .. "/twospaces.md")
  local session = preview._sessions[render]
  for step = 1, 2 do
    eq(session.content.link_metadata, {
      { line = 2, col_start = 2, col_end = 7, url = target },
    }, "raw HTML href preserves the full quoted target and UTF-8 label bytes")
    eq(session.content.source_line_map[3], 5, "raw HTML label retains its physical source row")
    follow(target)
    local target_session = assert(preview._sessions[vim.api.nvim_get_current_buf()])
    eq(target_session.source_lines, { "expected file" }, "raw HTML gf selects the intended file")
    eq(
      vim.api.nvim_buf_get_name(target_session.source_bufnr),
      dir .. "/" .. target,
      "raw HTML gf retains exact filename bytes"
    )
    feed "<C-o>"
    eq(vim.api.nvim_get_current_buf(), render, "raw HTML gf returns to the same rendered document")
    if step == 1 then session:rebuild() end
  end
  preview.toggle { text_scale = false }
  eq(vim.api.nvim_get_current_buf(), source, "raw HTML toggle returns to the source buffer")
  eq(vim.api.nvim_win_get_cursor(0)[1], 5, "raw HTML toggle returns to the physical source label row")
  eq(vim.api.nvim_buf_get_lines(source, 0, -1, false), source_lines, "raw HTML navigation preserves source bytes")
  eq(vim.api.nvim_buf_get_changedtick(source), tick, "raw HTML navigation preserves source changedtick")
end

-- Repository-relative paths in inline code still use native lookup, then render.
for _, mode in ipairs { "toggle", "split", "float", "tab", "pager" } do
  local lines = { "| Task | Entry |", "| --- | --- |", "| Frontend | `docs/public-frontend-architecture.md` |" }
  local dir, source, _, render_win, render = open(mode, lines, { text_scale = false })
  vim.fn.mkdir(dir .. "/docs", "p")
  local path = dir .. "/docs/public-frontend-architecture.md"
  vim.fn.writefile({ "# Frontend", "", "Architecture details." }, path)
  local cwd = vim.fn.getcwd()
  vim.cmd.cd(dir)
  vim.fn.search("docs/public-frontend-architecture.md", "w")
  local cursor = vim.api.nvim_win_get_cursor(0)
  eq(links.at(render, preview._sessions[render].ns, cursor[1] - 1, cursor[2]), nil, "inline code has no link")
  feed "gf"
  local target_render = vim.api.nvim_get_current_buf()
  local target = assert(preview._sessions[target_render], mode .. " native gf must retain rendering")
  eq(vim.api.nvim_buf_get_name(target.source_bufnr), path, mode .. " native gf opens the exact file")
  eq(vim.api.nvim_get_current_win(), render_win, mode .. " native gf retains the preview window")
  eq(not not target.pager, mode == "pager", mode .. " native gf retains pager mode")
  feed "<C-o>"
  eq(vim.api.nvim_get_current_buf(), render, mode .. " native gf returns directly to the render")
  eq(vim.api.nvim_win_get_cursor(0), cursor, mode .. " native gf returns to the path")
  feed "<C-i>"
  eq(vim.api.nvim_get_current_buf(), target_render, mode .. " native gf goes forward to the render")
  eq(vim.api.nvim_buf_get_lines(source, 0, -1, false), lines, mode .. " native gf preserves source")
  vim.cmd.cd(cwd)
end

-- Code boundaries exclude adjacent prose, without trimming literal filename punctuation.
for _, case in ipairs {
  { "請看 `docs/photo-fields-reference.md`。", "docs/photo-fields-reference.md" },
  { "流程請看 `docs/data-entry-guide.md`。", "docs/data-entry-guide.md" },
  { "請看`目標.md。`。後文", "目標.md。" },
  { "執行`cat target.md`。", "target.md" },
  { "請看`space\\ name.md`。", "space name.md", "space\\ name.md" },
} do
  local dir, source, _, _, render = open("toggle", { "# Source", "", case[1], "", "Tail" }, { text_scale = false })
  vim.fn.mkdir(dir .. "/docs", "p")
  vim.fn.writefile({ "# Correct target" }, dir .. "/" .. case[2])
  vim.fn.writefile({ "# Wrong punctuation target" }, dir .. "/" .. case[2] .. "。")
  vim.bo[render].path = dir
  feed "ggVj<Esc>"
  local marks, visual = { vim.fn.getpos "'<", vim.fn.getpos "'>" }, vim.fn.visualmode()
  local needle = case[3] or case[2]
  for row, line in ipairs(vim.api.nvim_buf_get_lines(render, 0, -1, false)) do
    local col = line:find(needle, 1, true)
    if col then vim.api.nvim_win_set_cursor(0, { row, col + 1 }) end
  end
  local cursor = vim.api.nvim_win_get_cursor(0)
  local tick, source_tick = vim.api.nvim_buf_get_changedtick(render), vim.api.nvim_buf_get_changedtick(source)
  local selection, selectmode = vim.o.selection, vim.o.selectmode
  vim.o.selection, vim.o.selectmode = "exclusive", "cmd"
  feed "gf"
  local target = preview._sessions[vim.api.nvim_get_current_buf()]
  eq(not not target, case[2]:match "%.md$" ~= nil, "bounded gf renders Markdown destinations")
  eq(
    vim.api.nvim_buf_get_name(target and target.source_bufnr or 0),
    dir .. "/" .. case[2],
    "bounded gf uses the exact code token"
  )
  eq(vim.o.selection, "exclusive", "bounded gf restores selection option")
  eq(vim.o.selectmode, "cmd", "bounded gf retains selectmode option")
  feed "<C-o>"
  eq(vim.api.nvim_get_current_buf(), render, "bounded gf returns to the rendered source")
  eq(vim.api.nvim_win_get_cursor(0), cursor, "bounded gf returns to the original token column")
  eq({ vim.fn.getpos "'<", vim.fn.getpos "'>" }, marks, "bounded gf preserves previous selection marks")
  eq(vim.fn.visualmode(), visual, "bounded gf preserves previous selection mode")
  eq(vim.api.nvim_buf_get_changedtick(render), tick, "bounded gf does not edit rendered text")
  eq(vim.api.nvim_buf_get_changedtick(source), source_tick, "bounded gf does not edit source text")
  vim.o.selection, vim.o.selectmode = selection, selectmode
end

-- Restoring gv needs selection direction, virtual columns and blockwise $ too.
for _, case in ipairs {
  { "short", "0<C-v>2j$<Esc>", other_window = true },
  { "tiny", "v2k0<Esc>" },
  { "tiny", "$<C-v>2k0<Esc>" },
  { "tiny", "V2k<Esc>" },
  { "short", "0<C-v>20|o2j22|<Esc>", "block" },
  { "tiny", "V2k<Esc>", clear_flag = true },
  { "tiny", "V2k<Esc>", clear_marks = true },
} do
  local dir, _, _, render_win, render = open(
    "toggle",
    { "```", "short", "very looooooooooong", "tiny", "```", "", "請看`target.md`。" },
    { text_scale = false }
  )
  vim.fn.writefile({ "# Target" }, dir .. "/target.md")
  vim.bo[render].path = dir
  local selection, selectmode, virtualedit = vim.o.selection, vim.o.selectmode, vim.o.virtualedit
  vim.o.selection, vim.o.selectmode, vim.o.virtualedit = "inclusive", "", case[3] or ""
  vim.fn.search(case[1], "w")
  feed(case[2])
  feed "gv"
  local expected = { vim.fn.getpos "v", vim.fn.getcurpos(), vim.fn.mode() }
  feed "<Esc>"
  if case.clear_flag then vim.fn.visualmode(true) end
  if case.clear_marks then vim.cmd "delmarks <>" end
  local visual = vim.fn.visualmode()
  local other_win, other_view
  if case.other_window then
    vim.cmd.split()
    other_win = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_cursor(other_win, { 2, 12 })
    other_view = vim.fn.winsaveview()
    vim.api.nvim_set_current_win(render_win)
  end
  vim.o.selection, vim.o.selectmode = "exclusive", "cmd"
  vim.fn.search("target.md", "w")
  vim.v.errmsg = ""
  feed "gf"
  local target = preview._sessions[vim.api.nvim_get_current_buf()]
  eq(target and vim.api.nvim_buf_get_name(target.source_bufnr), dir .. "/target.md", "selection fixture reaches target")
  eq(vim.v.errmsg, "", "selection cleanup does not report an error")
  if other_win then
    eq(
      vim.api.nvim_win_call(other_win, vim.fn.winsaveview),
      other_view,
      "selection cleanup preserves another source view"
    )
  end
  feed "<C-o>"
  eq(vim.fn.visualmode(), visual, "bounded gf preserves the visual mode query flag")
  if case.clear_marks then
    eq(
      { vim.fn.getpos "'<", vim.fn.getpos "'>" },
      { { 0, 0, 0, 0 }, { 0, 0, 0, 0 } },
      "deleted visual marks stay unset"
    )
  else
    vim.o.selectmode = ""
    feed "gv"
    eq({ vim.fn.getpos "v", vim.fn.getcurpos(), vim.fn.mode() }, expected, "bounded gf preserves the full gv selection")
    feed "<Esc>"
  end
  vim.o.selection, vim.o.selectmode, vim.o.virtualedit = selection, selectmode, virtualedit
end

-- A wrapped code fragment must not become an unrelated, existing destination.
do
  local dir, _, _, _, render = open(
    "toggle",
    { "請看 `docs/long-file-name.md`。" },
    { text_scale = false, max_width = 15 }
  )
  vim.fn.mkdir(dir .. "/docs", "p")
  vim.fn.writefile({ "# Correct target" }, dir .. "/docs/long-file-name.md")
  vim.fn.writefile({ "# Unrelated fragment" }, dir .. "/name.md")
  vim.bo[render].path = dir
  vim.fn.search("name.md", "w")
  vim.v.errmsg = ""
  feed "gf"
  eq(vim.api.nvim_get_current_buf(), render, "wrapped code does not promote a filename fragment into a destination")
  eq(vim.v.errmsg:find("E447", 1, true) ~= nil, true, "incomplete code paths retain native lookup")
end

-- Same-buffer history also restores the position before an internal filename selection.
do
  local dir, _, _, _, render = open(
    "toggle",
    { "# Source", "", "請看`source.md`。", "", "Tail" },
    { text_scale = false }
  )
  vim.bo[render].path = dir
  vim.fn.search("source.md", "w")
  local cursor = vim.api.nvim_win_get_cursor(0)
  cursor[2] = cursor[2] + 3
  vim.api.nvim_win_set_cursor(0, cursor)
  feed "gf"
  eq(vim.api.nvim_get_current_buf(), render, "bounded self-reference stays rendered")
  local destination = vim.api.nvim_win_get_cursor(0)
  feed "<C-o>"
  eq(vim.api.nvim_win_get_cursor(0), cursor, "self-reference history restores the original token column")
  feed "<C-i>"
  eq(vim.api.nvim_win_get_cursor(0), destination, "self-reference history retains the forward position")
end

-- Fresh destinations must not inherit a previous selection endpoint's cursor.
for _, case in ipairs {
  { name = "native gF", key = "gF" },
  { name = "href gF", key = "gF", href = "./source.md:1" },
  { name = "Ctrl-]", key = "<C-]>", href = "source.md" },
  { name = "BufLeave", leaving = true },
} do
  local dir, _, _, _, render = open("split", { "`third.md`。", "", "[next](next.md)" }, { text_scale = false })
  vim.fn.writefile({ "[source](source.md)" }, dir .. "/third.md")
  vim.fn.writefile({ case.href and "[source](" .. case.href .. ")" or "source.md:1" }, dir .. "/next.md")
  vim.bo[render].path = dir
  vim.api.nvim_win_set_cursor(0, { 1, 2 })
  feed "gf"
  local third = vim.api.nvim_get_current_buf()
  local target = assert(preview._sessions[third])
  eq(vim.api.nvim_buf_get_name(target.source_bufnr), dir .. "/third.md", case.name .. " starts with bounded gf")
  follow "source.md"
  follow "next.md"

  if case.leaving then
    -- No event-loop turn between entry and departure: BufLeave owns a pending jump.
    vim.cmd.buffer(render)
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    vim.cmd.buffer(third)
    local jumps = vim.fn.getjumplist()[1]
    eq(jumps[#jumps].bufnr, render, "BufLeave keeps the departing render in native history")
    eq(jumps[#jumps].lnum, 1, "BufLeave keeps the newly selected position")
    feed "<C-o>"
    eq(vim.api.nvim_get_current_buf(), render, "BufLeave return does not skip the departing render")
    eq(vim.api.nvim_win_get_cursor(0), { 1, 0 }, "fresh departure replaces the old selection endpoint")
  else
    if case.href then
      follow(case.href, false, case.key)
    else
      vim.bo.path = dir
      vim.fn.search("source.md", "w")
      feed(case.key)
    end
    eq(vim.api.nvim_get_current_buf(), render, case.name .. " reuses the rendered destination")
    eq(vim.api.nvim_win_get_cursor(0), { 1, 0 }, case.name .. " retains its explicit destination cursor")
  end
end

-- A history return must not overwrite scrolling performed since the preceding visit.
do
  local dir, _, _, _, render = open("toggle", { "`target.md`。" }, { text_scale = false })
  local lines = {}
  for i = 1, 80 do
    lines[#lines + 1] = "Paragraph " .. i
    lines[#lines + 1] = ""
  end
  vim.fn.writefile(lines, dir .. "/target.md")
  vim.bo[render].path = dir
  vim.fn.search("target.md", "w")
  feed "gf"
  vim.fn.winrestview { lnum = 50, col = 2, topline = 40 }
  feed "<C-o><C-i><C-e>"
  local view = vim.fn.winsaveview()
  feed "<C-o><C-i>"
  eq(vim.fn.winsaveview().topline, view.topline, "history preserves scrolling since the previous return")
end

-- Native gF ignores line zero rather than trying to place an invalid cursor.
do
  local dir, _, _, _, render = open("toggle", { "請看`target.md` line 0" }, { text_scale = false })
  vim.fn.writefile({ "# Target" }, dir .. "/target.md")
  vim.bo[render].path = dir
  vim.fn.search("target.md", "w")
  vim.v.errmsg = ""
  feed "gF"
  eq(preview._sessions[vim.api.nvim_get_current_buf()] ~= nil, true, "bounded gF line zero stays rendered")
  eq(vim.v.errmsg, "", "bounded gF line zero does not report an error")
end

-- Lookup can succeed before an entry autocmd fails; its native jump still needs the original view.
do
  local dir, _, _, _, render = open("toggle", { "請看`target.md`。" }, { text_scale = false })
  local path = dir .. "/target.md"
  vim.fn.writefile({ "# Target" }, path)
  vim.bo[render].path = dir
  vim.fn.search("target.md", "w")
  local cursor = vim.api.nvim_win_get_cursor(0)
  cursor[2] = cursor[2] + 3
  vim.api.nvim_win_set_cursor(0, cursor)
  local failure = vim.api.nvim_create_autocmd("BufEnter", {
    pattern = path,
    callback = function()
      error "forced bounded gf source entry failure"
    end,
  })
  vim.v.errmsg = ""
  feed "gf"
  vim.api.nvim_del_autocmd(failure)
  eq(
    vim.v.errmsg:find("forced bounded gf source entry failure", 1, true) ~= nil,
    true,
    "source entry failure was exercised"
  )
  feed "<C-o>"
  eq(vim.api.nvim_get_current_buf(), render, "failed source entry can return to render")
  eq(vim.api.nvim_win_get_cursor(0), cursor, "failed source entry retains the original token column")
end

-- Rendering must retain the native destination, even when leaving it would unload or wipe it.
for _, case in ipairs {
  { mode = "split", bufhidden = "", modified = false },
  { mode = "float", bufhidden = "wipe", modified = true },
} do
  vim.o.hidden = false
  local dir, _, _, _, render = open(case.mode, { "`target.md`" }, { text_scale = false })
  local lines = { "# Target", "", "Visible target" }
  vim.fn.writefile(lines, dir .. "/target.md")
  local source = vim.fn.bufadd(dir .. "/target.md")
  vim.fn.bufload(source)
  if case.modified then
    lines[#lines + 1] = "UNSAVED"
    vim.api.nvim_buf_set_lines(source, 0, -1, false, lines)
  end
  vim.bo[source].bufhidden = case.bufhidden
  vim.bo[render].path = dir
  vim.fn.search("target.md", "w")
  feed "gf"
  local target_render = vim.api.nvim_get_current_buf()
  local target = assert(preview._sessions[target_render], "nohidden native gf must retain rendering")
  eq(target.source_bufnr, source, "native gf reuses the destination source")
  eq(vim.api.nvim_buf_is_loaded(source), true, "native gf keeps the source loaded")
  eq(vim.api.nvim_buf_get_lines(source, 0, -1, false), lines, "native gf preserves destination contents")
  eq(vim.bo[source].modified, case.modified, "native gf preserves destination edits")
  eq(vim.bo[source].bufhidden, case.bufhidden, "native gf restores destination hiding policy")
  eq(vim.o.hidden, false, "native gf preserves global hidden option")
  eq(
    vim.fn.search(case.modified and "UNSAVED" or "Visible target", "wn") > 0,
    true,
    "native gf displays target contents"
  )
  feed "<C-^>"
  eq(vim.api.nvim_get_current_buf(), render, "native gf preserves the previous rendered file")
  feed "<C-^>"
  eq(vim.api.nvim_get_current_buf(), target_render, "alternate navigation returns to the destination render")
  vim.o.hidden = true
end

-- A failed render entry must also restore the destination's hiding policy.
do
  local dir, _, _, _, render = open("toggle", { "`target.md`" }, { text_scale = false })
  local lines = { "# Target", "", "Visible target" }
  vim.fn.writefile(lines, dir .. "/target.md")
  local source = vim.fn.bufadd(dir .. "/target.md")
  vim.fn.bufload(source)
  vim.bo[source].bufhidden = "wipe"
  vim.bo[render].path = dir
  local sentinel = "forced native gf render entry failure"
  local failure = vim.api.nvim_create_autocmd("BufEnter", {
    callback = function(ev)
      local session = preview._sessions[ev.buf]
      if session and session.source_bufnr == source then error(sentinel) end
    end,
  })
  local before = #warnings
  vim.fn.search("target.md", "w")
  feed "gf"
  vim.api.nvim_del_autocmd(failure)
  eq(#warnings, before + 1, "failed render entry reports one error")
  eq(warnings[#warnings]:find(sentinel, 1, true) ~= nil, true, "render entry failure was exercised")
  eq(vim.bo[source].bufhidden, "wipe", "failed render entry restores the hiding policy")
  eq(vim.api.nvim_buf_get_lines(source, 0, -1, false), lines, "failed render entry preserves source contents")
end

-- Hidden trailing source lines must resolve to the last valid rendered row.
do
  local dir, _, _, _, render = open("toggle", { "`target.md` line 3" }, { text_scale = false })
  vim.fn.writefile({ "# Target", "", "[hidden]: https://example.com" }, dir .. "/target.md")
  vim.bo[render].path = dir
  vim.fn.search("target.md", "w")
  local before = #warnings
  feed "gF"
  eq(#warnings, before, "native gF to a hidden trailing line does not warn")
  eq(vim.api.nvim_win_get_cursor(0)[1], vim.api.nvim_buf_line_count(0), "native gF clamps to the last rendered line")
end

-- Native lookup errors must stop a macro before its next motion.
do
  local dir, _, _, render_win, render = open("toggle", { "`missing.md`。", "", "Next paragraph" })
  vim.bo[render].path = dir
  vim.fn.search("missing.md", "w")
  local cursor = vim.api.nvim_win_get_cursor(0)
  vim.cmd.normal { args = { "G" }, bang = true }
  feed "<C-o>"
  local jumps = vim.fn.getjumplist()
  vim.fn.setreg("a", "gfj")
  vim.v.errmsg = ""
  feed "@a"
  eq(vim.v.errmsg:find("E447", 1, true) ~= nil, true, "native gf reports the missing-file error")
  eq(vim.api.nvim_get_current_win(), render_win, "failed native gf retains its window")
  eq(vim.api.nvim_get_current_buf(), render, "failed native gf retains its buffer")
  eq(vim.api.nvim_win_get_cursor(0), cursor, "failed native gf stops the remaining macro")
  eq(vim.fn.getjumplist(), jumps, "failed bounded gf preserves forward history")
end

-- Native gf and count handling, using native path/suffix search on plain text.
for _, extension in ipairs { ".txt", ".md" } do
  for count = 1, 2 do
    local native_dir, _, _, _, native_render = open("toggle", { extension == ".md" and "看`needle`。" or "needle" })
    for i = 1, 2 do
      vim.fn.mkdir(native_dir .. "/" .. i, "p")
      vim.fn.writefile({ tostring(i) }, native_dir .. "/" .. i .. "/needle" .. extension)
    end
    vim.bo[native_render].path = native_dir .. "/1," .. native_dir .. "/2"
    vim.bo[native_render].suffixesadd = extension
    vim.fn.search("needle", "w")
    feed((count == 1 and "" or tostring(count)) .. "gf")
    local target = preview._sessions[vim.api.nvim_get_current_buf()]
    eq(not not target, extension == ".md", "native counted gf renders only Markdown")
    eq(
      vim.api.nvim_buf_get_name(target and target.source_bufnr or 0),
      native_dir .. "/" .. count .. "/needle" .. extension,
      "native counted gf"
    )
    feed "<C-o>"
    eq(vim.api.nvim_get_current_buf(), native_render, "native gf can return to render")
  end
end

-- Native file aliases preserve includeexpr, source line numbers and queued input.
for _, key in ipairs { "gf", "gF", "<C-w>f", "<C-w><C-f>", "<C-w>F", "<C-w>gf", "<C-w>gF" } do
  local dir, _, _, render_win, render = open("toggle", { "請看`alias/needle` line 5" }, { text_scale = false })
  vim.fn.writefile(
    { "[hidden]: https://example.com", "", "# Target", "", "Requested line", "", "Last line" },
    dir .. "/needle.md"
  )
  vim.bo[render].path = dir
  vim.bo[render].suffixesadd = ".md"
  vim.bo[render].includeexpr = "substitute(v:fname, '^alias/', '', '')"
  vim.fn.search("alias/needle", "w")
  feed(key .. "j")
  local target = assert(preview._sessions[vim.api.nvim_get_current_buf()], key .. " must retain rendering")
  eq(vim.api.nvim_buf_get_name(target.source_bufnr), dir .. "/needle.md", key .. " preserves native includeexpr")
  eq(
    vim.api.nvim_get_current_win() ~= render_win,
    key:find("<C-w>", 1, true) ~= nil,
    key .. " preserves window behavior"
  )
  eq(
    vim.api.nvim_win_get_cursor(0)[1],
    target:source_to_rendered(key:find("F", 1, true) and 5 or 1) + 1,
    key .. " maps the native source line before queued motion"
  )
  feed "<C-o>"
  eq(vim.api.nvim_get_current_buf(), render, key .. " returns directly to render")
end

-- Outside links, Ctrl-] retains native tag lookup, including counts.
for count = 1, 2 do
  local native_dir, _, _, _, native_render = open("toggle", { "needle" })
  local tags = {}
  for i = 1, 2 do
    local filename = "target-" .. i .. ".txt"
    vim.fn.writefile({ tostring(i) }, native_dir .. "/" .. filename)
    tags[#tags + 1] = "needle\t" .. filename .. "\t1"
  end
  vim.fn.writefile(tags, native_dir .. "/tags")
  vim.bo[native_render].tags = native_dir .. "/tags"
  vim.cmd "normal! gg0w"
  feed((count == 1 and "" or tostring(count)) .. "<C-]>")
  eq(vim.api.nvim_buf_get_name(0), native_dir .. "/target-" .. count .. ".txt", "native counted Ctrl-]")
  feed "<C-o>"
  eq(vim.api.nvim_get_current_buf(), native_render, "native Ctrl-] can return to render")
end

-- Failed abandonment must leave both source contents and preview intact.
for _, mode in ipairs { "split", "float", "tab" } do
  local protect_dir, protect_source, _, protect_win, protect_render = open(mode, { "[edit](target.txt)" })
  vim.fn.writefile({ "target" }, protect_dir .. "/target.txt")
  vim.api.nvim_buf_set_lines(protect_source, -1, -1, false, { "UNSAVED" })
  vim.o.hidden = false
  follow "target.txt"
  eq(vim.api.nvim_get_current_win(), protect_win, mode .. " failed abandonment keeps preview window")
  eq(vim.api.nvim_get_current_buf(), protect_render, mode .. " failed abandonment keeps preview document")
  eq(
    vim.api.nvim_buf_get_lines(protect_source, -2, -1, false)[1],
    "UNSAVED",
    mode .. " failed abandonment preserves edits"
  )
  vim.o.hidden = true
end

local options_dir, _, options_source_win, options_float = open("float", { "[edit](target.txt)" })
vim.fn.writefile({ "target" }, options_dir .. "/target.txt")
vim.api.nvim_set_current_win(options_source_win)
vim.wo.number = false
vim.wo.statusline = "changed while reading"
vim.api.nvim_set_current_win(options_float)
follow "target.txt"
eq(vim.wo.number, false, "navigation preserves changes to source editor options")
eq(vim.wo.statusline, "changed while reading", "navigation restores current editor statusline")

-- A floating window that temporarily became an editor can return after another
-- float was opened. Closing the focused preview must target that same window.
local handle_dir, _, handle_source_win, first_float, first_render = open("float", { "# A" })
vim.fn.writefile({ "editor" }, handle_dir .. "/target.txt")
vim.fn.writefile({ "# B" }, handle_dir .. "/b.md")
vim.cmd.edit(handle_dir .. "/target.txt")
vim.api.nvim_set_current_win(handle_source_win)
vim.cmd.edit(handle_dir .. "/b.md")
preview.show()
local second_float = vim.api.nvim_get_current_win()
vim.api.nvim_set_current_win(first_float)
vim.cmd.buffer(first_render)
vim.api.nvim_set_current_win(second_float)
preview.show()
eq(vim.api.nvim_win_is_valid(first_float), true, "closing focused float preserves the other restored preview")
eq(vim.api.nvim_win_is_valid(second_float), false, "close handle follows the focused float")

-- Independent presentations must retain their own layout, resources and writes.
do
  local shared_dir, shared_source, shared_source_win, split_win, shared_render = open(
    "split",
    { "# Shared", "", string.rep("A paragraph with several words. ", 12) },
    { max_width = 25 }
  )
  local split_session = preview._sessions[shared_render]
  local split_lines = vim.api.nvim_buf_get_lines(shared_render, 0, -1, false)
  local split_images = split_session.image_state
  vim.api.nvim_set_current_win(shared_source_win)
  preview.show { max_width = 70 }
  local float_win = vim.api.nvim_get_current_win()
  local float_render = vim.api.nvim_get_current_buf()
  local float_lines = vim.api.nvim_buf_get_lines(float_render, 0, -1, false)
  eq(float_render ~= shared_render, true, "independent previews have separate render buffers")
  eq(vim.api.nvim_buf_get_lines(shared_render, 0, -1, false), split_lines, "opening float preserves split layout")
  vim.api.nvim_set_current_win(split_win)
  eq(vim.api.nvim_buf_get_lines(float_render, 0, -1, false), float_lines, "focus preserves float layout")
  eq(vim.fn.maparg("q", "n"), "", "split has no close key")
  vim.api.nvim_set_current_win(float_win)
  eq(type(vim.fn.maparg("q", "n", false, true).callback), "function", "floating preview has close key")
  eq(split_session.image_state, split_images, "float never replaces split image attachment")
  vim.api.nvim_buf_set_lines(shared_source, -1, -1, false, { "", "UPDATED SOURCE" })
  vim.api.nvim_exec_autocmds("TextChanged", { buffer = shared_source })
  vim.wait(1000, function()
    for _, buf in ipairs { shared_render, float_render } do
      local session = preview._sessions[buf]
      if session.source_lines[#session.source_lines] ~= "UPDATED SOURCE" then return false end
    end
    return true
  end, 10)
  for _, buf in ipairs { shared_render, float_render } do
    eq(
      preview._sessions[buf].source_lines[#preview._sessions[buf].source_lines],
      "UPDATED SOURCE",
      "source updates every presentation"
    )
  end
  vim.cmd.write()
  eq(vim.fn.readfile(shared_dir .. "/source.md")[5], "UPDATED SOURCE", "independent float forwards writes to source")
  feed "q"
  eq(vim.api.nvim_win_is_valid(split_win), true, "closing independent float retains split")
  vim.api.nvim_set_current_win(split_win)
  eq(vim.fn.maparg("q", "n"), "", "split retains its keymaps")
  eq(split_session.opts.max_width, 25, "split retains its explicit width")
  vim.api.nvim_set_current_win(shared_source_win)
  preview.show { max_width = 40 }
  eq(preview._sessions[vim.api.nvim_get_current_buf()].opts.max_width, 40, "reopened float honors new options")
  feed "q"
  vim.api.nvim_set_current_win(shared_source_win)
  preview.show()
  eq(
    preview._sessions[vim.api.nvim_get_current_buf()]._explicit_max_width,
    false,
    "reopened float restores automatic sizing"
  )
  eq(
    preview._sessions[vim.api.nvim_get_current_buf()].source_bufnr,
    shared_source,
    "reopening preserves source ownership"
  )
end

local _, _, explicit_source_win, explicit_split, explicit_render = open(
  "split",
  { "# Shared layout" },
  { max_width = 15 }
)
vim.api.nvim_set_current_win(explicit_source_win)
preview.show { max_width = 60 }
feed "q"
eq(preview._sessions[explicit_render].win, explicit_split, "closed float returns ownership to the split")
eq(preview._sessions[explicit_render].opts.max_width, 15, "shared preview restores the split's explicit width")

-- Another presentation's cached target must not leak its layout options.
local layout_dir, layout_source, layout_win = open("toggle", { "[B](b.md)" })
vim.fn.writefile({ "# B", "", "A sentence that wraps in a narrow preview." }, layout_dir .. "/b.md")
preview.toggle()
vim.cmd.edit(layout_dir .. "/b.md")
preview.toggle { max_width = 10 }
preview.toggle()
vim.cmd.buffer(layout_source)
preview.show { max_width = 50 }
local layout_float = vim.api.nvim_get_current_win()
follow "b.md"
eq(vim.api.nvim_get_current_win(), layout_float, "independent target retains preview window")
eq(
  preview._sessions[vim.api.nvim_get_current_buf()].opts.max_width,
  50,
  "independent target follows current preview width"
)
feed "q"
eq(vim.api.nvim_get_current_win(), layout_win, "independent target closes to original editor")

-- Close-time cursor synchronization must use the active document/session.
for _, mode in ipairs { "float", "tab" } do
  local _, close_source, close_source_win, close_win, close_render =
    open(mode, { "# Title", "", "one", "", "two", "", "last" })
  local close_session = preview._sessions[close_render]
  close_session._syncing = true -- isolate close synchronization from live scroll sync
  close_session:scroll_to_source_line(7)
  local line = close_session:rendered_to_source(vim.api.nvim_win_get_cursor(close_win)[1])
  vim.api.nvim_win_set_cursor(close_source_win, { 1, 0 })
  feed "q"
  eq(vim.api.nvim_win_get_buf(close_source_win), close_source, mode .. " closes to source")
  eq(vim.api.nvim_win_get_cursor(close_source_win)[1], line, mode .. " syncs source cursor on close")
end

do
  local pipe = { "> A|B", "> -|-", "> |", "> X|Y|[pager](#p)", "", "# P" }
  local joined = { "lead [far", "pager](#p) tail", "", "# P" }
  local hard = { "lead  ", "words [pager](#p)", "", "# P" }
  local details = {
    "---",
    "title: Demo",
    "---",
    "<details open>",
    "<summary>Docs</summary>",
    "",
    "lead",
    "words [pager](#p)",
    "",
    "</details>",
    "",
    "# P",
  }
  -- A row keeps the source of its first visible byte. Only its active link
  -- can give a more precise source when the reader closes the preview.
  for _, case in ipairs {
    { "tab", pipe, 60, "pager", 3, 4, true },
    { "tab", pipe, 60, "X|Y", 3, 3 },
    { "tab", pipe, 14, "pager", 4, 4, true },
    { "tab", joined, 60, "far", 1, 1, true },
    { "float", joined, 60, "pager", 1, 2, true },
    { "toggle", joined, 60, "pager", 1, 2, true },
    { "tab", joined, 60, "pager", 1, 1, false, 5 }, -- space immediately after the link
    { "tab", joined, 14, "pager", 2, 2, true },
    { "tab", hard, 60, "pager", 2, 2, true },
    { "tab", details, 60, "pager", 7, 8, true },
  } do
    local mode, lines, width, text, row_owner, cursor_owner, jump, offset = unpack(case)
    local _, source, _, win, render = open(mode, lines, { max_width = width, text_scale = false })
    local session = preview._sessions[render]
    local tick = vim.api.nvim_buf_get_changedtick(source)
    local row = vim.fn.search([[\C\V]] .. text, "cw")
    assert(row > 0, text)
    local cursor = vim.api.nvim_win_get_cursor(win)
    cursor[2] = cursor[2] + (offset or 0)
    vim.api.nvim_win_set_cursor(win, cursor)
    eq(session:rendered_to_source(row), row_owner, "row mapping retains its first source")
    if mode == "float" then
      for _, pos in ipairs { cursor[2], 0, cursor[2] } do
        vim.api.nvim_win_set_cursor(win, { row, pos })
        vim.api.nvim_exec_autocmds("CursorMoved", { buffer = render })
        local position = ("%d/%d"):format(pos == 0 and row_owner or cursor_owner, #lines)
        local footer = vim.api.nvim_win_get_config(win).footer
        local shows_position = vim.iter(footer):any(function(chunk)
          return chunk[1] == position
        end)
        eq(shows_position, true, "float footer shows " .. position)
      end
    end
    if width == 14 or lines == hard then eq(session.content.link_sources, nil, "row already owns the whole label") end
    if jump then
      feed "<CR>"
      eq(vim.trim(vim.api.nvim_get_current_line()), "# P", "Enter opens target")
      feed "<C-o>"
      eq(vim.api.nvim_win_get_cursor(win), cursor, "Ctrl-O returns to the label byte")
    end
    if mode == "toggle" then
      preview.toggle()
    else
      feed "<Esc>"
    end
    eq(vim.api.nvim_get_current_buf(), source, "return to original file")
    eq(vim.fn.line ".", cursor_owner, "cursor maps to the visible link source")
    eq(vim.api.nvim_buf_get_changedtick(source), tick, "return preserves source bytes")
  end
end

-- Same-window history remains native. A handoff to the original editor seeds
-- only the immediately preceding render; it does not import the old window's list.
for _, mode in ipairs { "toggle", "split", "float", "tab" } do
  local dir, source, _, _, a_render = open(mode, { "[B](b.md)" })
  vim.fn.writefile({ "[edit](notes.txt)" }, dir .. "/b.md")
  vim.fn.writefile({ "notes" }, dir .. "/notes.txt")
  for _, key in ipairs { "<C-o>", "<C-i>" } do
    eq(vim.fn.maparg(key, "n"), "", mode .. " leaves " .. key .. " native")
  end
  follow "b.md"
  local b_render = vim.api.nvim_get_current_buf()
  follow "notes.txt"
  feed "<C-o>"
  eq(vim.api.nvim_get_current_buf(), b_render, mode .. " handoff returns preceding rendered document")
  feed "<C-o>"
  eq(
    vim.api.nvim_get_current_buf(),
    mode == "toggle" and a_render or source,
    mode .. " earlier history belongs to its window"
  )
end

-- A repaint of untouched rows must not collapse the native jump's line number.
for _, mode in ipairs { "toggle", "split", "float", "tab" } do
  local lines = { "# A", "" }
  for i = 1, 70 do
    vim.list_extend(lines, { "Paragraph " .. i, "" })
  end
  lines[#lines + 1] = "[B](b.md)"
  local dir, source = open(mode, lines)
  vim.fn.writefile({ "# B" }, dir .. "/b.md")
  local before = follow("b.md", true)
  vim.api.nvim_buf_set_lines(source, -1, -1, false, { "", "APPEND ONLY" })
  vim.api.nvim_exec_autocmds("TextChanged", { buffer = source })
  feed "<C-o>"
  eq(vim.fn.winsaveview(), before, mode .. " append preserves first return view")
  feed "<C-i><C-o>"
  eq(vim.fn.winsaveview(), before, mode .. " append preserves subsequent native return")
  feed "<C-i>"
  vim.api.nvim_buf_set_lines(source, 0, 1, false, { "# Updated A" })
  vim.api.nvim_buf_set_lines(source, -2, -1, false, { "UPDATED END" })
  vim.api.nvim_exec_autocmds("TextChanged", { buffer = source })
  feed "<C-o><C-i><C-o>"
  eq(vim.fn.winsaveview(), before, mode .. " disjoint edits preserve unchanged middle jump")
  for _, insert in ipairs { true, false } do
    feed "<C-i>"
    vim.api.nvim_buf_set_lines(source, 0, insert and 0 or 2, false, insert and { "PREPEND", "" } or {})
    vim.api.nvim_exec_autocmds("TextChanged", { buffer = source })
    feed "<C-o>"
    eq(vim.trim(vim.api.nvim_get_current_line()), "B", mode .. " first return follows shifted native mark")
    eq(vim.api.nvim_win_get_cursor(0)[1], before.lnum + (insert and 2 or 0), mode .. " native mark shifts with rows")
  end
end

-- Independent presentations remain the same Session after returning to the
-- editor: toggling and auto mode must preserve their folds and insert mappings.
for _, mode in ipairs { "float", "tab" } do
  local dir, _, _, _, render = open(mode, { "> [!NOTE]- Details", "> Keep this", "", "[edit](notes.txt)" })
  vim.fn.writefile({ "notes" }, dir .. "/notes.txt")
  local session = preview._sessions[render]
  feed "za"
  local folds = vim.deepcopy(session.fold_state)
  follow "notes.txt"
  feed "<C-o>"
  preview.auto_on()
  eq(vim.fn.maparg("i", "n") ~= "", true, mode .. " returned render supports auto insert")
  preview.auto_off()
  eq(vim.fn.maparg("i", "n", false, true), {}, mode .. " auto off removes insert mapping")
  preview.toggle()
  eq(vim.api.nvim_get_current_buf(), render, mode .. " toggle reuses independent presentation")
  eq(preview._sessions[render].fold_state, folds, mode .. " toggle preserves independent folds")
  eq(vim.fn.maparg("i", "n"), "", mode .. " auto off leaves no mapping on render")
end

-- Ordinary editing can update its window options between preview visits.
for _, mode in ipairs { "toggle", "split", "float", "tab" } do
  local dir = open(mode, { "[edit](notes.txt)" })
  vim.fn.writefile({ "notes" }, dir .. "/notes.txt")
  follow "notes.txt"
  vim.wo.number = false
  vim.wo.statusline = "USER UPDATED"
  feed "<C-o><C-i>"
  eq(vim.wo.number, false, mode .. " keeps updated editor options")
  eq(vim.wo.statusline, "USER UPDATED", mode .. " keeps updated editor statusline")
end

do
  local dir = open("toggle", { "[target](target.md)" })
  vim.fn.writefile({ "# Old target" }, dir .. "/target.md")
  vim.fn.mkdir(dir .. "/moved", "p")
  vim.fn.writefile({ "# New target" }, dir .. "/moved/target.md")
  preview.toggle()
  vim.cmd.saveas(dir .. "/moved/source.md")
  preview.toggle()
  follow "target.md"
  eq(
    preview._sessions[vim.api.nvim_get_current_buf()].source_lines[1],
    "# New target",
    "saveas refreshes relative link base"
  )
end

for _, mode in ipairs { "toggle", "split", "float", "tab" } do
  for _, reference in ipairs { false, true } do
    local lines = reference and { "[decoy.md][file]", "", "[file]: <a\\>b.md>" } or { "[decoy.md](a<b.md)" }
    local dir, _, _, _, render = open(mode, lines)
    local filename = reference and "a>b.md" or "a<b.md"
    vim.fn.writefile({ "# Correct target" }, dir .. "/" .. filename)
    vim.fn.writefile({ "# Decoy" }, dir .. "/decoy.md")
    local line = vim.api.nvim_buf_get_lines(render, 0, 1, false)[1]
    vim.api.nvim_win_set_cursor(0, { 1, assert(line:find("decoy.md", 1, true)) - 1 })
    feed "gf"
    eq(
      preview._sessions[vim.api.nvim_get_current_buf()].source_lines[1],
      "# Correct target",
      mode .. " unusual href overrides a real filename label"
    )
  end
end

-- Source cleanup must reach every presentation while preserving other documents.
do
  local dir, source, source_win, _, split_render = open("split", { "[B](b.md)" }, { max_width = 25 })
  vim.fn.writefile({ "# B", "", "[A](source.md)" }, dir .. "/b.md")
  vim.api.nvim_set_current_win(source_win)
  preview.show { max_width = 70 }
  local float_render = vim.api.nvim_get_current_buf()
  follow "b.md"
  local b_render = vim.api.nvim_get_current_buf()
  local b_source = preview._sessions[b_render].source_bufnr
  follow "source.md"
  feed "<C-o><C-i>"
  follow "b.md"
  vim.api.nvim_buf_delete(source, { force = true })
  eq(vim.api.nvim_buf_is_valid(split_render), false, "source wipe cleans the independent split")
  eq(vim.api.nvim_buf_is_valid(float_render), false, "source wipe cleans the hidden float document")
  eq(vim.api.nvim_buf_is_valid(b_render), true, "source wipe retains other navigated documents")
  vim.api.nvim_buf_set_lines(b_source, -1, -1, false, { "UPDATED B" })
  vim.api.nvim_exec_autocmds("TextChanged", { buffer = b_source })
  vim.wait(1000, function()
    return table.concat(vim.api.nvim_buf_get_lines(b_render, 0, -1, false), "\n"):find("UPDATED B", 1, true) ~= nil
  end, 10)
  local text = table.concat(vim.api.nvim_buf_get_lines(b_render, 0, -1, false), "\n")
  eq(text:find("UPDATED B", 1, true) ~= nil, true, "remaining document still live-updates")
end

do
  local _, _, source_win, _, split_render = open(
    "split",
    { "# Layout", "", string.rep("words ", 60) },
    { max_width = 25 }
  )
  local before = vim.api.nvim_buf_get_lines(split_render, 0, -1, false)
  vim.api.nvim_set_current_win(source_win)
  preview.show_tab { max_width = 70 }
  local tab_render = vim.api.nvim_get_current_buf()
  eq(tab_render ~= split_render, true, "tab has an independent presentation")
  eq(vim.api.nvim_buf_get_lines(split_render, 0, -1, false), before, "tab leaves split layout unchanged")
  feed "q"
  eq(vim.api.nvim_buf_is_valid(split_render), true, "closing tab preserves split render")
end

-- A scheduled viewport-cache prune can run after another tab becomes current.
do
  local dir = open("toggle", { "[B](b.md)" })
  vim.fn.writefile({ "# B" }, dir .. "/b.md")
  vim.v.errmsg = ""
  vim.cmd "normal! gg0w"
  vim.cmd "normal gf"
  vim.cmd.tabnew()
  vim.wait(50)
  eq(vim.v.errmsg, "", "history pruning uses the remembered window's tab")
end
-- Directories belong to the installed directory browser, including names
-- ending in .md. Exercise real netrw instead of an empty directory buffer.
vim.cmd.packadd "netrw"
vim.cmd.runtime "plugin/netrwPlugin.vim"
vim.api.nvim_exec_autocmds("VimEnter", { group = "FileExplorer" })
for _, mode in ipairs { "toggle", "split", "float", "tab", "pager" } do
  for _, href in ipairs { "docs/", "docs.md/" } do
    local dir, _, source_win, render_win, render = open(mode, { "[browse](" .. href .. ")" })
    vim.fn.mkdir(dir .. "/" .. href, "p")
    vim.fn.writefile({ "entry" }, dir .. "/" .. href .. "entry.txt")
    local before = #warnings
    follow(href)
    eq(vim.api.nvim_get_current_win(), source_win, mode .. " directory uses source window")
    eq(vim.bo.filetype, "netrw", mode .. " opens real directory browser")
    eq(vim.b.md_render, nil, mode .. " directory is not rendered as Markdown")
    eq(
      table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n"):find("entry.txt", 1, true) ~= nil,
      true,
      mode .. " directory listing contains its file"
    )
    eq(#warnings, before, mode .. " directory opens without warning")
    if mode == "float" or mode == "tab" then
      eq(vim.api.nvim_win_is_valid(render_win), false, mode .. " directory closes temporary preview")
    end
    feed "<C-o>"
    eq(vim.api.nvim_get_current_buf(), render, mode .. " directory native return restores render")
  end
end

-- Pager shares file navigation, but owns chrome only while focused. Other
-- buffers retain native mappings, modified-buffer guards and editor options.
do
  vim.cmd.enew()
  local editor_ui = { showtabline = 2, laststatus = 3, cmdheight = 2, ruler = true, showcmd = true }
  local pager_ui = { showtabline = 0, laststatus = 0, cmdheight = 0, ruler = false, showcmd = false }
  local function ui()
    local values = {}
    for name in pairs(editor_ui) do
      values[name] = vim.o[name]
    end
    return values
  end
  for name, value in pairs(editor_ui) do
    vim.o[name] = value
  end
  local dir, source, win, _, render = open("pager", {
    "# Pager",
    "",
    "[edit](notes.txt)",
    "",
    "[missing](missing.md)",
    "",
    "![image](" .. vim.fn.getcwd() .. "/tests/fixtures/test_4x4.png)",
  })
  local session = preview._sessions[render]
  vim.fn.writefile({ "notes" }, dir .. "/notes.txt")
  local notes = vim.fn.bufadd(dir .. "/notes.txt")
  vim.fn.bufload(notes)
  vim.keymap.set("n", "q", "<Nop>", { buffer = notes })
  eq(ui(), pager_ui, "loading a hidden target does not change pager chrome")
  eq(vim.bo[render].bufhidden, "hide", "pager retains native return targets")
  eq(vim.fn.maparg("<C-o>", "n"), "", "pager keeps native backwards jumps")
  eq(vim.fn.maparg("<C-i>", "n"), "", "pager keeps native forwards jumps")
  local before = #warnings
  follow "missing.md"
  eq(vim.api.nvim_get_current_buf(), render, "missing pager link keeps rendered document")
  eq(#warnings, before + 1, "missing pager link reports failure")
  eq(ui(), pager_ui, "failed navigation retains pager chrome")
  follow "notes.txt"
  eq(vim.api.nvim_get_current_win(), win, "pager opens editor in the same window")
  eq(ui(), editor_ui, "pager restores editor chrome")
  eq(vim.fn.maparg("q", "n"), "<Nop>", "editor retains its own q mapping")
  local latest_ui = vim.tbl_extend("force", editor_ui, { showtabline = 1, cmdheight = 1, ruler = false })
  for name, value in pairs(latest_ui) do
    vim.o[name] = value
  end
  vim.api.nvim_buf_set_lines(notes, -1, -1, false, { "UNSAVED" })
  vim.o.hidden = false
  local returned, return_err = pcall(vim.cmd.buffer, render)
  eq(returned, false, "modified editor blocks returning to pager")
  eq(tostring(return_err):find("E37", 1, true) ~= nil, true, "return preserves native abandonment error")
  eq(vim.api.nvim_get_current_buf(), notes, "modified editor blocks native return without hidden")
  eq(ui(), latest_ui, "blocked return keeps editor chrome")
  vim.o.hidden = true
  feed "<C-o>"
  eq(vim.api.nvim_get_current_buf(), render, "hidden permits pager return without discarding edits")
  eq(ui(), pager_ui, "return restores pager chrome")
  -- Reject quitting this pager before :qa can focus an older unsaved buffer.
  vim.api.nvim_buf_set_lines(source, -1, -1, false, { "UNSAVED PAGER SOURCE" })
  vim.wait(100)
  local images = session.image_state
  local quit_ok = pcall(vim.fn.maparg("q", "n", false, true).callback)
  eq(quit_ok, false, "pager q respects unsaved-buffer protection")
  eq(session.image_state, images, "refused q retains renderer resources")
  eq(images.closed, false, "refused q leaves renderer active")
  eq(vim.bo[notes].modified, true, "refused q preserves editor changes")
  eq(ui(), pager_ui, "refused q keeps pager chrome")
  feed "<C-i>"
  eq(vim.api.nvim_get_current_buf(), notes, "refused q preserves forward return to unsaved editor")
  eq(ui(), latest_ui, "next editor visit retains updated chrome settings")
  eq(vim.fn.maparg("q", "n"), "<Nop>", "next editor visit restores its q mapping")
  vim.cmd.buffer(render)
  preview.toggle()
  eq(vim.api.nvim_get_current_buf(), source, "pager can toggle to its source")
  eq(ui(), latest_ui, "manual source entry restores chrome")
  eq(vim.fn.maparg("q", "n"), "", "source does not inherit pager q")
end

do
  local _, source, _, _, render = open("pager", { "# Initial pager" })
  preview.toggle()
  eq(vim.api.nvim_get_current_buf(), source, "initial pager can toggle to source before navigating")
  preview.toggle()
  eq(vim.api.nvim_get_current_buf(), render, "toggle back reuses initial pager session")
  eq(vim.o.showtabline, 0, "toggle back restores pager chrome")
  eq(vim.fn.maparg("q", "n", false, true).buffer, 1, "toggle back restores pager q")
end

-- Native copies of a pager edit in the operated window. New editors restore
-- chrome even while the original rendered window is retained.
for _, command in ipairs { "split", "tab split", "new", "tabnew" } do
  local dir, _, _, original, render = open("pager", {
    "[edit](notes.txt)",
    "",
    "![image](" .. vim.fn.getcwd() .. "/tests/fixtures/test_4x4.png)",
  })
  vim.fn.writefile({ "notes" }, dir .. "/notes.txt")
  local session = preview._sessions[render]
  vim.cmd(command)
  local copy = vim.api.nvim_get_current_win()
  if command:find("split", 1, true) then follow "notes.txt" end
  eq(vim.api.nvim_get_current_win(), copy, command .. " pager copy keeps the operated window")
  eq(vim.wo.number, true, command .. " restores editor window options")
  eq(vim.o.showtabline, 1, command .. " restores editor tabline")
  eq(vim.fn.maparg("q", "n"), "", command .. " editor does not inherit pager q")
  eq(vim.api.nvim_win_get_buf(original), render, command .. " original pager remains rendered")
  eq(session.win, original, command .. " original renderer owns its window")
  eq(session.image_state.closed, false, command .. " original renderer remains usable")
  vim.api.nvim_set_current_win(original)
  eq(vim.o.showtabline, 0, command .. " focusing pager hides chrome")
  eq(vim.fn.maparg("q", "n", false, true).buffer, 1, command .. " focused pager has local exit mapping")
  vim.api.nvim_set_current_win(copy)
  vim.api.nvim_win_close(original, true)
  eq(vim.o.showtabline, 1, command .. " closing retained pager preserves editor chrome")
end

-- stdin/unnamed links use an absolute base captured at entry, including an
-- explicit buf_dir override. Named destinations then use their own directory.
for mode, show in ipairs { preview.toggle, preview.show_pager } do
  local cwd = vim.fn.getcwd()
  for _, explicit in ipairs { false, true } do
    local base, other = root .. "/stdin-base-" .. mode, root .. "/other-cwd-" .. mode
    vim.fn.mkdir(base .. "/docs", "p")
    vim.fn.mkdir(other, "p")
    vim.fn.writefile({ "[next](next.md)" }, base .. "/docs/target.md")
    vim.fn.writefile({ "# Correct target" }, base .. "/docs/next.md")
    vim.fn.writefile({ "# Wrong target" }, other .. "/target.md")
    vim.cmd.enew()
    vim.bo.filetype = "markdown"
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "[target](docs/target.md)" })
    local source = vim.api.nvim_get_current_buf()
    vim.cmd.cd(explicit and other or base)
    show(explicit and { buf_dir = base } or nil)
    vim.cmd.cd(other)
    follow "docs/target.md"
    eq(preview._sessions[vim.api.nvim_get_current_buf()].source_lines[1], "[next](next.md)", "frozen stdin base")
    follow "next.md"
    eq(
      preview._sessions[vim.api.nvim_get_current_buf()].source_lines[1],
      "# Correct target",
      "named target has its own base"
    )
    feed "2<C-o>"
    eq(preview._sessions[vim.api.nvim_get_current_buf()].source_bufnr, source, "returns to unnamed rendered input")
    preview.toggle()
    local named = root .. (explicit and "/explicit-saveas-" or "/auto-saveas-") .. mode
    vim.fn.mkdir(named .. "/docs", "p")
    vim.fn.writefile({ "# Renamed target" }, named .. "/docs/target.md")
    vim.cmd.saveas(named .. "/source.md")
    preview.toggle()
    follow "docs/target.md"
    eq(
      preview._sessions[vim.api.nvim_get_current_buf()].source_lines[1],
      explicit and "[next](next.md)" or "# Renamed target",
      "saveas uses the named source directory unless buf_dir was explicitly overridden"
    )
  end
  vim.cmd.cd(cwd)
end

do
  vim.cmd.enew()
  vim.bo.filetype = "markdown"
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { "# Unsaved entry" })
  local source = vim.api.nvim_get_current_buf()
  local renders = {}
  for buf in pairs(preview._sessions) do
    renders[buf] = true
  end
  vim.o.hidden = false
  local ok, err = pcall(preview.show_pager)
  eq(ok, false, "initial pager entry respects modified-buffer protection")
  eq(tostring(err):find("E37", 1, true) ~= nil, true, "entry preserves native abandonment error")
  eq(vim.api.nvim_get_current_buf(), source, "blocked entry retains source")
  eq(vim.bo[source].modified, true, "blocked entry preserves unsaved content")
  local remaining = {}
  for buf in pairs(preview._sessions) do
    remaining[buf] = true
  end
  eq(remaining, renders, "blocked entry leaves no orphaned render session")
  vim.o.hidden = true
end

vim.fn.delete(root, "rf")
print("gf_test: " .. checks .. " passed")
vim.cmd "qa!"
