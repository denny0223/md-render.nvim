"""Exercise real curl downloads and cross-process cache cleanup on loopback only."""

import argparse
import hashlib
import http.server
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import threading


def check_video_previews(repo, base, env, replies, requests):
    movie = (repo / "assets/demo/test.mp4").read_bytes()
    login = "<!doctype html><title>登入</title><form>請先登入以觀看影片</form>".encode("utf-16")
    old, repair, shared = "/attachment/opaque", "/session/video.mp4", "/attachment/shared"
    native = "/session/native.mp4"
    html = b"<!doctype html><html><body><form>Please sign in</form></body></html>"
    replies.update({
        old: [(200, movie)],
        repair: [(200, login), (200, movie)],
        native: [(200, html), (200, movie)],
        shared: [(503, b""), (200, movie)],
    })

    def preview(phase, path, gets, backend="snacks"):
        before = len(requests)
        result = subprocess.run(
            ["nvim", "--headless", "-n", "-i", "NONE", "-u", "NONE", "--noplugin",
             "-l", "tests/video_cache_worker.lua", phase, base + path, backend],
            cwd=repo, env=env, capture_output=True, text=True, timeout=30,
        )
        assert requests[before:] == [path] * gets, (phase, path, requests[before:], result.stderr)
        assert result.returncode == 0, f"{phase} {path}: {result.stdout}{result.stderr}"

    def cache_file(path, suffix):
        stem = hashlib.sha256((base + path).encode()).hexdigest()[:16]
        return next(Path(env["XDG_CACHE_HOME"]).glob("*/md-render/images")) / (stem + suffix)

    preview("rejected", repair, 1)
    assert not list(Path(env["XDG_CACHE_HOME"]).glob("*/md-render/images/*")), "login page entered the download cache"
    preview("ready", repair, 1)
    preview("ready", repair, 0)
    preview("seed", old, 1)
    preview("native", old, 0)
    preview("ready", old, 0)
    stale = cache_file(old, ".png")
    poster = (repo / "tests/fixtures/test_4x4.png").read_bytes()
    for original in (html, poster[:24], poster):
        stale.write_bytes(original)
        for backend in ("kitty", "snacks"):
            preview("siblings", old, 0, backend)
        assert stale.read_bytes() == original and cache_file(old, ".mp4").read_bytes() == movie
    preview("rejected", native, 1, "kitty")
    legacy = cache_file(native, ".mp4")
    assert not legacy.exists(), "native video published the login page"
    legacy.write_bytes(html)  # A previous version cached an HTTP 200 login response.
    preview("ready", native, 1, "kitty")
    assert legacy.read_bytes() == movie
    preview("ready", native, 0, "kitty")

    # Both movies keep the same sample data. Moving the data requires adjusting its chunk offsets.
    classic = bytearray(movie)
    classic[4:8] = b"free"
    moov = classic.rindex(b"moov") - 4
    assert int.from_bytes(classic[moov:moov + 4], "big") == len(classic) - moov
    free = b"\0\0\0\x08free"
    delayed = classic[:moov] + free * 61 + classic[moov:]  # moov is the 65th top-level atom.
    padding = free * 65
    offsets = classic.index(b"stco", moov) + 8
    entries = int.from_bytes(classic[offsets:offsets + 4], "big")
    for i in range(offsets + 4, offsets + 4 + 4 * entries, 4):
        classic[i:i + 4] = (int.from_bytes(classic[i:i + 4], "big") + len(padding)).to_bytes(4, "big")
    for name, content in (("late-moov", delayed), ("leading-padding", padding + classic)):
        path = "/classic/" + name
        replies[path] = [(200, content)]
        preview("ready", path, 1, "kitty")
        preview("ready", path, 0, "kitty")
        preview("ready", path, 0, "snacks")
    padding_only = "/classic/only-padding"
    replies[padding_only] = [(200, padding)]
    preview("rejected", padding_only, 1, "kitty")
    assert not cache_file(padding_only, ".png").exists()
    cache_file(padding_only, ".png").write_bytes(padding)
    replies[padding_only] = [(200, movie)]
    preview("ready", padding_only, 1, "kitty")

    preview("switch", shared, 2)
    print("Video previews: rejected login, repair, cold offline reuse by both backends, and image-to-video retry passed")


