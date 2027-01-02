# MDWriter

<p align="center">
  <img src="MDWriter/Assets.xcassets/AppIcon.appiconset/mac_1024x1024@1x.png" alt="MDWriter Icon" width="112" />
</p>

<p align="center">
  <b>专为 macOS 打造的原生态、本地优先 Markdown 写作台。</b><br/>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/版本-4.5.3-007AFF.svg?style=flat-square" alt="Version 4.5.3" />
  <img src="https://img.shields.io/badge/平台-macOS%2014.0+-000000.svg?style=flat-square&logo=apple" alt="Platform macOS 14.0+" />
  <img src="https://img.shields.io/badge/语言-Swift%206.0-F05138.svg?style=flat-square&logo=swift" alt="Language Swift 6.0" />
  <img src="https://img.shields.io/badge/架构-Apple%20Silicon%20(arm64)-blue.svg?style=flat-square" alt="Apple Silicon Only" />
  <img src="https://img.shields.io/badge/协议-MPL%202.0-green.svg?style=flat-square" alt="License MPL 2.0" />
</p>

<p align="center">
  <a href="./README.md">English</a>
</p>

MDWriter 是一款采用 **SwiftUI**、**SwiftData** 与 **TextKit 2**（`MDEditorKit`）纯原生打造的 macOS Markdown 写作台。面向沉浸式长文创作与个人知识管理，将克制的三栏写作空间与本地优先 AI（Ollama、LM Studio、MLX 及进程隔离的离线 XPC 微模型）、`[[WikiLinks]]` 双向链接、端侧 Vision OCR、外部文件夹挂载、离线 LaTeX 公式和出版级 PDF/HTML/长图导出融为一体。

<p align="center">
  <img src="images/screenshots/editor-workspace.png" alt="MDWriter 三栏写作界面，含原地 Markdown 渲染与 macOS 26+ Liquid Glass 工具栏" width="900" />
</p>

---

## 界面截图

> 以下截图均直接采集自 macOS 上运行的 **MDWriter 4.5.x** 实机界面，示例文本采用公版古文《洛神赋》，已移除图片元数据，不包含任何个人数据、本地路径或密钥信息。

<table>
  <tr>
    <td width="50%" align="center">
      <img src="images/screenshots/quick-open.png" alt="Liquid Glass 悬浮式快速打开面板" /><br/>
      <sub><b>悬浮式快速打开（⇧⌘O）</b> — Liquid Glass 质感全库检索面板</sub>
    </td>
    <td width="50%" align="center">
      <img src="images/screenshots/inline-ai.png" alt="Liquid Glass 内联 AI 指令栏浮层" /><br/>
      <sub><b>内联 AI 指令栏（⌘K）</b> — 贴合光标位置的悬浮编辑指令栏</sub>
    </td>
  </tr>
  <tr>
    <td width="50%" align="center">
      <img src="images/screenshots/dashboard-inspector.png" alt="右侧仪表盘检查面板" /><br/>
      <sub><b>仪表盘面板（⌘4）</b> — 概览、统计、大纲、双链、媒体与笔记</sub>
    </td>
    <td width="50%" align="center">
      <img src="images/screenshots/export-preview.png" alt="出版级导出预览窗口" /><br/>
      <sub><b>导出预览</b> — 矢量 PDF、HTML 与社交长图，内置 6 套排版风格</sub>
    </td>
  </tr>
</table>

---

## v4.5.x 更新亮点

### v4.5.3 — AI 对话与导出预览细节完善
* **对话 Markdown 渲染与开关栏换行**：历史回复与流式回复支持内联 Markdown 渲染（`ChatMarkdownText`），窄侧栏下 6 枚快捷开关通过 `FlowLayoutLayout` 自动换行无裁切。
* **导出预览顶栏防截断**：移除固定窄框并将弹窗最小宽度调至 `820pt`，完整显示中英文 `导出风格` 与 `纸张尺寸`。
* **文档与截图刷新**：补充脱敏实机截图并同步校准中英文 README。

### v4.5.2 — macOS 26+ 原生 Liquid Glass 与大文档性能升级
* **原生 Liquid Glass 浮层**：新增统一的 `LiquidGlassSurface` / `LiquidGlassContainer` 封装，在 macOS 26+ 上为搜索替换栏、幽灵续写胶囊、选区 AI 条、内联 AI 指令/Diff 面板、内联实体编辑弹窗、`[[WikiLink]]` 补全与快速打开启用系统 `.glassEffect(...)` 与 `GlassEffectContainer`（速记浮窗复用原生 `NSPopover` 质感，macOS 14–15 平滑回退 Material）。
* **笔记列表排序与摘要缓存**：消除 `NoteListView` 每行重复的全量排序，通过 O(1) 早停 `NoteSummaryFormatter` 与 `NoteSummaryCache` 提升大文库滚动流畅度。
* **MDEditorKit 2.4.1**：无附件文档实现 O(1) 零拷贝源码重构，支持局部行级增量高亮与零分配围栏/数学块扫描。

