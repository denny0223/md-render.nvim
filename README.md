# md-render.nvim

**English** · [正體中文（台灣）](README.zh-TW.md) · [日本語](README.ja.md)

This fork of [delphinus/md-render.nvim](https://github.com/delphinus/md-render.nvim) adds an optional Snacks backend for static images and diagrams in Kitty/tmux, viewport fitting, and an image tab with zoom and pan. See the [Neovim configuration](https://github.com/denny0223/.nvim) for a complete setup.

A Markdown rendering engine for Neovim. Transforms raw Markdown into richly highlighted, interactive content — right inside your editor. Edit alongside a live preview with synchronized scrolling, read in a floating window or tab, or use the pager for `less`-like reading from the command line.

## Getting started

1. Check the [requirements](#requirements), then choose one [installation method](#installation).
2. To use this fork's Kitty/tmux support, viewport fitting, and image zoom/pan, follow the [Snacks image setup](#optional-snacks-image-backend). The basic installation keeps the native backend, which also supports animation and video.
3. Restart Neovim after installing and configuring the plugins, then open a Markdown file. Choose a workflow from its source window:

| Task | Command | Close the preview |
|---|---|---|
| Write with a live preview on the right | `:botright vert MdRender split` | Switch to the preview window, then run `:q` |
| Read in a tab | `:MdRender tab` | Press `q` |

If checkboxes or fold arrows are hard to distinguish, you can [change the icon style](#icon-fonts-and-unicode-fallback).

The split keeps focus in the source window so you can keep editing; the preview updates without saving. In Normal mode, `<C-w>p` (Ctrl-w then p) selects the previous window; immediately after opening the split, that is the preview. The [keymap examples](#keymaps) include an optional `<leader>ms` shortcut.

With Snacks and `magick` configured, press Enter on a loaded image in the preview to open its [image tab](#image-tab-keys) for zoom and pan.

For the full [key reference](#keymaps), [commands](#commands), and [troubleshooting](#faq--troubleshooting), see below.

The complete [reference manual](doc/md-render.txt), including the library API, is also available inside Neovim with `:help md-render-contents@en`. Use `:help md-render-contents@tw` for Traditional Chinese (Taiwan), or `:help md-render-contents@ja` for Japanese.

<figure align="center">
  <img src="https://github.com/user-attachments/assets/6c51f971-84bb-49fe-aaff-21db40712187" width="900" height="685" alt="md-render.nvim showcase: inline formatting, tables, callouts, code blocks, images, video, and Mermaid diagrams" />
</figure>

## Highlights

- **Rich inline formatting** — italic (`*text*`, `_text_`), bold (`**text**`, `__text__`), strikethrough (`~text~`, `~~text~~`), inline code, links, and Obsidian `==highlight==`, all rendered in-place
- **Tables** — box-drawing borders, column alignment, automatic wrapping, and inline formatting, including inside blockquotes, list items, and callouts. Use `one<br>two` to put two lines in a Markdown or HTML table cell.
- **Callouts & folds** — GitHub and Obsidian alert types with colored borders, icons, and folding you can toggle by clicking or with `za` / `<CR>`
- **Code blocks** — fenced blocks with treesitter syntax highlighting; expandable when truncated (click or `za` / `<CR>`). List numbers stay literal, and reference definitions inside the block do not define document links.
- **Images** — local and web images (PNG, JPEG, WebP, GIF, animated GIF) displayed inline via terminal graphics protocol. `<picture>` follows Neovim’s `background` option. It uses the first URL from the first matching `srcset`, falling back to `<img>`.
- **HTML** — In a paragraph, `<p>` and `<div>` start a new line. A `<picture>` can start mid-sentence. Images in prose appear as links with their alt text. On image-only lines, HTML and Markdown images appear in source order.
- **Video** — local and web video (MP4, WebM, MOV, AVI, MKV, M4V) played as animated frames inline
- **Mermaid diagrams** — rendered as images inline
- **PlantUML diagrams** — rendered as images inline by a local renderer, or by a server you name
- **CommonMark paragraphs** — soft-wrapped source lines join into one paragraph, including a list item's continuation lines and a blockquote body; no extra space is inserted between CJK characters
- **CJK spacing around inline markers** — the spaces in `これは **強調** です。`, written only so that lenient parsers notice the `**`, are closed up on screen; they stay when a neighbour is narrow, as in `これは **API** です。`
- **Nested block structure** — a blockquote, callout, or fenced code block indented to a list item's content is rendered in place, not as literal text
- **CJK-aware word wrapping** — JIS X 4051 kinsoku shori + optional [BudouX](https://github.com/google/budoux) phrase segmentation via [budoux.lua](https://github.com/delphinus/budoux.lua)
- **Clickable links** — mouse click to open URLs; hover a link to preview its destination (long URLs are shortened); OSC 8 hyperlink support for compatible terminals
- **Autolinks** — angle-bracket URI/email links, bare HTTP(S), `www.`, email, `mailto:` and `xmpp:` forms; balanced URL parentheses stay in the destination, and shortened labels retain the full target. Angle-link contents and `www.` URLs retain literal source text. Bare HTTP(S) also accepts single-label hosts and adjacent prose.
- **`<details>` support** — collapsible sections you can toggle by clicking or with `za` / `<CR>`, respecting the `open` attribute
- **Status footer** — the floating preview shows the file name, your position in the source, and a box-drawing progress bar on its bottom border, without stealing a content row or touching your statusline
- **Library API** — use the rendering engine programmatically from your own plugins

Tables use the available window width by default. A global width limit or an explicit `max_width` also limits tables; see [Rendering width](#rendering-width). Use `zh` / `zl` to scroll horizontally when a table is wider than the window.

<figure align="center">
  <img src="assets/screenshot-rendering.png" width="672" height="751" alt="Inline formatting, tables, callouts, code blocks, and CJK line-breaking" />
  <figcaption><em>Static preview: inline formatting, tables, callouts, code blocks, and CJK line-breaking</em></figcaption>
</figure>

## Try it yourself

After [installing and configuring the plugin](#installation), you can open the bundled showcase with the pager. Cloning the repository alone does not install the plugin into Neovim:

```bash
git clone https://github.com/denny0223/md-render.nvim
cd md-render.nvim
nvim +"MdRender pager" assets/showcase.md
```

Or, once the plugin is installed, run `:MdRender demo` to see a built-in demo of every supported notation.

## Requirements

- Neovim >= 0.12 (check `nvim --version`; uses `vim.api.nvim_ui_send` for terminal writes)
- For inline images and video with the default native backend (`kitty`): a terminal supporting the [Kitty graphics protocol](https://sw.kovidgoyal.net/kitty/graphics-protocol/).
  Verified on [WezTerm](https://wezfurlong.org/wezterm/), [Kitty](https://sw.kovidgoyal.net/kitty/), and [Ghostty](https://ghostty.org/) (macOS/Linux).
  A GUI such as [ng](https://github.com/Shougo/ng) can report its cell size and request direct image data by rejecting file transfers.
- The optional [Snacks backend](#optional-snacks-image-backend) also requires Unicode placeholders. Its documented setup targets Kitty, directly or inside tmux.

<details>
<summary><strong>Dependencies by feature</strong></summary>

These dependencies are optional for basic Markdown rendering, but required for the features that use them. Plugin managers install Neovim plugins; install command-line tools on the host running Neovim (the remote host when using SSH) and make them available on its `$PATH`.

| Dependency | Purpose | Fallback |
|---|---|---|
| [curl](https://curl.se/) | Download web images and video | Custom function via `set_download_fn()` |
| [snacks.nvim](https://github.com/folke/snacks.nvim) | Optional image backend, viewport fitting, and focused image tabs | Default native backend remains available; it does not provide these fork features |
| [FFmpeg](https://ffmpeg.org/) (`ffmpeg` / `ffprobe`) | Native JPEG/WebP → PNG conversion; GIF / video frame extraction for both backends | Falls back to ImageMagick (images only; video requires ffmpeg) |
| [ImageMagick](https://imagemagick.org/) (`magick`) | Snacks image conversion and image-tab zoom/pan; native image conversion and shared GIF frame extraction | Native conversion can use the tools below. The image tab requires `magick`, including for PNG; `ffmpeg`, `sips`, or an installation providing only `convert` cannot replace it |
| [Mermaid CLI](https://github.com/mermaid-js/mermaid-cli) (`mmdc`) and its headless browser | Render Mermaid diagrams with either backend | Retains the code block if unavailable. Optional npm fallback requires `mermaid_allow_npx = true`, Node.js/npm and the browser |
| [PlantUML](https://plantuml.com/) 1.2020.11+ (`plantuml`, or `java` with `$PLANTUML_JAR`) | Render PlantUML diagrams as images | A PlantUML server, if you name one (needs curl); otherwise the fence stays a code block |
| [budoux.lua](https://github.com/delphinus/budoux.lua) | CJK phrase-level line breaking (BudouX) | Character-level splitting (kinsoku rules still apply) |
| Treesitter parsers | Syntax highlighting in code blocks | Code blocks rendered without highlighting |
| [nvim-web-devicons](https://github.com/nvim-tree/nvim-web-devicons) or [mini.icons](https://github.com/echasnovski/mini.icons) | File type icons in code block headers | Built-in icon table |

Static conversion in the **native backend** and frame extraction in both backends try tools in this order. [Snacks conversion](https://github.com/folke/snacks.nvim/blob/main/docs/image.md) uses ImageMagick for static non-PNG images.

| Use case | 1st | 2nd | 3rd |
|---|---|---|---|
| Static image conversion (JPEG/WebP → PNG) | `sips` (macOS) | `ffmpeg` | `magick` |
| Animated GIF frame extraction | `ffmpeg` | `magick` | — |
| Video frame extraction | `ffmpeg` | — | — |

</details>

## Installation

The examples below use the default native backend (`kitty`). For Kitty/tmux images, viewport fitting, and zoom/pan, follow [Optional Snacks image backend](#optional-snacks-image-backend) as well. Use this fork's default branch: its inherited upstream release tags do not include those features, so the lazy.nvim examples use `version = false`.

After installation, restart Neovim, run `:MdRender demo` to load the plugin (including lazy-loaded setups), then `:checkhealth md-render`. Install only the tools needed by your chosen features; for Snacks, also run `:checkhealth snacks`.

### lazy.nvim

```lua
{
  "denny0223/md-render.nvim",
  version = false,
  cmd = "MdRender",
  dependencies = {
    { "nvim-tree/nvim-web-devicons", version = "*" }, -- optional: file type icons in code blocks
    { "delphinus/budoux.lua", version = "*" }, -- optional: CJK phrase-level line breaking
  },
  keys = {
    { "<leader>ms", "<cmd>botright vert MdRender split<CR>", desc = "Open Markdown preview on the right" },
    { "<leader>mp", "<Plug>(md-render-preview)",     desc = "Markdown preview (toggle)" },
    { "<leader>mt", "<Plug>(md-render-preview-tab)", desc = "Markdown preview in tab (toggle)" },
    { "<leader>md", "<Plug>(md-render-demo)",        desc = "Markdown render demo" },
  },
}
```

### vim.pack (Neovim 0.12+)

```lua
vim.pack.add({
  "https://github.com/denny0223/md-render.nvim",
  -- optional:
  "https://github.com/nvim-tree/nvim-web-devicons",
  "https://github.com/delphinus/budoux.lua",
})
```

### mini.deps

```lua
local add = MiniDeps.add
add({
  source = "denny0223/md-render.nvim",
  depends = {
    "nvim-tree/nvim-web-devicons", -- optional
    "delphinus/budoux.lua",        -- optional
  },
})
```

### Icon fonts and Unicode fallback

The default icon style, `auto`, uses Nerd Font icons when `vim.g.have_nerd_font` is `true` or the number `1`. With any other value, including an unset preference, it uses standard Unicode icons.

After upgrading, you may see emoji or fewer file-type icons. To keep the Nerd Font style, add this line to your configuration after md-render loads.

```lua
require("md-render.icons").setup { style = "nerd" }
```

Use `style = "unicode"` to always use standard icons. You can try either style by running the line with `:lua` and reopening the preview. Run `:checkhealth md-render` to see how the style was chosen. For monochrome emoji and font troubleshooting, see `:help md-render-icons` ([reference](doc/md-render.txt)).

### Playback and Mermaid fallback

GIF/video autoplay is enabled by default; Mermaid's `npx` fallback is disabled. These are the defaults, configured before opening a preview:

```lua
require("md-render.image").setup {
  autoplay = true,
  mermaid_allow_npx = false,
}
```

With `autoplay = false`, both backends show the first frame; image tabs start paused and Space still starts playback. Frame preparation still requires FFmpeg for videos; GIFs can use FFmpeg or ImageMagick. With `mermaid_allow_npx = false`, only an installed `mmdc` is used; without it, Mermaid stays a code block. Merge these options into your existing image setup, including `backend = "snacks"` if selected. For ordinary text headings, use `:MdRender textsize off`.

Remote images and videos load automatically in document previews and configured Telescope/Snacks picker previews. Changing a picker selection can start requests without `:MdRender toggle`. The built-in downloader supports HTTP(S) and HTTP(S) redirects, treats URLs literally, and ignores `.curlrc`; proxy and CA environment settings still apply. Use `set_download_fn()` for custom authentication.

### Optional Snacks image backend

This setup enables static images, diagrams, viewport fitting, and focused image tabs. It requires:

- [snacks.nvim](https://github.com/folke/snacks.nvim), loaded and configured before opening an md-render preview.
- Kitty with Unicode placeholder support. Inside tmux, add `set -g allow-passthrough on` to your tmux configuration and reload it. Other terminals supported by Snacks have not been verified with this integration; the native backend's terminal list above does not establish Snacks compatibility.
- ImageMagick with the `magick` command on Neovim's `$PATH` for the complete image workflow, including zoom/pan. Installing only FFmpeg or `sips` is insufficient.
- For Mermaid, the Mermaid CLI (`mmdc`, or an explicitly enabled `npx` fallback) and its headless browser. Snacks handles image display; it does not replace the diagram renderer. No browser window is opened.

For lazy.nvim, use this in place of the basic md-render spec above. Keep the optional icon/BudouX dependencies if you use them:

```lua
{
  "denny0223/md-render.nvim",
  version = false,
  cmd = "MdRender",
  dependencies = {
    {
      "folke/snacks.nvim",
      lazy = false,
      priority = 1000,
      opts = {
        image = {
          enabled = true,
          doc = { enabled = false },
          math = { enabled = false },
        },
      },
    },
  },
  config = function()
    require("md-render.image").setup({ backend = "snacks" })
  end,
  keys = {
    { "<leader>ms", "<cmd>botright vert MdRender split<CR>", desc = "Open Markdown preview on the right" },
    { "<leader>mp", "<Plug>(md-render-preview)",     desc = "Markdown preview (toggle)" },
    { "<leader>mt", "<Plug>(md-render-preview-tab)", desc = "Markdown preview in tab (toggle)" },
    { "<leader>md", "<Plug>(md-render-demo)",        desc = "Markdown render demo" },
  },
}
```

For vim.pack, add `"https://github.com/folke/snacks.nvim"` to the `vim.pack.add()` list. For mini.deps, add `"folke/snacks.nvim"` to md-render's `depends` list. After both plugins have loaded, configure them in this order:

```lua
require("snacks").setup({
  image = {
    enabled = true,
    doc = { enabled = false },
    math = { enabled = false },
  },
})
require("md-render.image").setup({ backend = "snacks" })
```

If you already configure Snacks, merge these `image` options into its existing configuration; do not call `setup()` a second time. Disabling Snacks' document and math rendering lets md-render own the Markdown preview; those Snacks features are not needed by this integration.

After loading the plugins, check the setup:

1. Run `:checkhealth md-render` to check the selected backend, tools, heading status, and cache location. Also run `:checkhealth snacks` for the Snacks setup.
2. Inside tmux, `tmux show-options -gv allow-passthrough` should print `on` or `all`.
3. In Kitty, open a Markdown file containing a local PNG and run `:MdRender tab`. Wait for the image to appear, place the cursor on it or its title, and press Enter to verify that its image tab opens. Tool availability alone does not verify terminal display.

Both backends play animated GIFs and videos. The Snacks backend uses Kitty animation support, including inside tmux; video frame extraction requires `ffmpeg`. The Snacks backend prepares images throughout the document, including off-screen images; diagram rendering, downloads, and frame extraction share a two-job limit across previews, and work already running may finish into the cache after closing a preview. Image-heavy documents therefore do more work up front.

Automatic layout uses the available window width instead of the native backend's default 80-column cap. Images fit proportionally within that width and the window height minus six rows, without enlarging beyond their original pixel size. A global width limit also applies to Snacks; an explicitly supplied `max_width` takes precedence. See [Rendering width](#rendering-width) and [Image tab keys](#image-tab-keys).

## Comparison with similar plugins

<details>
<summary><strong>Why not other Markdown previewers?</strong></summary>

- **[markdown-preview.nvim](https://github.com/iamcco/markdown-preview.nvim)** — Excellent for true browser-quality rendering, but requires a browser context. md-render runs entirely inside the terminal.
- **[render-markdown.nvim](https://github.com/MeanderingProgrammer/render-markdown.nvim)** — Beautiful in-buffer rendering, but modifies the editing buffer itself. md-render keeps your editing buffer untouched and renders into a separate floating/tab window or pager view.
- **[mcat](https://github.com/Skardyy/mcat)** — Closest in spirit (a pure-terminal Markdown renderer), but lacks complex layout features like auto-folding tables, click-to-toggle folds, and CJK word wrapping.

md-render.nvim aims to be a dedicated previewer that runs entirely in the terminal, with rich layout support and first-class CJK handling.

</details>

## Keymaps

The plugin provides `<Plug>` mappings but does **not** set any default keybindings. Map them yourself:

```lua
vim.keymap.set("n", "<leader>ms", "<cmd>botright vert MdRender split<CR>", { desc = "Open Markdown preview on the right" })
vim.keymap.set("n", "<leader>mp", "<Plug>(md-render-preview)",     { desc = "Markdown preview (toggle)" })
vim.keymap.set("n", "<leader>mt", "<Plug>(md-render-preview-tab)", { desc = "Markdown preview in tab (toggle)" })
vim.keymap.set("n", "<leader>md", "<Plug>(md-render-demo)",        { desc = "Markdown render demo" })
```

Use the `<leader>ms` example from the Markdown source window to open a preview on the right. Each invocation opens a new window; see [Source/render split](#sourcerender-split) for navigation and closing.

| `<Plug>` mapping | Description |
|---|---|
| `<Plug>(md-render-preview)` | Toggle a floating preview window for the current Markdown buffer |
| `<Plug>(md-render-preview-tab)` | Toggle a tab preview for the current Markdown buffer |
| `<Plug>(md-render-toggle)` | Toggle the current window between source and render mode in place |
| `<Plug>(md-render-auto)` | **[experimental]** Toggle auto mode (render outside Insert) for the current buffer |
| `<Plug>(md-render-split)` | Open a split showing source and rendered Markdown |
| `<Plug>(md-render-demo)` | Show a demo window with all supported Markdown notations |

### In-preview keys

Inside a rendered preview (floating, tab, split, in-place toggle, or pager), these buffer-local keys are set automatically in Normal mode. `[[` / `]]` also work in Visual mode:

| Key | Action |
|---|---|
| `za` | Toggle the fold / expandable region under the cursor (no-op elsewhere) |
| `zo` / `zc` | Open / close the containing block; counts include enclosing blocks |
| `zO` / `zC` / `zA` | Recursively open / close / toggle folds under the cursor |
| `zR` / `zM` | Open / close all foldable and expandable blocks |
| `zj` / `zk` | Next fold start / previous fold end; counts work |
| `[[` / `]]` | Previous / next heading; counts work without wrapping |
| `gO` | List full heading titles with their Markdown level in a native location list; Enter jumps to the selected heading |
| `<CR>` | Follow a heading or footnote link within the document, open an image (Snacks backend), or toggle a fold / expandable region |
| `gf` / `gF` | Open local links; `gF` also jumps to the specified source line |
| `<C-w>f` / `<C-w>F` | Follow the local link in a split; `<C-w>gf` / `<C-w>gF` use a new tab |
| `<C-]>` / `g]` / `g<C-]>` | Follow a heading, footnote, or file link through native tag navigation |
| `<C-w>]` / `<C-w>g]` / `<C-w>g<C-]>` | Follow a link with native split-tag navigation |
| `gx` | Jump to an internal anchor or open the exact external URL / absolute local path with the system handler |
| `<C-LeftMouse>` / `g<LeftMouse>` | Follow the clicked link through tag navigation |
| `<LeftMouse>` | Toggle folds, expand regions, and open links by clicking |
| `q` / `<Esc>` / `<C-c>` | Close the window (floating / tab mode only) |
| `q` | Quit Neovim with unsaved-buffer protection (pager only) |

Use Enter on links such as `#heading` or a footnote reference to jump within the document; percent-encoded fragments work, and `#` goes to the top. Internal jumps and heading motions enter the native jumplist for `Ctrl-O` / `Ctrl-I`. Visual `gx` keeps Neovim's selected-text behavior.

`Ctrl-]` and its tag aliases record a real native tag stack: return with `Ctrl-T` / `:pop`, and move forward with `:tag`. File targets stay in the operated window. Outside links, file and tag commands retain native lookup and counts. `<C-w><C-f>` and `<C-w><C-]>` are also supported. Native window restrictions still apply to floating previews.

`gf` resolves the link destination relative to its source Markdown file, independently of the working directory. Markdown targets keep the current preview window; other files open for editing in the original source window, closing floating/tab previews. Pager opens other files and directories in the currently operated window. `Ctrl-O` returns to the preceding rendered document with its reading position and folds; after editing another file, that rendered return uses the source window. Outside links, native `gf` still works; Markdown targets stay rendered.

Outside pager mode, directories open in the original source window through the configured directory browser (such as netrw), closing floating/tab previews. The browser retains its own navigation and buffer lifecycle.

`Ctrl-O` and `Ctrl-I` remain native Neovim commands. Each window keeps its own jumplist: when a preview hands off to the original source editing window, only the immediately preceding rendered document is guaranteed on return. Earlier preview history is not merged into that window.

Local links support relative paths, POSIX absolute paths, and `file:///` URLs, including encoded filenames, inline/reference links, and optional titles. Markdown targets stay rendered; cross-file fragments select a matching heading or footnote when present. Missing or unreadable files leave the preview unchanged. Windows/UNC paths remain outside this feature's scope.

Search (`/`, `?`, `n`, `N`), marks, Visual selection, yank, scrolling, and native window commands work on the displayed text. `gO` creates a heading snapshot; run it again after adding or removing headings. `:w`, `:update`, `:x`, and `ZZ` save the source; the preview's `[+]` reflects unsaved source changes. Editing and partial/append/alternate-file writes require switching to source first. After unloading the source, reload it before saving from the preview.

Reference links use the first valid definition, match labels with Unicode case folding and normalized whitespace, and resolve in table headers and cells. Valid definitions, including multiline and quoted definitions, are hidden even when unused; malformed definitions remain ordinary Markdown.

### Image tab keys

With the [Snacks backend](#optional-snacks-image-backend) configured and ImageMagick (`magick`) installed, press Enter on an image or its title to open a focused image tab. Use arrows or `hjkl` to move, `+/-` to zoom, `f` to see the whole image, `F` to restore the zoom and position you left with `f`, and `q` to return. These keys are set automatically in the image tab. The bottom row shows the selected image’s caption or source filename. Diagrams show their source location.

GIF and video tabs require Kitty 0.31 or newer and play automatically unless `autoplay = false`. Press Space to start, pause, or resume; zooming and panning preserve the playback state. Playback controls affect only the image tab.

Scroll the mouse wheel to zoom, or hold the left mouse button and drag to move the image. Vim-style navigation, Page Up/Down, Home/End, and counts are also supported. Press `?` or use `:help md-render-image-view` for the [complete reference](doc/md-render.txt).

Zoom uses the converted image's existing pixels; it does not regenerate a higher-resolution diagram.

## Commands

The plugin exposes a single `:MdRender` command with subcommands:

| Command | Description |
|---|---|
| `:MdRender` | Floating preview window (alias of `:MdRender float`) |
| `:MdRender float` | Toggle a floating preview window |
| `:MdRender tab` | Toggle a tab preview |
| `:MdRender toggle` | Toggle the current window between source and render mode in place |
| `:MdRender split` | Open a split showing source and rendered Markdown (honours `:vert`, `:tab`, `:topleft`, `:botright`) |
| `:MdRender auto [on\|off\|toggle]` | **[experimental]** Auto-toggle source/render based on Insert mode (per buffer) |
| `:MdRender textsize [on\|off\|toggle\|auto\|image\|native\|status]` | **[experimental]** Scale headings with auto selection, native text or images; inspect the active backend |
| `:MdRender pager` | Pager mode — full-screen, no chrome, `q` to quit Neovim |
| `:MdRender demo` | Show a demo window with all supported Markdown notations |

`float`, `tab`, `pager`, `toggle` and `split` take `width=N` to render that preview at a fixed width of `N` columns, as in `:MdRender float width=120`. See [Rendering width](#rendering-width).

Tab completion lists the subcommands for the first arg, `on` / `off` / `toggle` after `auto` and `textsize`, `auto` / `image` / `native` / `status` after `textsize`, and `width=` after the subcommands that take it.

Tab previews stay open when you switch tabs, including while viewing an image. `q` in the image tab returns to the document. `:MdRender tab` closes the current document's tab preview; invoked from another Markdown source, it replaces that preview with the new document.

> **Backwards compatibility.** The legacy top-level commands (`:MdRenderTab`, `:MdRenderToggle`, `:MdRenderSplit`, `:MdRenderAuto`, `:MdRenderPager`, `:MdRenderDemo`) still work and forward to the new dispatcher. They print a one-shot deprecation warning per Neovim session and will be removed in a future major version.

### Rendering width

Automatic layout follows the available window width when resized. By default, the native image backend caps ordinary text at 80 columns, while Snacks and tables use the available width. Set a global limit to control both ordinary text and tables in either backend:

```lua
vim.g.md_render_max_width = 120
```

The global limit follows the window up to the configured width. It is read when a preview is sized, including when an open preview is resized. Invalid values warn and use an 80-column limit; unset the option to restore the backend defaults.

The width is that of a whole rendered line, indent included. `width=N` on `:MdRender`, or `max_width` in the Lua API (`preview.show({ max_width = 120 })`), takes precedence and gives one preview a fixed width: it stays at that width when the window is resized. Supplying a width when reopening a cached toggle or split preview also updates that preview.

### In-place toggle

`:MdRender toggle` swaps the current window between the source Markdown buffer and a rendered view of it — without opening a new tab or floating window. This is designed for split layouts where you want, for example, code in one split and the rendered README in the other.

```vim
:vsplit README.md
:MdRender toggle
```

Behavior:

- The render buffer is **read-only** and reused across toggles (one render buffer per source).
- When the same source is shown in multiple windows, only the invoking window swaps. Edits from other windows update the preview automatically.
- Cursor position round-trips between source and render via the source-line mapping.
- `number`, `relativenumber`, and `list` are turned off on render-mode windows. The originals are stashed on the window and restored when toggling back to source.
- Inside render mode, `q` / `<Esc>` / `<C-c>` are **not** bound to close — call `:MdRender toggle` again to return to source mode. `<LeftMouse>`, `za`, and `<CR>` still toggle folds and expand regions (and `<LeftMouse>` opens links). With the Snacks backend, `<CR>` also opens images.

### Auto-toggle on Insert mode (experimental)

> **Experimental.** This feature is new and the UX may change. Please report issues or rough edges.

`:MdRender auto on` keeps the current buffer in render mode while in Normal mode and swaps back to source automatically when you start editing. Pass `off` to disable, or call `:MdRender auto` (or `:MdRender auto toggle`) to toggle. To opt every Markdown buffer in:

```vim
autocmd FileType markdown silent! MdRender auto on
```

See `:help :MdRender-auto` for behavior details — the `i` / `I` / `a` / `A` / `o` / `O` remaps, source-save forwarding, and the editing operations that are blocked on the read-only render buffer.

### Scaled headings (experimental)

Headings default to `auto`: **image → native OSC 66 → ordinary text**. Use `:MdRender textsize status` to check the active backend and fallback reason. After fixing the environment, run `:MdRender textsize auto` to retry.

| Mode | H1 | H2 | H3 | H4 | H5 | H6 |
|---|---|---|---|---|---|---|
| Image | 2× | 1.5× | 1.25× | 1× | 0.875× | 0.85× |
| Native | 2× | 1.75× | 1.5× | 1.4× | 1.25× | 1.17× |

Image and native layouts omit level icons and use a single rule below H1/H2. Ordinary-text layouts retain `#` through `######`, left-aligned within their container, with a double rule below H1 and a single rule below H2.

Native and image headings use ordinary text while a floating window above the preview overlaps them, even partially. Their selected rendering returns when the overlap is removed.

#### Try image headings

Run `:MdRender textsize image`, then `:MdRender toggle` to open a preview. Images require Neovim >= 0.12, Kitty >= 0.28, `termguicolors`, Python 3, PyGObject, Pycairo and Pango/PangoCairo. Automatic font sizing requires [Pango 1.44+](https://docs.gtk.org/Pango/method.FontMetrics.get_height.html). Install the Python packages and fonts on the Neovim host. Explicit `image` mode uses ordinary text when unavailable.

To change the font or base size:

```lua
require("md-render.text_size").setup {
  backend = "auto",
  image = { font = "Noto Sans Mono,Noto Sans Mono CJK TC", font_size = "auto", python = "python3" },
}
```

`font_size = "auto"` fits the font to the terminal cells; a positive pixel value overrides it. Images follow your heading and inline highlights. Unsupported glyphs/styles and headings inside `<details>` retain text. After changing fonts, run `:MdRender textsize image` to refresh.

Search, selection and cursor movement into a heading reveal the affected text without changing its layout or inserting markers. Internal anchors work with Enter or ordinary clicks; external links also support the terminal shortcut (Ctrl+Shift+click in Kitty). For terminal text selection, use `:MdRender textsize off` or return to source with `:MdRender toggle`.

Inside tmux, `auto` selects image headings when the following checks pass; otherwise it tries native headings, then ordinary text. Pending checks retain ordinary text. This requires one attached Kitty client with measured cell dimensions, RGB and hyperlink support, and a preview pane outside copy mode. Image headings remain visible when another pane is focused. Suspended clients wait until resumed. The tmux window must fit the client viewport; nested tmux and multiple clients are unsupported. Configure tmux with:

```tmux
set -g allow-passthrough all
set -as terminal-features ',xterm-kitty:RGB:hyperlinks'
```

`all` allows uploads during tmux redraws and from hidden panes; the plugin never changes this setting. Oversized uploads fall back to text instead of exceeding tmux’s `input-buffer-size`. Tmux image uploads are **quiet and unacknowledged** so replies cannot enter another pane or popup. Detectable capability/renderer errors keep text; silently lost or rejected uploads can leave blank headings. Use `:MdRender toggle` to read the source, or `:MdRender textsize off` for rendered text. After fixing the environment, retry with `:MdRender textsize image`. Direct Kitty still confirms uploads before hiding text.

Image headings are disabled on Windows. Linux with direct Kitty and SSH to Linux has been tested; tmux acceptance and its limits are described in the [tests](tests/README.md#tmux-image-headings). Other OS/client combinations and screen readers remain unverified.

#### Native text headings

Select `:MdRender textsize native` for Kitty >= 0.40 without image dependencies. Native headings preserve inline styles and links, and wrap to their painted width. If the available width is too narrow for scaling, or a heading contains control characters such as tabs, the whole document uses ordinary headings to preserve its text and hierarchy. Search, selection and unsupported highlights can still reveal individual headings as text.

In the active preview, moving through a heading’s left margin keeps the heading enlarged. When `cursorline` highlights text, the highlight spans both rows of the current segment unless it would obscure a visible `colorcolumn` guide. Moving into the text restores its ordinary size for accurate cursor positioning and keyboard link actions.

Native headings reserve two rows per wrapped line. Scrolling or redraws may briefly reveal plain text, and redraws can be more expensive. Telescope and Snacks picker previews do not use native scaling. See `:help md-render-text-size` for troubleshooting.

**Kitty through tmux:** native headings require tmux >= 3.6, which supplies popup focus events; older servers retain ordinary text. They support one attached Kitty client with `set -g allow-passthrough on` (or `all`, including Snacks) and `set -g focus-events on`. Reattach after changing focus reporting. The plugin reads tmux's terminal identification and pane geometry without changing tmux settings or sending version queries into pane input. Only the focused pane is enlarged: popups, copy mode and focus loss leave ordinary text, and returning restores enlargement automatically without switching backends. External redraws use the existing 500 ms recovery timer.

To prevent cursor movement from flashing ordinary headings, native tmux previews temporarily disable Neovim’s global `termsync`, affecting all windows in that Neovim process. The previous value returns when the last preview with enlarged headings closes or falls back, unless you explicitly changed it. tmux still batches its own terminal updates.

Start Neovim in the foreground and keep focus reporting enabled. Starting underneath an existing popup, suppressing `FocusLost`/`FocusGained`, and guaranteeing zero transient frames during tmux transitions are outside this support boundary. Multiple clients, linked windows, nested multiplexers and cropped windows retain ordinary text; `:MdRender textsize status` explains fallback or a focus pause.

Tested on Linux with Kitty 0.48.2, tmux 3.7c and Neovim 0.12.5, locally and through a loopback SSH PTY. Native headings can coexist with regular Snacks images. Image headings use the separate quiet transport described above; `auto` tries native support when image requirements are not met.

Fractionally scaled native headings (`##` to `######`) declare each text run's width in whole cells, while Kitty positions glyphs using the font's actual advances. When those widths differ, CJK text can have gaps between runs and Latin glyphs can be clipped at run ends, especially with fallback CJK fonts narrower than two cells. This also occurs without tmux and is tracked in [upstream #65](https://github.com/delphinus/md-render.nvim/issues/65). Use `:MdRender textsize off` if your font shows this limitation.

Use `:MdRender textsize off` to turn scaling off, or disable it in your configuration:

```lua
require("md-render.text_size").setup { enabled = false }
```

### Source/render split

<figure>
  <img src="https://github.com/user-attachments/assets/24999fe8-9ff0-4ca3-9bd1-b72ec5d7f33c" width="407" height="328" alt="Source/render split" />
  <figcaption><em>Source/render split — edits propagate live, including inline images</em></figcaption>
</figure>

To edit Markdown with a live preview on the right, run this from the source window:

```vim
:botright vert MdRender split
```

The preview opens at the far right of the current tab, including when other splits already exist. Focus stays in the source window. Edits appear without saving, and cursor/scroll position is synchronized in both directions.

In Normal mode, `<C-w>p` selects the previous window. Immediately after opening the split, this takes you to the preview. To close the preview, switch to its window and use `:q` or `<C-w>c`; plain `q` is not a close key in this mode.

Each invocation opens another window. From a source window it shows the preview; from a split or in-place preview it shows the source. Direction follows standard Vim split modifiers:

- `:MdRender split` — horizontal split
- `:vert MdRender split` — source and preview side by side; placement follows `splitright`
- `:tab MdRender split` — open the other view in a new tab
- `:topleft MdRender split` — place at the top
- `:botright MdRender split` — place at the bottom

See `:help :MdRender-split` for full behavior and the inline-image limitation.

### Pager mode

<figure>
  <img src="https://github.com/user-attachments/assets/3c8d94a2-7a7d-4d99-ac9c-1b69870fee67" width="682" height="446" alt="Pager mode" />
  <figcaption><em>Pager mode — browse Markdown like <code>less</code></em></figcaption>
</figure>

Use `:MdRender pager` to view Markdown files like `less`:

```bash
nvim +"MdRender pager" README.md
```

Add a shell alias for convenience:

```bash
alias mdless='nvim +"MdRender pager"'
mdless README.md
```

In pager mode, `gf` follows local links: Markdown stays rendered, while other files and directories open normally in the same window. Native `Ctrl-O` / `Ctrl-I` preserve the document history, reading position and folds. Focusing an editing buffer restores the editor UI and its normal keys; returning to pager hides the UI again. `q` runs `:keepjumps qa`, respecting unsaved changes; Neovim may show the buffer that needs saving.

Named files resolve relative links from their source directory. Unnamed/stdin Markdown uses the working directory captured when pager starts, even after `:cd`; set `filetype=markdown` for stdin. The Lua API's `buf_dir` option overrides that base. Neovim marks stdin content as modified, so `q` protects it too; save it to a file or explicitly use `:qa!` to discard it.

## Telescope Integration

<figure>
  <img src="https://github.com/user-attachments/assets/29fff5f5-d437-46d7-b92c-3d1a4bb21dd8" width="472" height="457" alt="Telescope integration" />
  <figcaption><em>Telescope previewer with md-render</em></figcaption>
</figure>

### Previewer

`require("md-render.telescope").previewer()` creates a previewer that can be
passed to any [telescope.nvim](https://github.com/nvim-telescope/telescope.nvim)
picker — builtin, extension, or custom:

```lua
local previewer = require("md-render.telescope").previewer()

require("telescope.builtin").find_files({ previewer = previewer })
require("telescope").extensions.egrepify.egrepify({ previewer = previewer })
```

The previewer automatically handles three kinds of files:

| File type | Behavior |
|---|---|
| Markdown (`.md`, `.markdown`) | Render the first 500 source lines with highlights, links, and images |
| Image / Video (PNG, JPEG, WebP, GIF, MP4, ...) | Inline display via Kitty graphics protocol |
| Other files | Falls back to telescope's default previewer with syntax highlighting |

The preview updates after the selection settles for 80 ms. For grep-based pickers, it scrolls to the matched line; matches beyond source line 500 use Telescope's default raw Markdown preview.

### `:Telescope md_render` Extension

A shortcut for builtin pickers. Wraps `telescope.builtin` pickers with the
md-render previewer. All arguments are passed through:

```vim
:Telescope md_render find_files
:Telescope md_render live_grep cwd=~/notes
:Telescope md_render grep_string search=TODO
```

## Snacks.nvim Integration

`require("md-render.snacks").preview()` creates a preview function for
[snacks.nvim](https://github.com/folke/snacks.nvim) pickers. It handles the
same three file types as the telescope previewer (Markdown, image/video, and
fallback).

Markdown previews respect Snacks' `picker.previewers.file.max_size` setting; larger files use its default previewer.

This picker integration is separate from the [Snacks image backend](#optional-snacks-image-backend). If Snacks is already configured, merge one of the following `picker` tables into that configuration instead of calling `setup()` again.

Configure it globally to apply to all pickers:

```lua
require("snacks").setup({
  picker = {
    preview = require("md-render.snacks").preview(),
  },
})
```

Or per-source:

```lua
require("snacks").setup({
  picker = {
    sources = {
      files = { preview = require("md-render.snacks").preview() },
      grep = { preview = require("md-render.snacks").preview() },
    },
  },
})
```

## FAQ / Troubleshooting

After loading the plugin, start with `:checkhealth md-render` for the selected image backend, required tools, heading status, and cache location. Follow the feature-specific checks below to verify actual terminal display. If a tool works in your shell but is missing here, compare `:echo exepath('mmdc')` (replace the name) and `:echo $PATH`. After installing or upgrading tools, restart Neovim and reopen the preview; detections are cached. Web images and videos can show a download error such as `HTTP 404` in place. If you see only `Failed` or `!`, check `:messages` for details.

<details>
<summary><strong><code>:MdRender</code> is not an editor command</strong></summary>

Check `:version` for Neovim 0.12+ and `:messages` for startup errors, then verify that your plugin manager has installed and loaded `denny0223/md-render.nvim`. For lazy.nvim, keep `cmd = "MdRender"` in the spec so typing the command loads the plugin. Cloning the repository alone does not install it; follow [Installation](#installation), then restart Neovim.

</details>

<details>
<summary><strong>Images don't show — only their alt text or filenames appear</strong></summary>

With the default native backend, inline image display requires a terminal supporting the [Kitty graphics protocol](https://sw.kovidgoyal.net/kitty/graphics-protocol/), such as **WezTerm**, **Kitty**, or **Ghostty**. For Kitty inside tmux, use the [Snacks setup and checks](#optional-snacks-image-backend), including `allow-passthrough`. Enabling tmux passthrough alone does not add tmux support to the native backend.

Over plain SSH to Kitty, the native backend sends PNG data through the terminal when `SSH_TTY` is set. Run conversion and diagram tools on the Neovim host. Animations and video can use substantial bandwidth.

When a floating window or completion menu covers an inline image, the native backend shows only the uncovered parts. If the backend has to resend the image to Ghostty, only the largest uncovered part stays visible. Images of unknown size disappear temporarily. Moving the window or menu away or closing it restores the image.

</details>

<details>
<summary><strong>Videos appear as a single static frame</strong></summary>

Check that `autoplay` is enabled in your image setup. With `autoplay = false`, a loaded video intentionally stays on its first frame. Both backends require `ffmpeg` in `$PATH` to prepare video frames, including that still frame. The Snacks backend plays those frames in Kitty, including inside tmux. Install FFmpeg via your package manager (e.g. `brew install ffmpeg`).

</details>

<details>
<summary><strong>Enter does not open an image tab</strong></summary>

Use a document preview such as `:MdRender tab`, select the [Snacks backend](#optional-snacks-image-backend), and check that `:echo executable('magick')` returns `1`. Wait for the image to finish loading, then place the cursor on it or its title before pressing Enter. The built-in `:MdRender demo` window does not provide this image-opening action.

</details>

<details>
<summary><strong>Mermaid diagrams don't render</strong></summary>

Mermaid rendering requires the `mmdc` binary from [@mermaid-js/mermaid-cli](https://github.com/mermaid-js/mermaid-cli) and its headless browser. Install it with `npm install -g @mermaid-js/mermaid-cli`; without it, Mermaid remains a code block by default. If `mmdc` is found but rendering fails, check `:messages`; run `mmdc -i diagram.mmd -o diagram.png` on a small diagram to diagnose browser or syntax errors. Every Mermaid launch uses a private working directory, so Puppeteer configuration from the viewed project or its ancestor directories is not loaded; supported `PUPPETEER_*` environment settings still apply. Explicitly setting `mermaid_allow_npx = true` also permits npm to download and execute a specified CLI version with an isolated project prefix. This avoids the viewed project's `.npmrc` and local packages, but still trusts your npm configuration, registry and the package's dependencies; those dependencies are not locked by the runtime fallback.

When the `npx` fallback needs to download the CLI or its headless browser, the first render can take several minutes.

</details>

<details>
<summary><strong>PlantUML diagrams don't render</strong></summary>

Fenced blocks tagged `plantuml` or `puml` are rendered locally when a `plantuml` binary is on your `PATH` (most package managers ship one), or when `java` is available and `$PLANTUML_JAR` points at a readable `plantuml.jar`. Install one of those and the fence becomes a diagram.

Local rendering requires PlantUML 1.2020.11 or newer and uses its [SANDBOX profile](https://plantuml.com/security), which blocks access to local files and URLs, including external includes. Older, unrecognized or unresponsive versions are treated as unavailable. It is a renderer policy, not an OS sandbox; the installed executable remains trusted.

There is no fallback unless you ask for one. PlantUML renders on a server by design, and rendering on somebody else's means sending the diagram there, so the plugin will not choose that for you — without a local renderer, a `plantuml` fence stays a code block. Name a server and it will be used:

```lua
require("md-render.image").setup {
  -- Your own instance, or "https://www.plantuml.com/plantuml" for the public
  -- one. Either way the diagram source is sent there, so pick knowing that.
  plantuml_server = "https://plantuml.example.com/plantuml",
}
```

The server also needs `curl` and controls its own security profile. Rendered diagrams are cached under `stdpath("cache")/md-render/plantuml`, keyed by the source and renderer policy/server identity. Local SANDBOX output and different servers do not share results.

</details>

<details>
<summary><strong>Where is the image cache, and how can I clear it?</strong></summary>

The persistent media cache is `stdpath("cache")/md-render`: downloaded images/videos, converted PNGs, diagrams, and animation frames. Neovim instances sharing this directory reuse files across sessions. There is no automatic expiration, eviction, or total-size quota. `image.reset_cache()` leaves cached files intact.

Offline reuse is best-effort and requires the cached files and tools; keep your own local attachments for durable offline use. Sensitive media and generated copies remain until cleared; deletion is not secure erasure. Snacks manages a separate cache.

To clear this plugin's cache:

1. Record the exact directory from `:checkhealth md-render` or `:lua print(require("md-render.image").cache_dir())`.
2. Stop **all Neovim instances sharing it** and related downloads, renderers, or conversion jobs.
3. After everything stops, remove **only that directory** with a file manager outside Neovim. Clear Snacks' cache separately if needed.

Restart Neovim and reopen the document. Recreating cleared media may need the original sources, tools, and network access.

Per-job limits do not bound total cache size or native decoders' peak memory and scratch-disk use. See [the cache reference](doc/md-render.txt) (`:help image.cache_dir()@en`) for limits and scope.

</details>

<details>
<summary><strong>Japanese text wrapping looks unnatural</strong></summary>

By default, md-render applies JIS X 4051 kinsoku shori (forbidden line-break rules) at the character level. For phrase-level segmentation that respects natural word boundaries in Japanese, install [budoux.lua](https://github.com/delphinus/budoux.lua) — the plugin will automatically detect and use it.

</details>

<details>
<summary><strong>The spaces around <code>**</code> disappeared in Japanese text</strong></summary>

That is deliberate. `これは **強調** です。` is usually written with those spaces so that a parser which only recognises a `**` surrounded by whitespace still sees the emphasis. CommonMark needs no such help — `これは**強調**です。` emphasises just fine — so once the markers are gone the spaces are pure markup and read as gaps. md-render closes them up when the characters on both sides are East Asian wide, the same rule it applies to the space CommonMark inserts at a soft line break.

A space next to a narrow character is left alone, so `これは **API** です。` and `これは **1** 番目` keep theirs. So does a space between two adjacent spans — in `**あ** **い**`, or in two links in a row, it is the only thing holding them apart on screen.

</details>

<details>
<summary><strong>Code blocks have no syntax highlighting</strong></summary>

Syntax highlighting requires the corresponding Treesitter parser to be available. Neovim bundles parsers for several languages, including Lua. Install additional parsers with [nvim-treesitter](https://github.com/nvim-treesitter/nvim-treesitter), or see `:help treesitter-parsers` for manual installation.

</details>

## Usage as a library

<details>
<summary><strong>Programmatic API</strong></summary>

Use the rendering engine to build highlighted content programmatically:

```lua
local md = require("md-render")

-- Render a single line of markdown
local text, highlights, links = md.Markdown.render("**bold** and [link](https://example.com)")

-- Build full document content
local ContentBuilder = md.ContentBuilder
local b = ContentBuilder.new()
b:render_document(lines, {
  max_width = 80,
  indent = "  ",
  repo_base_url = "https://github.com/user/repo",
  autolinks = {
    { key_prefix = "JIRA-", url_template = "https://jira.example.com/browse/JIRA-<num>" },
  },
})
local content = b:result()

-- Apply to a buffer
local buf = vim.api.nvim_create_buf(false, true)
local ns = vim.api.nvim_create_namespace("my_ns")
md.display_utils.apply_content_to_buffer(buf, ns, content)

-- Display images (requires a Kitty Graphics Protocol compatible terminal)
-- Images are automatically cleaned up when the window is closed.
local win = vim.api.nvim_get_current_win()
md.display_utils.setup_images(win, content, ns)
```

</details>

## Development

### Running Tests

```bash
make test
```

This requires Neovim and Python 3. It runs all `tests/*_test.lua` files via `nvim --headless` and the tooling checks in `tests/tooling_test.py`. New test files matching the `*_test.lua` pattern are picked up automatically. See [tests/README.md](tests/README.md) for dependencies and optional integration checks.

## License

MIT — see [LICENSE](LICENSE).

`lua/md-render/vendor/` is third-party code kept verbatim under its own license:
a copy of Neovim's `vim.async` (Apache-2.0), which gives Neovim 0.12 the async
runtime 0.13 has built in. See [its README](lua/md-render/vendor/README.md).
