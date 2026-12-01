-- Literal URL handling and atomic publication for built-in/custom media downloads.
package.path = vim.fn.getcwd() .. "/lua/?.lua;" .. vim.fn.getcwd() .. "/lua/?/init.lua;" .. package.path
local image = require "md-render.image"
local uv = vim.uv or vim.loop
local temp = vim.fn.tempname()
vim.fn.stdpath = function()
  return temp
end
vim.fn.mkdir(temp, "p")
local function read(path)
  local f = assert(io.open(path, "rb"))
  local data = f:read "*a"
  f:close()
  return data
end
local png = read "tests/fixtures/test_4x4.png"
local function write(path, data)
  local f = assert(io.open(path, "wb"))
  f:write(data)
  f:close()
end
local jobs, fail_spawn, messages = {}, false, {}
vim.notify = function(message)
  messages[#messages + 1] = message
end
vim.notify_once = vim.notify
vim.system = function(cmd, opts, callback)
  assert(cmd[1] == "curl" and cmd[2] == "-q" and vim.tbl_contains(cmd, "--globoff"))
  assert(cmd[#cmd - 1] == "--")
  local output, seconds, bytes
  for i, arg in ipairs(cmd) do
    if arg == "-o" then output = cmd[i + 1] end
    if arg == "--max-filesize" then bytes = tonumber(cmd[i + 1]) end
    if arg == "--max-time" then seconds = tonumber(cmd[i + 1]) end
    if arg == "--proto" or arg == "--proto-redir" then assert(cmd[i + 1] == "=http,https") end
  end
  assert(opts.timeout == seconds * 1000 + 1000)
  write(output, png:sub(1, 24)) -- enough of a PNG header to fool the old cache-first path
  jobs[#jobs + 1] = { output = output, callback = callback, url = cmd[#cmd], bytes = bytes }
  if fail_spawn then error "controlled spawn failure" end
  return { pid = 0 }
end
local function wait_for(predicate)
  assert(vim.wait(2000, predicate, 5))
end
local function receiver()
  local values, reasons = {}, {}
  local function receive(path, reason)
    values[#values + 1] = path or false
    reasons[#values] = reason or false
  end
  return values, receive, reasons
end
local function cache_path(url, suffix)
  return image.cache_dir() .. "/images/" .. vim.fn.sha256(url):sub(1, 16) .. (suffix or ".png")
end
for _, video in ipairs { false, true } do
  local download = video and image.download_video_async or image.download_async
  local cached = video and image.get_video_cached or image.get_cached
  local url = "https://example.invalid/{a,b}[1-3]-" .. tostring(video) .. ".png"
  local values, receive, reasons = receiver()
  local before = #jobs
  download(url, receive)
  wait_for(function()
    return #jobs == before + 1
  end)
  local job = jobs[#jobs]
  assert(job.url == url, "URL was transformed before reaching curl")
  assert(not cached(url) and vim.fn.filereadable(cache_path(url)) == 0, "partial output reached cache")
  download(url, receive)
  vim.wait(10)
  assert(#values == 0 and #jobs == before + 1, "second reader did not join pending download")
  job.callback { code = 124, signal = 0 }
  wait_for(function()
    return #values == 2
  end)
  assert(not values[1] and not values[2] and vim.fn.filereadable(job.output) == 0)
  assert(reasons[1] == "curl exit 124" and reasons[2] == reasons[1], "both waiters need the same download error")
  assert(messages[#messages]:find("(exit 124): no error details", 1, true), messages[#messages])
  local success_args
  download(url, function(...)
    success_args = select("#", ...)
    receive(...)
  end)
  wait_for(function()
    return #jobs == before + 2
  end)
  job = jobs[#jobs]
  write(job.output, png)
  job.callback { code = 0 }
  wait_for(function()
    return #values == 3
  end)
  assert(values[3] == cache_path(url) and cached(url) == values[3])
  assert(success_args == 1, "successful downloads should still call back with just the path")
  assert(vim.fn.filereadable(job.output) == 0)

  local peer_url = "https://example.invalid/peer-" .. tostring(video) .. ".png"
  local preview, on_preview = receiver()
  local failures = {}
  download(peer_url, receive)
  download(peer_url, on_preview, failures)
  wait_for(function()
    return #jobs == before + 3
  end)
  local failed = jobs[#jobs]
  write(cache_path(peer_url), png) -- another process completes while this writer is pending
  failed.callback { code = 7, stderr = "curl: (7) Failed to connect to the test server\n" }
  wait_for(function()
    return #values == 4 and #preview == 1
  end)
  assert(not values[4] and vim.fn.filereadable(failed.output) == 0)
  assert(reasons[4] == "could not connect")
  assert(messages[#messages]:find("Failed to connect to the test server", 1, true), messages[#messages])
  assert(cached(peer_url) == cache_path(peer_url), "failed writer deleted its peer's completed output")
  assert(preview[1] == cached(peer_url) and not next(failures), "preview missed the file published during its request")
  assert(#jobs == before + 3, "recovering the peer's file issued another request")
end

-- Image and video readers can join one transfer, but use different limits.
do
  local url = "https://example.invalid/shared-mode.png"
  local failures, peer_failures, before = {}, {}, #jobs
  local values, receive, reasons = receiver()
  image.download_async(url, receive) -- a different caller starts the smaller transfer
  image.download_video_async(url, receive, failures)
  image.download_video_async(url, receive, peer_failures)
  wait_for(function()
    return #jobs == before + 1
  end)
  jobs[#jobs].callback { code = 63 }
  wait_for(function()
    return #values == 3
  end)
  assert(reasons[1] == "file too large" and reasons[2] == reasons[1] and reasons[3] == reasons[1])
  image.download_async(url, receive, failures)
  assert(reasons[4] == "file too large" and #jobs == before + 1)
  image.download_video_async(url, receive, peer_failures)
  wait_for(function()
    return #jobs == before + 2
  end)
  image.download_async(url, receive, failures)
  assert(#values == 4, "a reader replayed its previous failure instead of waiting for the peer")
  write(jobs[#jobs].output, png)
  jobs[#jobs].callback { code = 0 }
  wait_for(function()
    return #values == 6
  end)
  assert(values[5] == cache_path(url) and values[6] == values[5])
  assert(not next(failures) and not next(peer_failures), "the completed transfer left a stale failure")
  image.download_async(url, receive, failures)
  assert(values[7] == cache_path(url) and #jobs == before + 2, "a remembered failure hid the completed file")
end

-- A video preview that hit an image's size limit gets one shared transfer with video limits.
for _, outcome in ipairs { "MP4", "file too large", "HTTP 404", "HTTP 503" } do
  local url = "https://example.invalid/preview-limit-" .. outcome:gsub(" ", "-")
  local failures, peer, before = {}, {}, #jobs
  local reported = #messages
  local images, on_image, image_errors = receiver()
  local videos, on_video, video_errors = receiver()
  local limited = outcome == "MP4" or outcome == "file too large"
  local function preview()
    image.download_preview_async(url, on_video, failures, true, { backend = "kitty" })
    image.download_preview_async(url, on_video, peer, true)
  end
  image.download_preview_async(url, on_image, failures)
  preview()
  wait_for(function()
    return #jobs == before + 1
  end)
  assert(jobs[#jobs].bytes == 20000000)
  jobs[#jobs].callback(limited and { code = 63 } or { code = 22, stdout = outcome:sub(-3) })
  if limited then
    wait_for(function()
      return #jobs == before + 2 and #images == 1
    end)
    assert(image_errors[1] == "file too large" and #videos == 0 and jobs[#jobs].bytes == 104857600)
    assert(#messages == reported, "the image limit interrupted a video that could still recover")
    if outcome == "MP4" then write(jobs[#jobs].output, read "assets/demo/test.mp4") end
    jobs[#jobs].callback { code = outcome == "MP4" and 0 or 63 }
  end
  wait_for(function()
    return #videos == 2
  end)
  assert(#messages == reported + (outcome == "MP4" and 0 or 1), "wrong final diagnostic count for " .. outcome)
  preview()
  assert(#videos == 4 and #jobs == before + (limited and 2 or 1), "settled reflow repeated " .. outcome)
  if outcome == "MP4" then
    assert(videos[1] and videos[1] == videos[2] and videos[1] == videos[4] and not next(failures))
  else
    assert(vim.deep_equal(video_errors, { outcome, outcome, outcome, outcome }))
  end
  if not limited then
    image.download_video_async(url, on_video, failures) -- explicit caller can still start a video transfer
    wait_for(function()
      return #jobs == before + 2
    end)
    jobs[#jobs].callback { code = 22, stdout = "410" }
    wait_for(function()
      return video_errors[5] == "HTTP 410"
    end)
  end
end

-- A retired video does not start a larger transfer after the active image hits its limit.
do
  local url, before, open = "https://example.invalid/retired-preview", #jobs, true
  local reported = #messages
  local paths, receive, reasons = receiver()
  image.download_async(url, receive)
  image.download_preview_async(url, receive, {}, true, {
    is_current = function()
      return open
    end,
  })
  wait_for(function()
    return #jobs == before + 1
  end)
  open = false
  jobs[#jobs].callback { code = 63 }
  wait_for(function()
    return #paths == 2 or #jobs > before + 1
  end)
  assert(#jobs == before + 1 and reasons[2] == "file too large", "retired video started a transfer")
  assert(#messages == reported + 1 and messages[#messages]:find("exit 63", 1, true))
end

-- A preview remembers the video error it showed; the ordinary image transfer still has its own attempt.
do
  local url, failures, before = "https://example.invalid/joined-video.png", {}, #jobs
  local paths, receive, reasons = receiver()
  local function repaint_error()
    return image.preview_download_error(url, failures, false, image.get_cached)
  end
  assert(repaint_error() == nil)
  image.download_video_async(url, receive)
  image.download_async(url, receive, failures)
  image.download_preview_async(url, receive, failures)
  wait_for(function()
    return #jobs == before + 1
  end)
  jobs[#jobs].callback { code = 22, stdout = "503" }
  wait_for(function()
    return #paths == 3
  end)
  image.download_preview_async(url, receive, failures)
  assert(#paths == 4 and reasons[4] == "HTTP 503" and repaint_error() == reasons[4] and #jobs == before + 1)
  local other_preview = vim.deepcopy(failures)

  image.download_async(url, receive, failures) -- explicit image request, same preview ledger
  wait_for(function()
    return #jobs == before + 2
  end)
  image.download_preview_async(url, receive, failures) -- join the recovering transfer
  assert(repaint_error() == nil, "an active peer must supersede the old error")
  write(jobs[#jobs].output, png)
  jobs[#jobs].callback { code = 0 }
  wait_for(function()
    return #paths == 6
  end)
  assert(paths[5] == cache_path(url) and paths[6] == paths[5] and not next(failures))
  assert(image.preview_download_error(url, other_preview, false, image.get_cached) == nil)
end

-- A classic QuickTime movie can play as a video even when the image reader rejects it.
do
  local url, failures, before = "https://example.invalid/movie", {}, #jobs
  local values, receive, reasons = receiver()
  local mp4 = read "assets/demo/test.mp4"
  assert(mp4:sub(5, 8) == "ftyp")
  local movie = mp4:sub(1, 4) .. "free" .. mp4:sub(9) -- preserve the sample offsets
  local function reply(attempt, bytes)
    wait_for(function()
      return #jobs == before + attempt
    end)
    write(jobs[#jobs].output, bytes)
    jobs[#jobs].callback { code = 0 }
  end
  image.download_async(url, receive, failures)
  reply(1, movie)
  wait_for(function()
    return #values == 1
  end)
  assert(not values[1] and reasons[1] == "unsupported media")
  image.download_video_async(url, receive, failures)
  image.download_async(url, receive, failures) -- join the video transfer
  reply(2, movie)
  wait_for(function()
    return #values == 3
  end)
  assert(values[2] and values[2] == values[3] and values[2] == image.get_video_cached(url))
  image.download_async(url, receive, failures)
  assert(reasons[4] == "unsupported media" and #jobs == before + 2, "video success retried the failed image")
  write(cache_path(url, ".mp4"), "invalid video")
  assert(image.preview_download_error(url, failures, false, image.get_cached) == "unsupported media")
  image.download_async(url, receive, {}) -- a reopened preview can try the image again
  reply(3, png)
  wait_for(function()
    return #values == 5
  end)
  assert(values[5] and values[5] == image.get_cached(url), "reopening did not recover the corrected image")

  -- Only a native preview can recover a classic movie rejected by the image producer.
  for _, body in ipairs { movie, "<html>Sign in</html>" } do
    local mixed = url .. (body == movie and "-shared-classic" or "-shared-html")
    local jobs_before, reported, ordinary, native, strict = #jobs, #messages, {}, {}, {}
    local paths, observe, errors = receiver()
    local function readers()
      image.download_preview_async(mixed, observe, ordinary)
      image.download_preview_async(mixed, observe, native, true, { backend = "kitty" })
      image.download_preview_async(mixed, observe, strict, true)
    end
    readers()
    reply(jobs_before - before + 1, body)
    if body == movie then reply(jobs_before - before + 2, movie) end
    wait_for(function()
      return #paths == 3
    end)
    assert(errors[1] == "unsupported media" and not image.get_cached(mixed))
    local playable = image.get_video_cached(mixed)
    readers()
    assert(#paths == 6 and not paths[4] and not paths[6], "an image or strict video accepted the response")
    assert((body == movie and playable and paths[5] == playable) or (body ~= movie and not paths[5]))
    assert(#jobs == jobs_before + (body == movie and 2 or 1), "reflow fetched an unsupported response again")
    assert(#messages == reported + 1, "the unsupported image needs one diagnostic after sharing")
    local detail = body == movie and "unsupported media" or "downloaded content is not a supported image or video"
    assert(messages[#messages]:find(detail, 1, true), "the remaining image failure is absent from :messages")
  end

  local strict_first, strict_jobs = url .. "-strict-video-first", #jobs - before
  local clips, on_clip, clip_errors = receiver()
  image.download_preview_async(strict_first, on_clip, {}, true)
  image.download_preview_async(strict_first, on_clip, {}, true, { backend = "kitty" })
  reply(strict_jobs + 1, movie)
  reply(strict_jobs + 2, movie)
  wait_for(function()
    return #clips == 2
  end)
  assert(clip_errors[1] == "unsupported media" and clips[2] == image.get_video_cached(strict_first))

  local legacy_url = url .. "-classic"
  local legacy_path = cache_path(legacy_url)
  write(legacy_path, "\0\0\0\8wide" .. movie)
  assert(image.get_video_cached(legacy_url) == legacy_path and not image.get_cached(legacy_url))
  for _, invalid in ipairs {
    "\0\0\0\8free",
    "\0\0\0\8mdat",
    "\0\0\0\16mdat12345678",
    "\0\0\0\32moovtruncated",
    "legacy incomplete video",
  } do
    write(legacy_path, invalid)
    assert(not image.get_video_cached(legacy_url), "invalid original file became a native video")
  end

  local delayed = url .. "-delayed-movie-atom"
  local delayed_path = cache_path(delayed)
  local moov = assert(movie:find("moov", 1, true)) - 4
  write(delayed_path, movie:sub(1, moov - 1) .. ("\0\0\0\8free"):rep(65) .. movie:sub(moov))
  local system, executable, probe, probes = vim.system, vim.fn.executable, nil, 0
  vim.fn.executable = function(name)
    return name == "ffprobe" and 1 or executable(name)
  end
  vim.system = function(cmd, _, done)
    assert(cmd[1] == "ffprobe" and cmd[#cmd] == delayed_path, "cold movie lookup started a download")
    probes, probe = probes + 1, done
    return { pid = 0 }
  end
  assert(not image.get_video_cached(delayed) and probes == 0, "cache-only layout started ffprobe")
  local recovered, got_file = receiver()
  image.download_video_async(delayed, got_file)
  image.download_video_async(delayed, got_file)
  wait_for(function()
    return probe ~= nil
  end)
  assert(#recovered == 0 and probes == 1, "cold readers did not share one asynchronous probe")
  probe { code = 0, stdout = "600x400" }
  wait_for(function()
    return #recovered == 2
  end)
  assert(
    recovered[1] == delayed_path and recovered[2] == delayed_path and image.get_video_cached(delayed) == delayed_path
  )
  vim.system, vim.fn.executable = system, executable

  -- A peer can publish a recognized MP4 while the native reader still uses the original movie.
  for _, mode in ipairs { "cold", "warm" } do
    local peer_url = url .. "-" .. mode
    local original, corrected = cache_path(peer_url), cache_path(peer_url, ".mp4")
    write(original, movie)
    if mode == "warm" then assert(image.get_video_cached(peer_url) == original) end
    write(corrected, mp4)
    assert(image.get_video_cached(peer_url) == corrected, mode .. " video lookup missed the peer's MP4")
    assert(image.get_cached(peer_url) == corrected, mode .. " image lookup missed the peer's MP4")
    assert(read(original) == movie and read(corrected) == mp4, "lookup changed a published cache file")
    write(original, png)
    assert(image.get_cached(peer_url) == corrected, "a valid remembered path lost priority")
  end

  for _, first in ipairs { "image", "video" } do
    local both = url .. "-both-valid-" .. first
    local poster, clip = cache_path(both), cache_path(both, ".mp4")
    write(poster, png)
    write(clip, mp4)
    if first == "image" then assert(image.get_cached(both) == poster) end
    for _ = 1, 2 do
      assert(image.get_video_cached(both) == clip, "native video used its poster")
      local strict
      image.download_preview_async(both, function(path)
        strict = path
      end, {}, true)
      assert(strict == clip, "validated video used its poster")
      assert(image.get_cached(both) == poster, "the video lookup replaced the ordinary image's cached path")
    end
  end

  local poster_url = url .. "-poster-only"
  local poster = cache_path(poster_url)
  write(poster, png)
  assert(image.get_video_cached(poster_url) == poster and image.get_cached(poster_url) == poster)
  write(poster, png:sub(1, 24))
  assert(image.image_dimensions(poster) == 4, "a PNG can already report dimensions from its partial header")
  assert(not image.get_video_cached(poster_url) and not image.get_cached(poster_url))
end

-- The document element owns SVG dimensions, including when an XML prolog precedes it.
do
  local url = "https://example.invalid/logo.svg"
  local path = cache_path(url, ".svg")
  local icon = '<svg width="24" height="24"></svg>'
  write(path, "<!doctype html><html><body>" .. icon .. "<form>Please sign in</form></body></html>")
  assert(not image.image_dimensions(path) and not image.get_cached(url) and not image.get_video_cached(url))
  write(
    path,
    '\239\187\191<?xml version="1.0"?>\n<!-- '
      .. icon
      .. ' -->\n<!DOCTYPE svg [<!-- ]> --><?layout ]>?><!ENTITY name "x > y">]>\n'
      .. '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 31 19"/>'
  )
  local w, h = image.image_dimensions(path)
  assert(w == 31 and h == 19 and image.get_cached(url) == path and image.get_video_cached(url) == path)
end

fail_spawn = true
local values, receive, reasons = receiver()
image.download_async("https://example.invalid/spawn.png", receive)
wait_for(function()
  return #values == 1
end)
assert(not values[1] and vim.fn.filereadable(jobs[#jobs].output) == 0, "spawn failure leaked staging output")
assert(reasons[1] == "could not run curl")
fail_spawn = false
for i, result in ipairs {
  { code = 28, stdout = "200" },
  { code = 124, signal = 15 },
  { code = 124, signal = 9 },
} do
  local before = #jobs
  image.download_async("https://example.invalid/spawn.png", receive)
  wait_for(function()
    return #jobs == before + 1
  end)
  jobs[#jobs].callback(result)
  wait_for(function()
    return #values == i + 1
  end)
  assert(reasons[i + 1] == "timed out", vim.inspect(result))
  assert(messages[#messages]:find("(exit " .. result.code .. "): timed out", 1, true), messages[#messages])
end

local custom_calls, stage, complete = 0, nil, nil
image.set_download_fn(function(_, output, callback)
  custom_calls = custom_calls + 1
  stage, complete = output, callback
  assert(output:sub(1, 1) == "/" and output:match "%.png$", "custom output must remain absolute and preserve suffix")
  write(output, png)
  return true
end)
local custom_url = "https://example.invalid/custom.png"
values, receive = receiver()
image.download_async(custom_url, receive)
image.download_async(custom_url, receive)
wait_for(function()
  return custom_calls == 1
end)
assert(#values == 0 and not image.get_cached(custom_url))
complete(true)
wait_for(function()
  return #values == 2
end)
assert(values[1] == values[2] and values[1] ~= stage and image.get_cached(custom_url) == values[1])
assert(vim.fn.filereadable(stage) == 0)
values, receive, reasons = receiver()
local failed_url, failures = "https://example.invalid/custom-fail.png", {}
image.download_video_async(failed_url, receive, failures)
wait_for(function()
  return custom_calls == 2
end)
complete(false)
wait_for(function()
  return #values == 1
end)
assert(not values[1] and not reasons[1] and vim.fn.filereadable(stage) == 0)
assert(messages[#messages]:find("custom media downloader reported failure", 1, true))
assert(image.preview_download_error(failed_url, failures, true, image.get_video_cached) == false)
image.download_video_async(failed_url, function(...)
  assert(select("#", ...) == 1, "a remembered generic failure should still call back with just nil")
  receive(...)
end, failures)
assert(#values == 2 and not reasons[2] and custom_calls == 2, "a generic download failure was retried")
image.set_download_fn(function(_, output)
  custom_calls = custom_calls + 1
  stage = output
  write(output, png)
  error "controlled custom downloader failure"
end)
values, receive, reasons = receiver()
image.download_async("https://example.invalid/custom-throw.png", receive)
wait_for(function()
  return #values == 1
end)
assert(not values[1] and not reasons[1] and vim.fn.filereadable(stage) == 0)
local process_count = #jobs
for _, url in ipairs { "file:///tmp/a", "ftp://example.invalid/a", "https://example.invalid/\n-a", "http://a/\0", 123 } do
  values, receive = receiver()
  image.download_async(url, receive)
  image.download_video_async(url, receive)
  assert(#values == 2 and not values[1] and not values[2])
end
assert(custom_calls == 3 and #jobs == process_count, "invalid URLs caused downloader side effects")
image.set_download_fn(function(_, output, callback)
  write(output, "\0\0\0\x18ftypmp42\0\0\0\0")
  callback(true)
  return true
end)
values, receive = receiver()
image.download_async("https://example.invalid/video-as-image.png", receive)
wait_for(function()
  return #values == 1
end)
assert(values[1] and values[1]:match "%.mp4$", "video content lost its corrected published extension")
image.set_download_fn(nil)

-- A successful transfer can still return an empty file, a login page or an
-- output that cannot be published. Shared readers receive one useful reason.
for _, video in ipairs { false, true } do
  for _, outcome in ipairs { "missing", "empty", "invalid", "truncated", "rename" } do
    messages = {}
    local url = "https://example.invalid/" .. outcome .. "-" .. tostring(video) .. ".png"
    local download = video and image.download_video_async or image.download_async
    local before = #jobs
    values, receive = receiver()
    download(url, receive)
    download(url, receive)
    wait_for(function()
      return #jobs == before + 1
    end)
    local job = jobs[#jobs]
    local expected
    if outcome == "missing" then
      os.remove(job.output)
      expected = "download produced no file"
    elseif outcome == "empty" then
      write(job.output, "")
      expected = "download produced an empty file"
    elseif outcome == "invalid" or outcome == "truncated" then
      local login = '<html><body><svg width="24" height="24"></svg><form>Please sign in</form></body></html>'
      write(job.output, outcome == "truncated" and png:sub(1, 24) or login)
      expected = "not a supported image or video"
    else
      write(job.output, png)
      expected = "could not publish downloaded media to the cache: EACCES"
    end
    local rename = uv.fs_rename
    if outcome == "rename" then
      uv.fs_rename = function()
        return nil, "EACCES: controlled cache permission failure"
      end
    end
    job.callback { code = 0 }
    wait_for(function()
      return #values == 2
    end)
    uv.fs_rename = rename
    assert(not values[1] and not values[2] and not image.get_cached(url) and not image.get_video_cached(url))
    assert(vim.fn.filereadable(job.output) == 0 and vim.fn.filereadable(cache_path(url)) == 0)
    assert(#messages == 1 and messages[1]:find(expected, 1, true), vim.inspect(messages))
    assert(messages[1]:find(":checkhealth md-render", 1, true))
  end
end

for _, in_memory in ipairs { false, true } do
  local url = "https://example.invalid/stale-reader-" .. tostring(in_memory) .. ".png"
  local path = cache_path(url)
  if in_memory then
    write(path, png)
    assert(image.get_cached(url) == path)
  end
  write(path, "legacy incomplete image")
  local is_video_content, published = image.is_video_content, false
  image.is_video_content = function(input)
    local recognized = is_video_content(input)
    if input == path then
      assert(not recognized)
      -- A peer finishes after this reader saw invalid bytes, before its miss returns.
      write(path .. ".peer", png)
      assert(uv.fs_rename(path .. ".peer", path))
      published = true
    end
    return recognized
  end
  local stale = image.get_cached(url)
  image.is_video_content = is_video_content
  assert(published and not stale)
  assert(image.image_dimensions(path) == 4, "stale reader deleted its peer's completed cache")
  assert(image.get_cached(url) == path, "reader did not discover the completed replacement")
end
vim.fn.delete(temp, "rf")
print "Downloads: literal URLs, staged built-in/custom publication, bounded jobs, validation, and failure cleanup passed"