### v4.5.1 — Apple 智能可用性检测与自动降级
* **精确状态探测**：`AppleIntelligenceAvailability` 准确区分设备/地区暂未开放第三方调用（如中国大陆 `FoundationModels` 门控）、系统设置未启用、模型准备中与系统版本不满足。
* **干净自适应界面**：不可用时自动隐藏仪表盘中的 Apple 智能标签页，设置页对应选项置灰并说明原因；统一采用官方 `apple.intelligence` SF Symbol，并支持无历史污染地自动降级至已配置的本地 LLM 引擎。

### v4.5.0 — `/v1/responses` 双协议、离线 XPC MLX 与快速打开
* **OpenAI `/v1/responses` 双协议**：自动协商 `/v1/responses` 与 `/v1/chat/completions` 并缓存降级结果，支持流式思考摘要、多轮函数工具调用与可选 API Key 鉴权（适配 Ollama、vLLM、LM Studio 与 OpenRouter）。
* **免安装离线微模型幽灵续写（独立 XPC MLX 子进程）**：支持应用内按需下载 `mlx-community/Qwen3-0.6B-4bit`（约 340 MB）或 `mlx-community/Qwen3.5-0.8B-MLX-4bit`（约 480 MB），提供 Hugging Face / HF-Mirror 国内镜像与 SHA-256 校验；完全隔离在独立的 `MDWriterInferenceService.xpc` 子进程中运行，保障主进程稳定并在空闲时自动释放显存。
* **悬浮式文库快速打开（`⇧⌘O`）**：居中检索面板，支持文稿库与当前分组切换、路径与清理后的摘要预览、`↩` 打开与 `⌘↩` 在分组中定位。
* **Apple Silicon 专属（`arm64`）**：全面面向 M1 及更新机型以启用原生 MLX Metal 加速；不再提供 Intel（`x86_64`）构建（Intel 用户请使用 v4.0.1）。

---

## 核心功能

### 原生 TextKit 2 编辑器（`MDEditorKit 2.4.1`）
* **原地行内 Markdown 样式**：纯 TextKit 2 原生渲染，支持行首语法标记悬挂缩进（Outdent Tags）、智能成对符号补全与越过、空配对退格清理、列表/引用自动续行与有序列表重排，以及中文斜体倾斜渲染（`.obliqueness`）。
* **离线原生 LaTeX 数学公式**：基于 CoreGraphics 实时矢量渲染行内（`$...$`）与块级（`$$...$$`）公式，支持光标避让源码编辑，零 WebView 开销。
* **内联实体编辑与 `[[WikiLink]]` 自动补全**：通过浮窗原地编辑链接、图片与实时预览公式（`⌘E`）；输入 `[[` 即时联想或创建关联笔记。
* **上下文感知底部快捷栏**：全宽贴底停靠，随光标位置动态切换快捷动作，配合可搜索的键盘命令面板（`···` / `⌘\`）。
* **专注与打字机模式**：零重排专注模式（关闭 / 按句 / 按段）、当前行背景带、打字机锚点与滚轮浏览暂停、两段式行首跳转（`⌘←`）及段落上下移动（`⌥⌘↑` / `⌥⌘↓`）。
* **系统外观与 8 套双模式写作主题**：支持 **跟随系统**、**亮色**、**暗色** 三种外观；内置 **默认**、**暖书纸（Warm Paper）**、**柔灰专注（Studio Gray）**、**极简单色（Monochrome）**、**D22**、**Solarized**、**Yosemite** 与 **Nord** 共 8 套精调亮/暗双色板主题。

### 本地优先 AI、RAG 与视觉 OCR
* **通用本地大模型引擎**：原生适配 Ollama、LM Studio、oMLX、llama.cpp、MLX（`mlx-lm`）、Jan 及自定义 OpenAI 兼容服务端。
* **内联 AI 与行级 Diff 审阅（`⌘K`）**：内置 8 项预设动作（润色、精简、扩写、语法纠错、翻译、商务语气、休闲语气、续写）与自由指令，配备选区悬浮胶囊、红绿行级 Diff 卡片与字数增减统计，支持 `⏎` 采纳 / `Esc` 放弃 / `⌘R` 重试及修改前自动去重快照。
* **AI 对话面板（`⇧⌘L`）**：笔记绑定持久化 SwiftData 会话历史、`<think>` 思考过程折叠、`@Note` / `@Folder` / `@Memo` 上下文引用，以及深度思考、联网搜索、MCP、文档上下文层级与 Vision OCR 快捷开关。
* **29 个内置 Tool Calling 工具**：覆盖文档编辑、文稿库管理、大纲读取、格式插入、快照与对比、网页搜索与抓取、文档导出、MCP 管理、向量语义检索（`semantic_search_library`）及离线 OCR（`ocr_image_content`）。
* **端侧本地 RAG（`NaturalLanguage`）**：基于 Apple 系统句子向量的段落级切片缓存与关键字混合重排序，完全本地运行。
* **Ghost Text 实时续写**：输入停顿后自动触发本地微模型续写建议，按 `Tab` 一键采纳。
* **MCP 宿主与隐私搜索**：基于 `mcp-swift-sdk @ 0.12.1` 的原生 stdio MCP 客户端，内置 **DuckDuckGo**、**SearXNG**、**Brave**、**Tavily**、**Exa**、**Google**、**Bing** 7 大搜索引擎。

### 文稿库、系统集成与出版级导出
* **三栏导航与仪表盘（`⌘4`）**：SwiftData SQLite 存储，支持文件夹、标签计数、置顶、模板与版本快照；右侧仪表盘提供 **概览、统计、大纲、链接/反链、媒体、笔记** 6 大标签页（环境支持时自动显示 **Apple 智能** 标签页）。
* **外部文件夹挂载**：基于 Security-Scoped Bookmark 双向同步本地 Markdown 目录，编辑器修改原子防抖写回磁盘。
* **系统级集成**：菜单栏全局速记（`⌥⇧N`）、CoreSpotlight 系统搜索与 `mdwriter://` 深度链接、macOS App Intents 与快捷指令。
* **出版级导出预览**：内置 6 套排版风格（**Swiss**、**Academic**、**Manuscript**、**Editorial**、**Business**、**跟随编辑器主题**）与 **A4 / US Letter** 纸张尺寸；基于原生 `WKWebView` 分页输出高清矢量 PDF（内嵌离线 LaTeX 与 Base64 本地图片），同时支持 HTML、富文本（Word）、Markdown、多文档合订本（Book Mode）与社交长图卡片。
* **加密备份与同步**：支持 AES-256-GCM 全库加密备份（`.mdwbk`，PBKDF2 + Keychain）及 Dropbox 端到端加密（E2EE）同步。

