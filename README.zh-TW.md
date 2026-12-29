# md-render.nvim

[English](README.md) · **正體中文（台灣）** · [日本語](README.ja.md)

這是 [delphinus/md-render.nvim](https://github.com/delphinus/md-render.nvim) 的 fork，新增可選用的 Snacks 圖片後端，支援 Kitty/tmux 中的靜態圖片與圖表、自動配合視窗大小，以及可縮放、平移的圖片分頁。也可以參考這份 [Neovim 設定](https://github.com/denny0223/.nvim)作為完整設定範例。

這個 Neovim 外掛能將 Markdown 原始文字轉為有語法醒目提示、可互動的預覽，直接顯示在編輯器中。可以一邊編輯、一邊查看同步捲動的預覽，也能使用浮動視窗、分頁，或從指令列啟動、類似 `less` 的分頁閱讀模式。

## 第一次使用

1. 先確認[系統需求](#系統需求)，再選擇一種[安裝方式](#安裝)。
2. 如果要使用這個 fork 的 Kitty/tmux 支援、自動調整圖片大小、縮放與平移，請完成 [Snacks 圖片後端設定](#選用-snacks-圖片後端)。基本安裝仍使用原生後端，也能播放動畫與影片。
3. 安裝並設定外掛後，重新啟動 Neovim，再開啟 Markdown 檔案。從原始文字視窗依需求選擇：

| 用途 | 指令 | 關閉預覽 |
|---|---|---|
| 一邊編輯，一邊在右側即時預覽 | `:botright vert MdRender split` | 先切到預覽視窗，再執行 `:q` |
| 在分頁中閱讀 | `:MdRender tab` | 按 `q` |

如果勾選框或摺疊箭頭難以辨認，可以[更換圖示樣式](#圖示字型與-unicode-替代方式)。

左右分割後，焦點會留在原始文字視窗，可以直接繼續編輯；不必存檔，預覽就會更新。剛開啟分割預覽時，在一般模式按 `<C-w>p`（先按 Ctrl-w，再按 p）即可進入預覽；這組按鍵的作用是切到上一個視窗。[按鍵設定範例](#按鍵設定)也提供可自行設定的 `<leader>ms` 快捷鍵。

設定好 Snacks 與 `magick` 後，在預覽中對載入完成的圖片按 Enter，可開啟[圖片分頁](#圖片分頁按鍵)進行縮放與平移。

完整的[按鍵說明](#按鍵設定)、[指令](#指令)與[疑難排解](#常見問題與疑難排解)請見下方。

包含函式庫 API 的[完整參考手冊](doc/md-render.twx)，也能在 Neovim 中以 `:help md-render-contents@tw` 開啟。英文版使用 `:help md-render-contents@en`，日文版使用 `:help md-render-contents@ja`。若想優先使用正體中文說明，可在 `init.lua` 設定 `vim.opt.helplang = { "tw", "en" }`；沒有翻譯的項目會使用英文。

<figure align="center">
  <img src="https://github.com/user-attachments/assets/6c51f971-84bb-49fe-aaff-21db40712187" width="900" height="685" alt="md-render.nvim 功能展示：行內格式、表格、提示區塊、程式碼區塊、圖片、影片與 Mermaid 圖表" />
</figure>

## 主要功能

- **行內格式**：斜體（`*文字*`、`_文字_`）、粗體（`**文字**`、`__文字__`）、刪除線（`~文字~`、`~~文字~~`）、行內程式碼、連結，以及 Obsidian 的 `==醒目標示==`。
- **表格**：以框線字元繪製，支援欄位對齊、自動換行及行內格式。引用、清單項目與提示區塊中的表格也支援這些功能。在 Markdown 或 HTML 表格的儲存格內寫 `甲<br>乙`，就能讓甲、乙分成兩行。
- **提示區塊與摺疊**：支援 GitHub 與 Obsidian 的提示類型，具有彩色邊框與圖示，可用滑鼠、`za` 或 `<CR>` 切換摺疊。
- **程式碼區塊**：透過 Treesitter 提供語法醒目提示；內容被省略時，可用滑鼠、`za` 或 `<CR>` 展開。圍欄區塊保留原始清單編號，其中的參照連結定義不會影響文件連結。
- **圖片**：透過終端機圖形協定，在文件中顯示本機與網路圖片，包括 PNG、JPEG、WebP、GIF 與 GIF 動畫。`<picture>` 會隨 Neovim 的 `background` 切換圖片，取第一個符合條件的 `srcset` 中的第一個網址。找不到時使用 `<img>`。
- **HTML** — 一般段落遇到 `<p>` 或 `<div>` 會換行。`<picture>` 可以從句中開始。句中的圖片會以替代文字顯示為連結。只有圖片的行會依原始順序顯示 HTML 和 Markdown 圖片。
- **影片**：以連續影格在文件中播放本機與網路影片，包括 MP4、WebM、MOV、AVI、MKV、M4V。
- **Mermaid 圖表**：轉為圖片並顯示在文件中。
- **PlantUML 圖表**：使用本機繪圖工具，或由你指定的伺服器，產生圖片並顯示在文件中。
- **CommonMark 段落**：將原始檔中同一段落的換行合併，包含清單項目的後續文字與引用區塊；相鄰中日韓字元之間不會額外插入空白。
- **中日韓文字與行內標記的空白**：例如 `これは **強調** です。` 中，為了讓部分 Markdown 剖析器辨識標記而加入的空白，顯示時會移除；若相鄰字元是半形字元，如 `これは **API** です。`，則保留空白。
- **巢狀區塊**：縮排在清單項目內的引用、提示與程式碼區塊，會依結構顯示，不會被當成一般文字。
- **中日韓文字換行**：套用 JIS X 4051 行首行尾禁則，也可透過 [budoux.lua](https://github.com/delphinus/budoux.lua) 使用 [BudouX](https://github.com/google/budoux) 依詞組斷行。
- **可點擊的連結**：按滑鼠開啟網址；滑鼠停留在連結上可預覽目的地，過長的網址會省略顯示。相容的終端機也支援 OSC 8 超連結。
- **自動連結**：支援角括號包住的 URI／電子郵件，以及直接輸入的 HTTP(S)、`www.`、電子郵件、`mailto:` 和 `xmpp:`；網址內成對的括號會保留，縮短顯示時仍連向完整目的地。角括號連結的內容與 `www.` 網址會保留原始字面文字。HTTP(S) 也接受單一標籤的主機名稱及緊鄰文字的網址。
- **`<details>`**：支援可摺疊區塊，並遵循 `open` 屬性。
- **底部狀態列**：浮動預覽的下邊框會顯示檔名、原始文件中的位置與閱讀進度，不占用內容行，也不修改你的 statusline。
- **程式庫 API**：可以在其他外掛中直接使用 Markdown 繪製引擎。

表格預設使用視窗可用寬度；全域寬度上限或明確指定的 `max_width` 也會套用到表格，詳見[渲染寬度](#渲染寬度)。表格超出視窗寬度時，可用 `zh`／`zl` 橫向捲動。

<figure align="center">
  <img src="assets/screenshot-rendering.png" width="672" height="751" alt="行內格式、表格、提示區塊、程式碼區塊與中日韓文字換行" />
  <figcaption><em>靜態預覽：行內格式、表格、提示區塊、程式碼區塊與中日韓文字換行</em></figcaption>
</figure>

## 試用展示文件

完成[外掛安裝與設定](#安裝)後，可以用分頁閱讀模式開啟儲存庫內的展示文件。單純複製儲存庫，還不會將外掛安裝到 Neovim：

```bash
git clone https://github.com/denny0223/md-render.nvim
cd md-render.nvim
nvim +"MdRender pager" assets/showcase.md
```

安裝後也可以執行 `:MdRender demo`，檢視內建的 Markdown 語法展示。

## 系統需求

- Neovim >= 0.12，以 `nvim --version` 確認；使用 `vim.api.nvim_ui_send` 寫入終端機。
- 預設的原生圖片後端（`kitty`）需要支援 [Kitty graphics protocol](https://sw.kovidgoyal.net/kitty/graphics-protocol/) 的終端機，才能在文件中顯示圖片與影片。已在 [WezTerm](https://wezfurlong.org/wezterm/)、[Kitty](https://sw.kovidgoyal.net/kitty/) 與 [Ghostty](https://ghostty.org/) 的 macOS/Linux 環境驗證。
  [ng](https://github.com/Shougo/ng) 等 GUI 可回報字元格尺寸，並在拒絕檔案傳輸後直接接收圖片資料。
- 選用的 [Snacks 後端](#選用-snacks-圖片後端)還需要 Unicode 佔位字元支援。本文的設定方式以 Kitty 為對象，包含 Kitty 內執行 tmux 的情況。

<details>
<summary><strong>各功能需要的套件與工具</strong></summary>

基本的 Markdown 預覽不需要安裝所有項目，但使用特定功能時，對應的套件或工具就是必要條件。外掛管理器只會安裝 Neovim 外掛；指令列工具要另外安裝在執行 Neovim 的主機（SSH 時為遠端），並且能從它的 `$PATH` 找到。

| 套件或工具 | 用途 | 替代方式或限制 |
|---|---|---|
| [curl](https://curl.se/) | 下載網路圖片與影片 | 可透過 `set_download_fn()` 提供自訂下載函式 |
| [snacks.nvim](https://github.com/folke/snacks.nvim) | 選用圖片後端、自動調整圖片大小與獨立圖片分頁 | 仍可使用預設原生後端，但不會有這些 fork 新增功能 |
| [FFmpeg](https://ffmpeg.org/)（`ffmpeg` / `ffprobe`） | 原生後端的 JPEG/WebP → PNG 轉換，以及兩個後端共用的 GIF 動畫與影片影格擷取 | 圖片可改用 ImageMagick；影片仍需要 ffmpeg |
| [ImageMagick](https://imagemagick.org/)（`magick`） | Snacks 圖片轉換、圖片分頁縮放與平移，以及原生圖片轉換與共用的 GIF 影格擷取 | 原生後端可使用下表的替代工具。圖片分頁即使開啟 PNG 也需要 `magick`，無法用 `ffmpeg`、`sips` 或只有 `convert` 指令的安裝取代 |
| [Mermaid CLI](https://github.com/mermaid-js/mermaid-cli)（`mmdc`）及其無頭瀏覽器 | 兩種後端都用它產生 Mermaid 圖表 | 找不到時保留程式碼區塊。選用 npm 替代方式須設定 `mermaid_allow_npx = true`，並備妥 Node.js/npm 與瀏覽器 |
| [PlantUML](https://plantuml.com/) 1.2020.11 以上（`plantuml`，或 `java` 搭配 `$PLANTUML_JAR`） | 產生 PlantUML 圖表 | 只有在你指定伺服器時，才會改用該伺服器，並需要 curl；否則維持程式碼區塊 |
| [budoux.lua](https://github.com/delphinus/budoux.lua) | 使用 BudouX，讓中日韓文字依詞組換行 | 未安裝時依字元斷行，仍保留行首行尾禁則 |
| Treesitter 剖析器 | 程式碼區塊的語法醒目提示 | 未安裝時仍會顯示程式碼，但沒有語法醒目提示 |
| [nvim-web-devicons](https://github.com/nvim-tree/nvim-web-devicons) 或 [mini.icons](https://github.com/echasnovski/mini.icons) | 程式碼區塊標題的檔案類型圖示 | 改用內建圖示表 |

**原生後端**的靜態圖片轉換，以及兩個後端共用的影格擷取，會依下列順序尋找工具。[Snacks 的轉換流程](https://github.com/folke/snacks.nvim/blob/main/docs/image.md)則使用 ImageMagick 處理非 PNG 靜態圖片。

| 用途 | 第一順位 | 第二順位 | 第三順位 |
|---|---|---|---|
| 靜態圖片轉換（JPEG/WebP → PNG） | `sips`（macOS） | `ffmpeg` | `magick` |
| GIF 動畫影格擷取 | `ffmpeg` | `magick` | — |
| 影片影格擷取 | `ffmpeg` | — | — |

</details>

## 安裝

以下基本範例使用預設的原生後端（`kitty`）。若要在 Kitty/tmux 中顯示圖片、自動調整大小，以及縮放和平移，請接著完成 [Snacks 圖片後端設定](#選用-snacks-圖片後端)。請使用這個 fork 的預設分支；沿用自上游的發行標籤不包含這些新增功能，因此 lazy.nvim 範例使用 `version = false`。

安裝後重新啟動 Neovim，先執行 `:MdRender demo` 載入外掛（包含延遲載入的設定），再執行 `:checkhealth md-render`。只需安裝所選功能需要的工具；使用 Snacks 時，另執行 `:checkhealth snacks`。

### lazy.nvim

```lua
{
  "denny0223/md-render.nvim",
  version = false,
  cmd = "MdRender",
  dependencies = {
    { "nvim-tree/nvim-web-devicons", version = "*" }, -- 選用：程式碼區塊的檔案類型圖示
    { "delphinus/budoux.lua", version = "*" }, -- 選用：中日韓文字依詞組換行
  },
  keys = {
    { "<leader>ms", "<cmd>botright vert MdRender split<CR>", desc = "在右側開啟 Markdown 預覽" },
    { "<leader>mp", "<Plug>(md-render-preview)",     desc = "切換 Markdown 浮動預覽" },
    { "<leader>mt", "<Plug>(md-render-preview-tab)", desc = "切換 Markdown 分頁預覽" },
    { "<leader>md", "<Plug>(md-render-demo)",        desc = "Markdown 功能展示" },
  },
}
```

### vim.pack（Neovim 0.12 以上）

```lua
vim.pack.add({
  "https://github.com/denny0223/md-render.nvim",
  -- 選用：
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
    "nvim-tree/nvim-web-devicons", -- 選用
    "delphinus/budoux.lua",        -- 選用
  },
})
```

### 圖示字型與 Unicode 替代方式

預設圖示樣式為 `auto`。`vim.g.have_nerd_font` 是 `true` 或數字 `1` 時使用 Nerd Font 圖示，其餘情況（含未設定）使用標準 Unicode 圖示。

升級後，圖示可能改以 emoji 顯示，檔案類型的專屬圖示也可能變少。若要沿用 Nerd Font 樣式，可在載入 md-render 後加入這行設定。

```lua
require("md-render.icons").setup { style = "nerd" }
```

要固定使用標準圖示，可設為 `style = "unicode"`。也可以先用 `:lua` 執行這行設定，再關閉並重開預覽比較。`:checkhealth md-render` 會說明選用樣式的原因。單色 emoji 與字型排查請見 `:help md-render-icons`（[參考手冊](doc/md-render.twx)）。

### 自動播放與 Mermaid 替代方式

GIF／影片預設自動播放；Mermaid 的 `npx` 替代方式預設關閉。以下是預設值，請在開啟預覽前設定：

```lua
require("md-render.image").setup {
  autoplay = true,
  mermaid_allow_npx = false,
}
```

設定 `autoplay = false` 時，兩個後端都只顯示第一個影格；圖片分頁初始為暫停，仍可按空白鍵開始播放。影片仍需要 FFmpeg 準備影格；GIF 可使用 FFmpeg 或 ImageMagick。設定 `mermaid_allow_npx = false` 時，只使用已安裝的 `mmdc`；找不到時，Mermaid 保留為程式碼區塊。請將這些選項合併到既有圖片設定，包含已選用的 `backend = "snacks"`。若要使用一般文字標題，可執行 `:MdRender textsize off`。

遠端圖片與影片會在文件預覽，以及已設定的 Telescope／Snacks picker 預覽中自動載入。切換 picker 選取項目即可觸發請求，無須另執行 `:MdRender toggle`。內建下載器支援 HTTP(S) 與 HTTP(S) 重新導向，依 URL 原文請求，並忽略 `.curlrc`；代理伺服器與 CA 環境設定仍會生效。自訂驗證方式請使用 `set_download_fn()`。

### 選用 Snacks 圖片後端

這套設定能啟用靜態圖片、圖表、自動配合視窗大小，以及獨立圖片分頁。需要準備：

- [snacks.nvim](https://github.com/folke/snacks.nvim)：開啟 md-render 預覽前，必須先載入並完成設定。
- 支援 Unicode 佔位字元的 Kitty。如果在 tmux 內使用，請將 `set -g allow-passthrough on` 加入 tmux 設定檔並重新載入。Snacks 支援的其他終端機尚未在這個整合中驗證；上方原生後端的相容性清單不代表 Snacks 後端也已通過驗證。
- ImageMagick，而且 Neovim 的 `$PATH` 必須能找到 `magick`。完整的圖片功能，包括縮放與平移，都需要它；只安裝 FFmpeg 或 `sips` 並不足夠。
- 若要顯示 Mermaid 圖表，還需要 Mermaid CLI（`mmdc` 或明確啟用的 `npx` 替代方式）及其無頭瀏覽器。Snacks 負責顯示圖片，不會取代圖表產生工具；執行時不會開啟瀏覽器視窗。

使用 lazy.nvim 時，請用以下範例取代上方基本安裝的 md-render 設定。如果原本有使用圖示或 BudouX，也請保留對應的相依外掛：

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
    { "<leader>ms", "<cmd>botright vert MdRender split<CR>", desc = "在右側開啟 Markdown 預覽" },
    { "<leader>mp", "<Plug>(md-render-preview)",     desc = "切換 Markdown 浮動預覽" },
    { "<leader>mt", "<Plug>(md-render-preview-tab)", desc = "切換 Markdown 分頁預覽" },
    { "<leader>md", "<Plug>(md-render-demo)",        desc = "Markdown 功能展示" },
  },
}
```

使用 vim.pack 時，將 `"https://github.com/folke/snacks.nvim"` 加入 `vim.pack.add()` 清單。使用 mini.deps 時，將 `"folke/snacks.nvim"` 加入 md-render 的 `depends` 清單。兩個外掛都載入後，再依序設定：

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

如果已經有 Snacks 設定，請把上述 `image` 選項合併到原本的設定，**不要呼叫第二次 `setup()`**。這裡停用 Snacks 自己的文件與數學式繪製，讓 Markdown 預覽交由 md-render 處理；這個整合不需要啟用那些 Snacks 功能。

外掛載入後，請確認設定：

1. 執行 `:checkhealth md-render`，檢查選用後端、工具、標題狀態與快取位置；另用 `:checkhealth snacks` 檢查 Snacks 設定。
2. 如果使用 tmux，`tmux show-options -gv allow-passthrough` 應顯示 `on` 或 `all`。
3. 在 Kitty 中開啟含有本機 PNG 圖片的 Markdown 檔案，執行 `:MdRender tab`。等圖片出現後，將游標移到圖片或標題上，按 Enter 確認能開啟圖片分頁。找到工具不代表終端機一定能正確顯示，仍需完成這一步。

兩個後端都能播放 GIF 動畫與影片。Snacks 後端使用 Kitty 的動畫功能，也支援在 tmux 內播放；影片影格擷取需要 `ffmpeg`。Snacks 後端會準備整份文件的圖片，包括目前畫面外的圖片；所有預覽共用最多兩個圖表產生／下載／影格擷取工作，關閉預覽後，已經開始的工作仍可能繼續執行並寫入快取。因此，圖片較多的文件會有較多前置處理。

自動排版會使用視窗可用寬度，不套用原生後端預設的 80 欄上限。圖片保持長寬比，放入可用寬度與「視窗高度減 6 行」的範圍內，且不會超過原始像素大小。全域寬度上限也會套用到 Snacks；若明確指定 `max_width`，則優先使用該值。詳見[渲染寬度](#渲染寬度)與[圖片分頁按鍵](#圖片分頁按鍵)。

## 與其他外掛的比較

<details>
<summary><strong>與其他 Markdown 預覽工具有什麼不同？</strong></summary>

- **[markdown-preview.nvim](https://github.com/iamcco/markdown-preview.nvim)**：適合需要完整瀏覽器呈現效果的情境，但需要瀏覽器環境；md-render 的預覽介面在終端機內。
- **[render-markdown.nvim](https://github.com/MeanderingProgrammer/render-markdown.nvim)**：直接美化正在編輯的緩衝區；md-render 保留編輯緩衝區，在另一個浮動視窗、分頁或分頁閱讀模式中呈現。
- **[mcat](https://github.com/Skardyy/mcat)**：同樣是純終端機 Markdown 閱讀工具，但未涵蓋 md-render 的表格自動摺疊、點擊切換摺疊及中日韓文字換行等組合功能。

md-render 的目標是在終端機內提供獨立的 Markdown 預覽，兼顧豐富排版與中日韓文字。

</details>

## 按鍵設定

外掛提供 `<Plug>` 對應，但**不會直接指定預設快捷鍵**。可自行設定：

```lua
vim.keymap.set("n", "<leader>ms", "<cmd>botright vert MdRender split<CR>", { desc = "在右側開啟 Markdown 預覽" })
vim.keymap.set("n", "<leader>mp", "<Plug>(md-render-preview)",     { desc = "切換 Markdown 浮動預覽" })
vim.keymap.set("n", "<leader>mt", "<Plug>(md-render-preview-tab)", { desc = "切換 Markdown 分頁預覽" })
vim.keymap.set("n", "<leader>md", "<Plug>(md-render-demo)",        { desc = "Markdown 功能展示" })
```

範例中的 `<leader>ms` 請在 Markdown 原始文字視窗使用，會在右側開啟預覽。每次執行都會新增視窗；切換與關閉方式請見[分割原始文字與預覽](#分割原始文字與預覽)。

| `<Plug>` 對應 | 說明 |
|---|---|
| `<Plug>(md-render-preview)` | 開啟或關閉目前 Markdown 緩衝區的浮動預覽 |
| `<Plug>(md-render-preview-tab)` | 開啟或關閉目前 Markdown 緩衝區的分頁預覽 |
| `<Plug>(md-render-toggle)` | 在目前視窗切換原始文字與預覽 |
| `<Plug>(md-render-auto)` | **實驗性功能**：切換自動模式，離開插入模式時顯示預覽 |
| `<Plug>(md-render-split)` | 分割視窗，同時顯示原始文字與預覽 |
| `<Plug>(md-render-demo)` | 顯示支援的 Markdown 語法展示 |

### 預覽中的按鍵

浮動、分頁、分割視窗、原地切換或 pager 的文件預覽，會自動設定以下一般模式的緩衝區專用按鍵；`[[`／`]]` 也支援 Visual 模式：

| 按鍵 | 動作 |
|---|---|
| `za` | 切換游標下區塊的摺疊／展開；其他位置不執行動作 |
| `zo` / `zc` | 展開／收合游標所在區塊；數字前綴可包含外層區塊 |
| `zO` / `zC` / `zA` | 遞迴展開／收合／切換游標所在的摺疊 |
| `zR` / `zM` | 展開／收合全部可摺疊與可展開區塊 |
| `zj` / `zk` | 下一個摺疊起點／上一個摺疊終點；支援數字前綴 |
| `[[` / `]]` | 上一個／下一個標題；支援數字前綴，不循環跳轉 |
| `gO` | 在原生 location list 列出完整標題與 Markdown 層級，按 Enter 跳到所選標題 |
| `<CR>` | 跟隨文件內的標題或註腳連結、開啟圖片（Snacks 後端），或切換區塊的摺疊／展開 |
| `gf` / `gF` | 開啟本機連結；`gF` 另跳到指定的來源行號 |
| `<C-w>f` / `<C-w>F` | 在分割視窗開啟本機連結；`<C-w>gf`／`<C-w>gF` 則用新分頁 |
| `<C-]>` / `g]` / `g<C-]>` | 透過原生 tag 導覽跟隨標題、註腳或檔案連結 |
| `<C-w>]` / `<C-w>g]` / `<C-w>g<C-]>` | 透過原生 split-tag 導覽，在分割視窗跟隨連結 |
| `gx` | 跳到文件內的錨點，或將確切外部網址／本機絕對路徑交給系統開啟 |
| `<C-LeftMouse>` / `g<LeftMouse>` | 透過 tag 導覽跟隨點擊的連結 |
| `<LeftMouse>` | 點擊切換摺疊、展開區塊或開啟連結 |
| `q` / `<Esc>` / `<C-c>` | 關閉視窗，僅適用於浮動／分頁預覽 |
| `q` | 離開 Neovim，保留未儲存保護；僅適用於 pager |

在 `#heading` 之類的連結或註腳參照上按 Enter，即可跳到文件內的對應位置；支援百分比編碼的 fragment，`#` 則回到頂端。文件內跳轉與標題移動會進入原生 jumplist，可用 `Ctrl-O`／`Ctrl-I` 返回與前進。Visual 模式的 `gx` 維持 Neovim 開啟所選文字的行為。

`Ctrl-]` 及其 tag 按鍵會建立真正的原生 tag stack：用 `Ctrl-T`／`:pop` 返回，`:tag` 前進。檔案目標留在目前操作的視窗。游標不在連結上時，檔案與 tag 指令維持原生查找及數字前綴；也支援 `<C-w><C-f>` 與 `<C-w><C-]>`。浮動預覽仍受原生視窗操作限制。

`gf` 依連結所在 Markdown 檔案的目錄解析目的地，不受工作目錄影響。Markdown 目標沿用目前的預覽視窗；其他檔案在原始編輯視窗開啟，浮動／分頁預覽會先關閉。Pager 則在目前操作的視窗開啟其他檔案與目錄。`Ctrl-O` 返回前一份渲染文件，保留閱讀位置與摺疊狀態；從其他檔案返回時，會在原始編輯視窗恢復渲染。連結以外仍使用原生 `gf`，開啟 Markdown 後也維持渲染。

Pager 以外的模式會在原始編輯視窗交給已設定的目錄瀏覽器（例如 netrw）開啟目錄，浮動／分頁預覽會先關閉。目錄畫面的導覽與緩衝區生命週期沿用該瀏覽器的行為。

`Ctrl-O` 與 `Ctrl-I` 維持 Neovim 原生行為。每個視窗各自保留 jumplist：預覽交接至原始編輯視窗時，只保證返回緊接在前的渲染文件；較早的預覽歷史不會合併到該視窗。

本機連結支援相對路徑、POSIX 絕對路徑與 `file:///` URL，包含編碼檔名、行內／參照連結及選用標題。Markdown 目標維持渲染；跨檔案 fragment 若有對應標題或註腳，會定位到該處。檔案不存在或無法讀取時會留在原預覽。Windows／UNC 路徑仍不在支援範圍。

搜尋（`/`、`?`、`n`、`N`）、marks、Visual 選取、yank、捲動與原生視窗操作都作用於顯示文字。`gO` 建立當下的標題清單，新增或刪除標題後可再執行一次。`:w`、`:update`、`:x` 與 `ZZ` 會儲存來源；預覽的 `[+]` 代表來源尚未儲存。編輯與部分範圍／附加／另存檔名的寫入操作，須先切回來源。來源被卸載後，須先重新載入來源，才能從預覽儲存。

參照連結採用第一個有效定義，以 Unicode 大小寫折疊及正規化空白比對標籤，並支援表格標題列與儲存格。有效定義即使未使用也會隱藏，包含多行及引用區塊內的定義；格式錯誤的定義會保留為一般 Markdown。

### 圖片分頁按鍵

完成 [Snacks 後端](#選用-snacks-圖片後端)設定並安裝 ImageMagick（`magick`）後，在圖片或其標題上按 Enter，即可開啟獨立圖片分頁。使用方向鍵或 `hjkl` 移動、`+/-` 縮放、`f` 看全圖、`F` 回到看全圖前的倍率與位置、`q` 返回。這些按鍵會自動設定在圖片分頁內。分頁底列顯示所選圖片的圖說或來源檔名。圖表會標出原始文件的位置。

GIF 與影片分頁需要 Kitty 0.31 以上版本，除非設定 `autoplay = false`，否則開啟後會自動播放。按空白鍵可開始、暫停或繼續；縮放與平移會維持目前的播放狀態。播放控制只影響圖片分頁。

滑鼠滾輪可縮放圖片，按住左鍵拖曳可移動圖片。也支援 Vim 風格導覽、Page Up／Down、Home／End 與數字前綴。按 `?` 或使用 `:help md-render-image-view` 查閱[完整操作說明](doc/md-render.twx)。

縮放使用轉換後圖片既有的像素，不會重新產生更高解析度的圖表。

## 指令

外掛使用單一 `:MdRender` 指令，搭配子指令選擇功能：

| 指令 | 說明 |
|---|---|
| `:MdRender` | 浮動預覽，等同 `:MdRender float` |
| `:MdRender float` | 開啟或關閉浮動預覽 |
| `:MdRender tab` | 開啟或關閉分頁預覽 |
| `:MdRender toggle` | 在目前視窗切換 Markdown 原始文字與預覽 |
| `:MdRender split` | 分割視窗，同時顯示原始文字與預覽；支援 `:vert`、`:tab`、`:topleft`、`:botright` |
| `:MdRender auto [on\|off\|toggle]` | **實驗性功能**：依插入模式自動切換原始文字／預覽，各緩衝區分別設定 |
| `:MdRender textsize [on\|off\|toggle\|auto\|image\|native\|status]` | **實驗性功能**：放大標題，可選自動、原生文字或圖片渲染，並查詢實際後端 |
| `:MdRender pager` | 全螢幕分頁閱讀模式，隱藏介面裝飾，按 `q` 離開 Neovim |
| `:MdRender demo` | 顯示內建 Markdown 語法展示 |

`float`、`tab`、`pager`、`toggle` 與 `split` 接受 `width=N`，將該次預覽固定為 `N` 欄，例如 `:MdRender float width=120`。詳見[渲染寬度](#渲染寬度)。

輸入第一個參數時可用 Tab 補齊子指令；`auto` 與 `textsize` 後會提供 `on`、`off`、`toggle`，`textsize` 另有 `auto`、`image`、`native`、`status`；接受寬度的子指令則提供 `width=`。

切換到其他分頁時，文件預覽會保留，包含開啟圖片分頁時；在圖片分頁按 `q` 可回到文件。`:MdRender tab` 會關閉目前文件的分頁預覽；從另一份 Markdown 原始檔執行時，則以新文件取代既有預覽。

> **舊版相容性：** `:MdRenderTab`、`:MdRenderToggle`、`:MdRenderSplit`、`:MdRenderAuto`、`:MdRenderPager`、`:MdRenderDemo` 等舊指令仍可使用，會轉交給新的子指令。每次 Neovim 工作階段中，首次呼叫會顯示淘汰提示；未來主要版本將移除這些舊指令。

### 渲染寬度

自動排版會隨視窗可用寬度與大小變化調整。預設情況下，原生圖片後端的正文上限為 80 欄，Snacks 與表格則使用視窗可用寬度。若要對兩個後端的正文與表格設定共同上限：

```lua
vim.g.md_render_max_width = 120
```

設定全域上限後，預覽仍會隨視窗調整，但不超過指定寬度。每次決定預覽尺寸時會重新讀取設定，已開啟的預覽會在視窗大小改變時套用。無效值會顯示警告並使用 80 欄上限；取消設定則恢復各後端的預設行為。

寬度指包含縮排的完整渲染行。`:MdRender` 的 `width=N` 或 Lua API 的 `max_width`（例如 `preview.show({ max_width = 120 })`）優先於全域設定，將單次預覽固定在指定寬度，不隨視窗大小改變。重新開啟快取中的切換或分割預覽時，也會套用這次指定的寬度。

### 在原視窗切換預覽

`:MdRender toggle` 會在目前視窗切換 Markdown 原始緩衝區與其預覽，不另外開啟分頁或浮動視窗。適合在分割畫面中，一邊編輯程式碼、一邊閱讀 README。

```vim
:vsplit README.md
:MdRender toggle
```

行為如下：

- 預覽緩衝區是**唯讀**的，同一份來源會重複使用同一個預覽緩衝區。
- 同一份來源若同時出現在多個視窗，只會切換執行指令的視窗。其他視窗中的編輯會自動反映在預覽中。
- 游標透過來源行對應，在原始文字與預覽之間保留位置。
- 預覽視窗會關閉 `number`、`relativenumber` 與 `list`，原本設定會保存在視窗中，切回原始文字時還原。
- 在這種預覽模式中，`q` / `<Esc>` / `<C-c>` **不會用來關閉視窗**；請再次執行 `:MdRender toggle` 回到原始文字。`<LeftMouse>`、`za`、`<CR>` 仍能切換摺疊與展開，`<LeftMouse>` 也能開啟連結；Snacks 後端的 `<CR>` 還能開啟圖片。

### 隨插入模式自動切換

> **實驗性功能：** 操作方式仍可能調整。歡迎回報問題或不順手的地方。

`:MdRender auto on` 會在一般模式顯示目前緩衝區的預覽，開始編輯時自動切回原始文字。使用 `off` 停用，或執行 `:MdRender auto`／`:MdRender auto toggle` 切換。若要在所有 Markdown 緩衝區啟用：

```vim
autocmd FileType markdown silent! MdRender auto on
```

完整行為請見 `:help :MdRender-auto`，包括 `i` / `I` / `a` / `A` / `o` / `O` 的按鍵對應、來源儲存轉送，以及唯讀預覽緩衝區中被停用的編輯操作。

### 放大標題

標題預設使用 `auto`，依序選擇 **圖片 → 原生 OSC 66 → 一般文字**。`:MdRender textsize status` 可查看實際後端與回退原因；修正環境後，執行 `:MdRender textsize auto` 重試。

| 模式 | H1 | H2 | H3 | H4 | H5 | H6 |
|---|---|---|---|---|---|---|
| 圖片 | 2 倍 | 1.5 倍 | 1.25 倍 | 1 倍 | 0.875 倍 | 0.85 倍 |
| 原生 | 2 倍 | 1.75 倍 | 1.5 倍 | 1.4 倍 | 1.25 倍 | 1.17 倍 |

圖片與原生布局不顯示層級圖示，H1／H2 下方使用單線。純文字布局保留 `#` 到 `######`，六級都在所屬容器內靠左，H1 下方使用雙線、H2 使用單線。

浮在預覽上方的視窗只要遮住標題的一部分，原生與圖片標題都會維持一般文字，直到遮擋移除後恢復原本的渲染方式。

#### 試用圖片標題

執行 `:MdRender textsize image`，再用 `:MdRender toggle` 開啟預覽。圖片需要 Neovim >= 0.12、Kitty >= 0.28、`termguicolors`、Python 3、PyGObject、Pycairo 與 Pango/PangoCairo。自動字級需要 [Pango 1.44 以上](https://docs.gtk.org/Pango/method.FontMetrics.get_height.html)。Python 套件與字型需安裝於 Neovim 所在主機；明確選擇 `image` 後，環境不足時會使用一般文字。

若要調整字型或基準大小：

```lua
require("md-render.text_size").setup {
  backend = "auto",
  image = { font = "Noto Sans Mono,Noto Sans Mono CJK TC", font_size = "auto", python = "python3" },
}
```

`font_size = "auto"` 依終端格子大小校準字型，也可指定正的像素值。圖片沿用標題與行內高亮；不支援的字形、樣式及 `<details>` 內的標題保留文字。更換字型後，執行 `:MdRender textsize image` 更新。

搜尋、選取或將游標移入標題時，受影響的文字會顯示出來，維持原布局，不臨時插入標記。內部錨點可按 Enter 或直接點擊；外部連結也支援終端快捷操作（Kitty 為 Ctrl＋Shift＋點擊）。若要用終端選取文字，先執行 `:MdRender textsize off`，或用 `:MdRender toggle` 回到原文。

在 tmux 中，`auto` 通過以下檢查後會選用圖片標題；不符條件時依序嘗試 native、一般文字，檢查期間保留一般文字。需要只有一個連線中的 Kitty 客戶端，且能取得格子像素尺寸、保留 RGB 與超連結；預覽所在 pane 須不在 copy mode，切換到其他 pane 時仍保留圖片標題；客戶端暫停時會等待恢復。tmux 視窗必須完整容納於客戶端；不支援巢狀 tmux 或多客戶端。請在 tmux 設定加入：

```tmux
set -g allow-passthrough all
set -as terminal-features ',xterm-kitty:RGB:hyperlinks'
```

`all` 允許重繪期間及隱藏 pane 的傳輸，外掛不會自行變更此設定。超過 tmux `input-buffer-size` 的圖片會退回文字。tmux 圖片傳輸採 **quiet 模式，不等待終端確認**，避免回應進入其他 pane 或 popup。可偵測的環境與繪圖錯誤會保留文字；若圖片被無聲丟棄或拒絕，標題可能空白。此時用 `:MdRender toggle` 回到原文，或以 `:MdRender textsize off` 閱讀渲染後文字；修正環境後用 `:MdRender textsize image` 重試。直接連接 Kitty 時仍會確認上傳成功才遮住文字。

Windows 不啟用圖片標題。已驗證 Linux 直接使用 Kitty，以及 SSH 連入 Linux；tmux 驗收方式與限制見[測試文件](tests/README.md#tmux-image-headings)。其他作業系統／客戶端組合與螢幕閱讀器尚未驗證。

#### 原生文字標題

Kitty >= 0.40 可用 `:MdRender textsize native`，不需圖片依賴。原生標題保留行內樣式與連結，並依放大後的實際寬度換行。可用寬度不足以縮放，或標題文字含 Tab 等控制字元時，整份文件會使用一般標題，保留內容與一致的層級呈現。搜尋、選取及不支援的高亮仍可能讓個別標題顯示文字。

在作用中的預覽視窗裡，游標停在標題左側留白時，標題會維持放大。若 `cursorline` 標示整列，色帶會涵蓋目前這段標題的兩列。若延伸色帶會蓋住畫面上的 `colorcolumn` 欄線，就只標示游標所在的那一列。游標進入文字區域時，標題會恢復一般大小，讓游標位置與鍵盤連結操作一致。

原生標題換行後，每行占用兩列。捲動或重繪時可能短暫顯示一般文字，重繪成本也較高；Telescope 與 Snacks 選取器預覽不使用原生縮放。疑難排解請見 `:help md-render-text-size`。

**Kitty 經過 tmux：** native 標題需要 tmux >= 3.6 提供 popup 焦點事件；舊版保留一般文字。支援單一 Kitty client，需設定 `set -g allow-passthrough on`（也支援 Snacks 使用的 `all`）及 `set -g focus-events on`；更改焦點回報設定後請重新 attach。外掛讀取 tmux 的終端辨識與 pane 座標，不改動 tmux 設定，也不向 pane 輸入通道發送版本查詢。只有聚焦的 pane 會放大：popup、copy mode 與失焦時保留一般文字，返回後自動恢復，不切換 backend。外部重繪沿用既有的 500 ms 補繪計時器。

為避免移動游標時標題閃回一般文字，tmux native 預覽會暫時停用 Neovim 的全域 `termsync`，影響同一個 Neovim 程序中的所有視窗。最後一個有放大標題的預覽關閉或降級後，會恢復先前的值；若你在期間明確修改過，就保留你的設定。tmux 自身仍會批次更新終端畫面。

請在前景啟動 Neovim 並維持焦點回報。既有 popup 底下的背景啟動、抑制 `FocusLost`／`FocusGained`，以及 tmux 切換瞬間完全沒有暫態畫面，都不在保證範圍。多 client、跨 session 連結 window、巢狀 multiplexer 與被裁切的 window 保留一般文字；`:MdRender textsize status` 會說明降級或焦點暫停。

已在 Linux、Kitty 0.48.2、tmux 3.7c、Neovim 0.12.5 驗證本機與 loopback SSH PTY。native 標題可與一般 Snacks 圖片共存。圖片標題使用上方說明的獨立 quiet 傳輸；不符圖片條件時，`auto` 會嘗試 native 後端。

使用分數倍率的原生標題（`##` 到 `######`）會以整數格數指定每段文字的寬度，Kitty 則依字型的實際字距排列字形。兩者不一致時，漢字可能在文字分段之間留下空隙，拉丁字母也可能在分段末尾被裁切，尤其是字形不足兩格寬的 CJK 替代字型。直接使用 Kitty 也會發生，已由 [upstream #65](https://github.com/delphinus/md-render.nvim/issues/65) 追蹤；若使用的字型出現此限制，可執行 `:MdRender textsize off` 關閉縮放。

使用 `:MdRender textsize off` 關閉縮放，或在設定中停用：

```lua
require("md-render.text_size").setup { enabled = false }
```

### 分割原始文字與預覽

<figure>
  <img src="https://github.com/user-attachments/assets/24999fe8-9ff0-4ca3-9bd1-b72ec5d7f33c" width="407" height="328" alt="分割視窗，同時顯示原始文字與預覽" />
  <figcaption><em>原始文字與預覽並排，編輯結果與行內圖片會即時更新</em></figcaption>
</figure>

若要一邊編輯 Markdown、一邊在右側即時預覽，請從原始文字視窗執行：

```vim
:botright vert MdRender split
```

預覽會開在目前分頁的最右側，即使已經有其他分割視窗也是如此。焦點會留在原始文字視窗，編輯後不必存檔就會更新預覽，游標與捲動位置也會雙向同步。

在一般模式按 `<C-w>p` 會切到上一個視窗。剛開啟分割預覽後，可用它進入預覽。要關閉預覽，請先切到預覽視窗，再執行 `:q` 或按 `<C-w>c`；這個模式不使用單獨的 `q` 關閉。

每次執行都會新增視窗：從原始文字執行會開啟預覽，從分割或原地切換的預覽執行則會開啟原始文字。方向遵循 Vim 標準的視窗修飾指令：

- `:MdRender split`：上下分割。
- `:vert MdRender split`：將原始文字與預覽左右並排，位置依 `splitright` 設定。
- `:tab MdRender split`：在新分頁開啟另一種檢視。
- `:topleft MdRender split`：放在頂端。
- `:botright MdRender split`：放在底端。

完整行為與行內圖片限制，請見 `:help :MdRender-split`。

### 分頁閱讀模式

<figure>
  <img src="https://github.com/user-attachments/assets/3c8d94a2-7a7d-4d99-ac9c-1b69870fee67" width="682" height="446" alt="Markdown 分頁閱讀模式" />
  <figcaption><em>像使用 <code>less</code> 一樣閱讀 Markdown</em></figcaption>
</figure>

使用 `:MdRender pager`，即可像 `less` 一樣閱讀 Markdown 檔案：

```bash
nvim +"MdRender pager" README.md
```

也可以加入 shell 別名：

```bash
alias mdless='nvim +"MdRender pager"'
mdless README.md
```

Pager 中可用 `gf` 跟隨本機連結：Markdown 維持渲染，其他檔案與目錄在同一視窗正常開啟。原生 `Ctrl-O`／`Ctrl-I` 保留文件導覽歷史、閱讀位置與摺疊狀態。焦點進入編輯緩衝區時，恢復編輯器介面與原有按鍵；返回 pager 時再次隱藏介面。`q` 執行 `:keepjumps qa`，保留正常的未儲存保護；Neovim 可能切到需要儲存的緩衝區。

具名檔案依來源目錄解析相對連結。未命名／stdin Markdown 固定使用啟動 pager 時的工作目錄，之後 `:cd` 不會改變基準；stdin 須設定 `filetype=markdown`。Lua API 的 `buf_dir` 選項可覆寫此基準。Neovim 會將 stdin 內容標為已修改，`q` 也會保護它；可先儲存至檔案，或自行使用 `:qa!` 放棄內容。

## Telescope 整合

<figure>
  <img src="https://github.com/user-attachments/assets/29fff5f5-d437-46d7-b92c-3d1a4bb21dd8" width="472" height="457" alt="Telescope 與 md-render 整合" />
  <figcaption><em>在 Telescope 選取器中使用 md-render 預覽</em></figcaption>
</figure>

### 預覽器

`require("md-render.telescope").previewer()` 會建立預覽器，可交給 [telescope.nvim](https://github.com/nvim-telescope/telescope.nvim) 的內建、擴充或自訂選取器使用：

```lua
local previewer = require("md-render.telescope").previewer()

require("telescope.builtin").find_files({ previewer = previewer })
require("telescope").extensions.egrepify.egrepify({ previewer = previewer })
```

預覽器會自動處理三類檔案：

| 檔案類型 | 行為 |
|---|---|
| Markdown（`.md`、`.markdown`） | 渲染前 500 行原始文字，包含語法醒目提示、連結與圖片 |
| 圖片／影片（PNG、JPEG、WebP、GIF、MP4 等） | 透過 Kitty graphics protocol 顯示 |
| 其他檔案 | 使用 Telescope 預設的語法醒目提示預覽器 |

選取項目停留 80 ms 後才更新預覽。在 grep 搜尋類型的選取器中，預覽會捲動到符合搜尋結果的行；若結果超出原始檔第 500 行，則使用 Telescope 預設的原始 Markdown 預覽。

### `:Telescope md_render` 擴充功能

這是內建選取器的簡便入口，會替 `telescope.builtin` 的選取器加上 md-render 預覽器，並傳遞所有參數：

```vim
:Telescope md_render find_files
:Telescope md_render live_grep cwd=~/notes
:Telescope md_render grep_string search=TODO
```

## Snacks.nvim 整合

`require("md-render.snacks").preview()` 會建立 [snacks.nvim](https://github.com/folke/snacks.nvim) 選取器使用的預覽函式。它和 Telescope 預覽器一樣，可處理 Markdown、圖片／影片，以及其他檔案的預設預覽。

Markdown 預覽遵循 Snacks 的 `picker.previewers.file.max_size` 設定，超過大小限制的檔案使用其預設預覽器。

這個選取器整合與 [Snacks 圖片後端](#選用-snacks-圖片後端)是不同功能。如果已經設定 Snacks，請將下方其中一種 `picker` 設定合併到原本的設定，避免再次呼叫 `setup()`。

套用到所有選取器：

```lua
require("snacks").setup({
  picker = {
    preview = require("md-render.snacks").preview(),
  },
})
```

或依來源分別設定：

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

## 常見問題與疑難排解

載入外掛後，先用 `:checkhealth md-render` 查看選用圖片後端、必要工具、標題狀態與快取位置，再依下方各功能的步驟確認實際終端顯示。若工具在 shell 可用、Neovim 卻找不到，請比較 `:echo exepath('mmdc')`（替換為該工具名稱）與 `:echo $PATH`。安裝或升級工具後，重新啟動 Neovim 並重開預覽；工具偵測結果會快取。網路圖片與影片可在原處顯示 `HTTP 404` 等下載錯誤。若只看到 `Failed` 或 `!`，可用 `:messages` 查看詳細原因。

<details>
<summary><strong><code>:MdRender</code> 不是有效的編輯器指令</strong></summary>

先以 `:version` 確認 Neovim 0.12 以上，用 `:messages` 查看載入錯誤，再確認外掛管理器已安裝並載入 `denny0223/md-render.nvim`。使用 lazy.nvim 時，請保留 `cmd = "MdRender"`，讓輸入指令時能自動載入外掛。單純複製儲存庫不等於完成安裝；請依[安裝說明](#安裝)設定，再重新啟動 Neovim。

</details>

<details>
<summary><strong>圖片沒有顯示，只有替代文字或檔名</strong></summary>

預設原生後端需要支援 [Kitty graphics protocol](https://sw.kovidgoyal.net/kitty/graphics-protocol/) 的終端機，例如 **WezTerm**、**Kitty** 或 **Ghostty**。若在 Kitty 內使用 tmux，請依 [Snacks 的設定與確認步驟](#選用-snacks-圖片後端)操作，包括啟用 `allow-passthrough`。單獨啟用 tmux 的 passthrough，不會讓原生後端取得 tmux 支援。

從 Kitty 透過一般 SSH 連線且設有 `SSH_TTY` 時，原生後端會直接將 PNG 資料傳到終端機。請在執行 Neovim 的主機上安裝轉檔與繪製圖表的工具。動畫和影片可能占用大量頻寬。

浮動視窗或補全選單遮住文件中的圖片時，原生後端只顯示未遮住的部分。若 Ghostty 需要重新傳送圖片，則只顯示其中最大的一塊。無法取得尺寸的圖片會暫時隱藏。移開或關閉視窗或選單後，圖片會恢復顯示。

</details>

<details>
<summary><strong>影片只顯示一張靜態圖片</strong></summary>

先確認圖片設定中的 `autoplay` 已啟用。設定 `autoplay = false` 時，載入完成的影片會停在第一個影格。兩個後端都需要能從 `$PATH` 找到 `ffmpeg`，才能準備影片影格，包含這個靜態首格。Snacks 後端可在 Kitty 中播放，包括 tmux 內的預覽。請透過套件管理器安裝 FFmpeg，例如 `brew install ffmpeg`。

</details>

<details>
<summary><strong>按 Enter 沒有開啟圖片分頁</strong></summary>

請使用 `:MdRender tab` 之類的文件預覽，選擇 [Snacks 後端](#選用-snacks-圖片後端)，並確認 `:echo executable('magick')` 回傳 `1`。等圖片載入完成，再將游標移到圖片或其標題上按 Enter。內建的 `:MdRender demo` 展示視窗沒有提供這個開圖操作。

</details>

<details>
<summary><strong>Mermaid 圖表沒有顯示</strong></summary>

Mermaid 圖表需要 [@mermaid-js/mermaid-cli](https://github.com/mermaid-js/mermaid-cli) 提供的 `mmdc` 指令及其無頭瀏覽器。可用 `npm install -g @mermaid-js/mermaid-cli` 安裝；找不到時，預設保留為程式碼區塊。若找到 `mmdc` 仍失敗，請查看 `:messages`，並用小型圖表執行 `mmdc -i diagram.mmd -o diagram.png`，確認瀏覽器或語法錯誤。每次 Mermaid 繪圖都使用獨立工作目錄，因此不會載入文件所在專案或其上層目錄的 Puppeteer 設定；受支援的 `PUPPETEER_*` 環境設定仍有效。明確設定 `mermaid_allow_npx = true` 後，才允許 npm 以隔離的專案 prefix 下載並執行指定版本的 CLI。這會避開文件所在專案的 `.npmrc` 與本機套件，但仍信任你的 npm 設定、套件來源及相依套件；執行時的替代方式並未鎖定完整相依版本。

啟用 `npx` 替代方式後，若需要下載 CLI 或無頭瀏覽器，第一次繪圖可能要等幾分鐘。

</details>

<details>
<summary><strong>PlantUML 圖表沒有顯示</strong></summary>

標記為 `plantuml` 或 `puml` 的程式碼區塊，會在 `$PATH` 中有 `plantuml` 時使用本機繪圖；另一種方式是安裝 `java`，並讓 `$PLANTUML_JAR` 指向可讀取的 `plantuml.jar`。任一方式可用時，就能將區塊轉為圖表。

本機繪圖需要 PlantUML 1.2020.11 以上版本，並使用 [SANDBOX 模式](https://plantuml.com/security)，封鎖本機檔案與 URL 存取，包括外部引用。較舊、無法辨識或未在有限時間內回應版本查詢的工具視為不可用。這是繪圖工具的存取政策，並非作業系統沙箱；已安裝的執行檔仍屬信任範圍。

外掛不會自動替你選擇遠端服務。使用別人的 PlantUML 伺服器，代表會把圖表原始文字傳送給對方；因此沒有本機工具時，預設保留為程式碼區塊。若要使用伺服器，請明確指定：

```lua
require("md-render.image").setup {
  -- 可使用自己的服務，或公開的 "https://www.plantuml.com/plantuml"。
  -- 圖表原始文字會傳送到指定服務，請了解這一點後再選擇。
  plantuml_server = "https://plantuml.example.com/plantuml",
}
```

使用伺服器也需要 `curl`，其安全模式由伺服器決定。產生的圖表會依原始文字與繪圖政策／伺服器身分快取於 `stdpath("cache")/md-render/plantuml`；本機 SANDBOX 與不同伺服器的結果不會混用。

</details>

<details>
<summary><strong>圖片快取在哪裡？如何清除？</strong></summary>

持久媒體快取位於 `stdpath("cache")/md-render`，包含下載的圖片／影片、轉檔 PNG、圖表與動畫影格。使用同一目錄的 Neovim 實例會共用檔案，重新啟動後仍會保留。沒有自動到期、淘汰或總容量配額。`image.reset_cache()` 不會刪除快取檔案。

快取檔案與工具仍可用時可離線重用，但不保證永久保留；長期離線使用請自行保存本機附件。敏感媒體與產生的副本會保留至清除快取；一般刪除不代表安全抹除。Snacks 另行管理快取。

清除此外掛的快取：

1. 記下 `:checkhealth md-render` 或 `:lua print(require("md-render.image").cache_dir())` 顯示的確切目錄。
2. 停止**所有共用此目錄的 Neovim 實例**及相關下載、圖表產生或轉檔工作。
3. 全部停止後，在 Neovim 外用檔案管理員，**只刪除記下的目錄**。若有需要，另外清除 Snacks 的快取。

重新啟動 Neovim 並開啟文件；重新下載或產生媒體可能需要原始來源、工具與網路存取。

個別工作的上限無法限制快取總容量，也無法限制原生解碼工具的記憶體尖峰或暫存磁碟用量。上限與適用範圍請見[快取參考手冊](doc/md-render.twx)（`:help image.cache_dir()@tw`）。

</details>

<details>
<summary><strong>日文換行看起來不自然</strong></summary>

md-render 預設會套用 JIS X 4051 行首行尾禁則，但仍以字元為單位斷行。如果需要依日文詞組換行，請安裝 [budoux.lua](https://github.com/delphinus/budoux.lua)，外掛會自動偵測並使用。

</details>

<details>
<summary><strong>日文中 <code>**</code> 兩側的空白消失了</strong></summary>

這是預期行為。`これは **強調** です。` 中的空白，通常是為了讓只接受標記兩側有空白的剖析器辨識粗體；CommonMark 本身不需要這些空白，`これは**強調**です。` 一樣有效。移除標記後，這些空白只會變成文字之間的空隙，因此當兩側都是東亞全形字元時，md-render 會將空白移除；同一規則也適用於一般段落合併換行時的空白。

如果相鄰的是半形字元，則保留空白，例如 `これは **API** です。` 或 `これは **1** 番目`。兩個相鄰格式區段之間也會保留，例如 `**あ** **い**` 或連續兩個連結，避免原本分開的內容黏在一起。

</details>

<details>
<summary><strong>程式碼區塊沒有語法醒目提示</strong></summary>

需要能找到對應語言的 Treesitter 剖析器。Neovim 已內建 Lua 等部分語言的剖析器；其他語言可透過 [nvim-treesitter](https://github.com/nvim-treesitter/nvim-treesitter) 安裝，手動安裝方式請見 `:help treesitter-parsers`。

</details>

## 作為程式庫使用

<details>
<summary><strong>程式 API</strong></summary>

可以透過繪製引擎建立帶有醒目提示的內容。以下範例的 `lines` 代表 Markdown 原始文件的各行文字：

```lua
local md = require("md-render")

-- 繪製單行 Markdown
local text, highlights, links = md.Markdown.render("**bold** and [link](https://example.com)")

-- 建立整份文件內容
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

-- 套用到緩衝區
local buf = vim.api.nvim_create_buf(false, true)
local ns = vim.api.nvim_create_namespace("my_ns")
md.display_utils.apply_content_to_buffer(buf, ns, content)

-- 顯示圖片，需要支援 Kitty graphics protocol 的終端機
-- 關閉視窗時會自動清除圖片。
local win = vim.api.nvim_get_current_win()
md.display_utils.setup_images(win, content, ns)
```

</details>

## 開發

### 執行測試

```bash
make test
```

需要 Neovim 與 Python 3。這會透過 `nvim --headless` 執行所有 `tests/*_test.lua`，並執行 `tests/tooling_test.py` 的工具檢查。新增符合 `*_test.lua` 命名方式的測試檔，會自動納入。相依項目與選用整合測試請見[測試說明](tests/README.md)。

## 授權

MIT，詳見 [LICENSE](LICENSE)。

`lua/md-render/vendor/` 中的第三方程式碼保留原樣，依其原有授權提供：其中包含 Neovim 的 `vim.async`（Apache-2.0），讓 Neovim 0.12 也能使用 0.13 內建的非同步執行環境。詳見[該目錄的 README](lua/md-render/vendor/README.md)。