def main(require_snacks=False):
    curl = shutil.which("curl")
    snacks = (
        os.environ.get("MD_RENDER_SNACKS_PATH")
        and shutil.which("ffmpeg")
        and (shutil.which("magick") or shutil.which("identify"))
    )
    if require_snacks and not (curl and snacks):
        raise RuntimeError("Snacks video previews require MD_RENDER_SNACKS_PATH, curl, FFmpeg and ImageMagick")
    if not curl:
        print("Download integration skipped: curl unavailable")
        return
    repo = Path(__file__).resolve().parents[1]
    png = (repo / "tests/fixtures/test_4x4.png").read_bytes()
    requests = []
    replies = {}

    class Handler(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            requests.append(self.path)
            if self.path == "/redirect":
                self.send_response(302)
                self.send_header("Location", "ftp://127.0.0.1:1/forbidden")
                self.end_headers()
                return
            if self.path == "/missing.png":
                self.send_error(404)
                return
            data = {
                "/broken.png": b"not an image",
                "/truncated.jpg": bytes.fromhex("FFD8FFC0001108000C002203"),
            }.get(self.path, png)
            status = 200
            if self.path in replies:
                remaining = replies[self.path]
                status, data = remaining.pop(0) if remaining else (503, b"offline")
            self.send_response(status)
            self.send_header("Content-Length", str(len(data) + (100 if self.path == "/partial.png" else 0)))
            self.end_headers()
            self.wfile.write(data)

        def log_message(self, *_):
            pass

    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    try:
        with tempfile.TemporaryDirectory(prefix="md-render-download-integration-") as directory:
            temp = Path(directory)
            base = f"http://127.0.0.1:{server.server_port}"
            (temp / ".curlrc").write_text(f'url = "{base}/curlrc-trap"\n')
            source, local_image = temp / "source.puml", temp / "local.png"
            source.write_text("@startuml\nAlice -> Bob\n@enduml")
            local_image.write_bytes(png)
            originals = {path: path.read_bytes() for path in (source, local_image)}
            runner = temp / "check.lua"
            runner.write_text(r'''
local config = vim.json.decode(assert(os.getenv "MD_RENDER_SECURITY_CONFIG"))
package.path = config.repo .. "/lua/?.lua;" .. config.repo .. "/lua/?/init.lua;" .. package.path
local real_system, codes = vim.system, {}
vim.system = function(cmd, opts, callback)
  return real_system(cmd, opts, function(result)
    codes[#codes + 1] = result.code
    callback(result)
  end)
end
local image = require "md-render.image"
if config.phase ~= "populate" then
  assert((image.get_cached(config.base .. "/ordinary.png") ~= nil) == (config.phase == "reuse"), "unexpected download cache state")
end
local names = config.phase == "populate"
  and { "/ordinary.png", "/brace{a,b}.png", "/bracket[1-3].png", "/redirect", "/broken.png", "/partial.png", "/truncated.jpg", "/missing.png" }
  or { "/ordinary.png" }
for _, name in ipairs(names) do
  local done, output, reason
  image.download_async(config.base .. name, function(path, err) done, output, reason = true, path, err end)
  assert(vim.wait(20000, function() return done end), "download timed out: " .. name)
  local success = name == "/ordinary.png" or name == "/brace{a,b}.png" or name == "/bracket[1-3].png"
  assert((output ~= nil) == success, "unexpected result: " .. name)
  if success then assert(image.image_dimensions(output) == 4 and reason == nil) end
  if name == "/missing.png" then assert(reason == "HTTP 404", tostring(reason)) end
  if name == "/broken.png" then assert(reason == "unsupported media", tostring(reason)) end
  if name == "/redirect" then assert(codes[#codes] == 1, "redirect was not rejected as a forbidden protocol") end
  if name == "/truncated.jpg" then
    assert(codes[#codes] == 0, "JPEG rejection must follow a complete HTTP transfer")
    assert(not image.get_cached(config.base .. name), "truncated JPEG entered the cache")
  end
end
local executable = vim.fn.executable
vim.fn.executable = function(name) return (name == "plantuml" or name == "java") and 0 or executable(name) end
image.reset_cache()
image.setup { plantuml_server = config.base .. "/plantuml" }
local source = table.concat(vim.fn.readfile(config.source), "\n")
assert((image.get_plantuml_cached(source) ~= nil) == (config.phase == "reuse"), "unexpected diagram cache state")
local done, output = false, nil
image.render_plantuml_async(source, function(path) done, output = true, path end)
assert(vim.wait(20000, function() return done end) and output, "remote PlantUML download failed")
assert(image.image_dimensions(output) == 4)
vim.fn.writefile({ vim.json.encode {
  cache_dir = image.cache_dir(),
  download = image.get_cached(config.base .. "/ordinary.png"),
  diagram = output,
} }, config.result)
''')
            env = os.environ | {
                "XDG_CONFIG_HOME": str(temp / "xdg-config"),
                "XDG_DATA_HOME": str(temp / "xdg-data"),
                "XDG_CACHE_HOME": str(temp / "xdg-cache"),
                "XDG_STATE_HOME": str(temp / "xdg-state"),
                "NVIM_LOG_FILE": str(temp / "nvim.log"),
                "CURL_HOME": str(temp),
                "no_proxy": "127.0.0.1",
            }
            def run(phase):
                env["MD_RENDER_SECURITY_CONFIG"] = json.dumps({
                    "repo": str(repo), "base": base, "source": str(source),
                    "phase": phase, "result": str(temp / "result.json"),
                })
                result = subprocess.run(
                    ["nvim", "-n", "-i", "NONE", "--headless", "-u", "NONE", "--noplugin", "-l", str(runner)],
                    cwd=repo, env=env, capture_output=True, text=True, timeout=60,
                )
                assert result.returncode == 0, result.stdout + result.stderr
                assert all(path.read_bytes() == data for path, data in originals.items()), "source/local media changed"
                return json.loads((temp / "result.json").read_text())

            populated = run("populate")
            assert requests[:-1] == [
                "/ordinary.png", "/brace{a,b}.png", "/bracket[1-3].png", "/redirect", "/broken.png", "/partial.png", "/truncated.jpg", "/missing.png",
            ], requests
            assert requests[-1].startswith("/plantuml/png/~h"), requests
            populated_requests = requests.copy()
            cache_dir = Path(populated["cache_dir"])
            assert cache_dir.name == "md-render" and cache_dir.is_relative_to(temp / "xdg-cache"), cache_dir
            assert len(list((cache_dir / "images").iterdir())) == 3, "failed download left cache/staging output"
            assert len(list((cache_dir / "plantuml").iterdir())) == 1, "diagram staging output leaked"
            assert run("reuse") == populated, "fresh process did not reuse the same cache files"
            assert requests == populated_requests, "cache reuse made new HTTP requests"

            # Every Neovim worker and its awaited producers have exited before removal.
            shutil.rmtree(cache_dir)
            assert not cache_dir.exists()
            assert all(path.read_bytes() == data for path, data in originals.items()), "purge changed source/local media"
            assert run("rebuild") == populated, "fresh process did not rebuild the same cache entries"
            assert requests[len(populated_requests):] == ["/ordinary.png", populated_requests[-1]], requests
            print(f"Media cache lifecycle: {cache_dir}; reuse without HTTP, purge after exit, and rebuild passed")
            if snacks:
                check_video_previews(repo, base, env | {"XDG_CACHE_HOME": str(temp / "video-cache")}, replies, requests)
            else:
                print("Video previews skipped: set MD_RENDER_SNACKS_PATH and install FFmpeg and ImageMagick")
    finally:
        server.shutdown()
        server.server_close()
        thread.join()
    print("Download integration: literal URLs, ignored curlrc, protocol rejection, atomic publication, and PlantUML passed")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--require-snacks", action="store_true", help="fail if the Snacks video checks cannot run")
    main(parser.parse_args().require_snacks)