---

## 常用快捷键

| 功能 | 快捷键 |
| :--- | :--- |
| 新建文稿 / 新建分组 | `⌘N` / `⇧⌘N` |
| 菜单栏全局速记 | `⌥⇧N` |
| 悬浮式快速打开 | `⇧⌘O` |
| 内联 AI 助手 | `⌘K` |
| AI 对话面板 | `⇧⌘L` |
| 编辑光标处链接或公式 | `⌘E` |
| 显示全部标记 / 命令面板 | `⌘\` |
| 行内公式 / 块级公式 | `⌃⌘M` / `⌃⇧⌘M` |
| 段落上移 / 下移 | `⌥⌘↑` / `⌥⌘↓` |
| 切换文稿库 / 仪表盘 | `⌘1` / `⌘4` |
| 查找 / 查找与替换 | `⌘F` / `⌥⌘F` |
| 快捷键速查面板 | `⌘/` |

---

## 安装指南

### 下载预编译应用
前往 [Releases](https://github.com/SteveShi/MDWriter/releases) 下载最新的 **Apple Silicon（`arm64`）** 构建。

> **系统要求（v4.5+）：** Apple Silicon Mac（M1 及以上）与 macOS 14.0+。Intel（`x86_64`）机型请使用 v4.0.1。

### Homebrew Cask
```bash
brew tap SteveShi/tap
brew install --cask mdwriter
```

### 源码编译
**环境要求：** Apple Silicon Mac、macOS 14.0+、Xcode 16.0+、[Tuist](https://tuist.io/)。

```bash
git clone https://github.com/SteveShi/MDWriter.git
cd MDWriter
tuist generate --no-open
xcodebuild -workspace MDWriter.xcworkspace -scheme MDWriter -configuration Debug -destination 'platform=macOS' build
```

---

## 技术栈

- **SwiftUI & SwiftData**：macOS 原生界面与 SQLite 持久化（`Swift 6.0` 严格并发）。
- **MDEditorKit（`2.4.1+`）**：基于 TextKit 2 的原地 Markdown 编辑引擎与离线 CoreGraphics LaTeX 数学渲染。
- **Apple MLX（`mlx-swift-lm 3.33.0+`）& `swift-transformers (1.1.0+)`**：独立进程 `MDWriterInferenceService.xpc` 离线续写运行时。
- **Apple NaturalLanguage & Vision**：端侧语义向量 RAG 与离线 OCR。
- **Apple AppIntents & CoreSpotlight**：系统快捷指令与 Spotlight 索引。
- **mcp-swift-sdk（`0.12.1+`）**：Model Context Protocol 宿主实现。
- **Sparkle（`2.9.4+`）**：原生应用内自动更新。

---

## 授权协议

MDWriter 基于 **Mozilla Public License 2.0 (MPL-2.0)** 开源协议分发。
