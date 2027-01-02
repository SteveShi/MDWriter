# CHANGELOG

## [4.6.0] - 2027-01-02

### Added
- **Multi-Provider Bidirectional Cloud Sync**: Replaced the single-purpose Dropbox service with a unified `SyncCoordinator` and 5 native, zero-SDK sync providers: **Cloud Folder** (auto-detecting iCloud Drive, Dropbox, OneDrive, and Google Drive with atomic coordinated writes), **WebDAV** (Nextcloud, Jianguoyun, NAS, Alist), **S3-Compatible Storage** (Cloudflare R2, AWS S3, Backblaze B2, MinIO, Aliyun OSS via pure CryptoKit AWS SigV4), **Git Repository** (readable Markdown directory tree with `--no-gpg-sign` automated commits, remote pull/push, and external `.md` edit/file discovery), and **Dropbox API** (upgraded to full bidirectional sync).
- **Backup v4 & Three-Way Conflict-Safe Merge**: Upgraded `.mdwbk` backup format to v4 with stable `syncID`, tags, pinned state, memos, folder creation dates, optional embedded local images, and full backward compatibility with legacy v3 and encrypted `.mdwbk` archives. Conflicting edits are preserved automatically as note version snapshots, and full-library replace creates an automatic safety snapshot in `Application Support/MDWriter/SafetyBackups/`.
- **Unified Data, Export, Backup & Sync Entry Points**: Reorganized the `File` menu (`Versions`, `Import Files... ⌥⇧⌘I`, `Export`, `Library Backup`, `Sync Now ⇧⌘S`, `Print... ⌘P`), wired native printing and bulk exports (single note with images, group compiled book, group/library Markdown directory tree), added note/group context-menu export & version entries, added a sidebar Sync Status Capsule with one-click jump to **Data & Sync** settings, and unified Menu Bar and Settings backup/restore into a single `BackupCoordinatorSheet`.

### Improved & Fixed
- **Keychain Credential Storage & Simplified Plaintext-First Sync**: Removed the global master password / E2EE sync complexity while retaining read-only decryption for legacy encrypted `.mdwbk` backups; migrated Dropbox tokens and stored all WebDAV/S3/Git/Dropbox credentials securely in the macOS Keychain.
- **Fixed Sync Timer, Orphan Cleanup & Shortcuts**: Injected `ModelContainer` into `SyncCoordinator` at launch (fixing the legacy no-op auto-sync timer), resolved the `⇧⌘I` shortcut collision between Import and Insert Image, fixed `ChatMessage` orphan cleanup during replace-restore, fixed local image `baseURL` resolution in PDF/Image/Print exports, and polished Data & Sync settings layout and button alignment.

---

### Chinese
### 新增
- **多源双向云端同步引擎**：以统一的 `SyncCoordinator` 取代旧版单点 Dropbox 服务，内置 5 种原生零外部 SDK 同步源：**云盘同步目录**（自动识别本机 iCloud Drive、Dropbox、OneDrive、Google Drive 并采用原子协调写入）、**WebDAV**（适配坚果云、群晖 NAS、Nextcloud、Alist）、**S3 兼容对象存储**（纯 CryptoKit 实现标准 AWS SigV4，支持 Cloudflare R2、AWS S3、Backblaze B2、MinIO、阿里云 OSS）、**Git 仓库**（可读 Markdown 目录树双向推拉、自动跳过 GPG 弹窗并支持外部新建/编辑 `.md` 回流）以及修复升级为完整双向同步的 **Dropbox API**。
- **v4 备份格式与三方合并冲突保护**：升级 `.mdwbk` 至 v4，完整保留 `syncID`、标签、置顶状态、备忘、分组创建时间与可选内嵌图片，并 100% 向下兼容旧版 v3 及历史加密 `.mdwbk` 解密恢复；合并冲突自动保留为笔记历史快照，覆盖恢复前自动在 `Application Support/MDWriter/SafetyBackups/` 生成安全快照。
- **统一梳理数据、导出、备份与同步入口**：重组 `文件` 菜单（`版本`、`导入文件… ⌥⇧⌘I`、`导出`、`文库备份`、`立即同步 ⇧⌘S`、`打印… ⌘P`），接通原生打印与批量导出（单篇含图、分组/全库合集、标准 Markdown 目录树），补齐笔记/分组右键导出与版本入口，在侧边栏底部新增同步状态胶囊直达「数据与同步」设置页，并统一菜单栏与设置页共用 `BackupCoordinatorSheet`。

### 优化与修复
- **钥匙串凭据托管与纯文本优先体验**：移除全局主密码与加密同步复杂度，保留旧版加密 `.mdwbk` 只读解密兼容；所有 WebDAV/S3/Git/Dropbox 凭据统一安全存入 macOS 钥匙串并自动迁移清理旧明文 Token。
- **根因修复与界面打磨**：注入 `ModelContainer` 修复定时自动同步空转 Bug，解除 `⇧⌘I` 快捷键冲突，修复覆盖恢复遗漏清理 `ChatMessage` 与 PDF/长图/打印本地图片 `baseURL` 缺失问题，并优化「数据与同步」设置页按钮居中对齐与云盘显示隐私脱敏。

## [4.5.3] - 2027-01-02

### Improved & Fixed
- **AI Chat Markdown Rendering**: Rendered assistant and streaming chat replies with `AttributedString(markdown:options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))` via `ChatMarkdownText`, eliminating raw `**` asterisks while preserving newlines and text selection.
- **AI Chat Quick-Control Toggle Bar Wrapping**: Reused `FlowLayoutLayout` with configurable horizontal/vertical spacing inside `ChatInputView` so all 6 toggle pills wrap cleanly on narrow sidebars without clipping.
- **Export Preview Toolbar Layout**: Removed cramped fixed widths on the `Export Style` and `Paper Size` pickers in `ExportPreviewView` and raised minimum sheet width to `820pt`, eliminating truncation across both English and Simplified Chinese.
- **Documentation & Screenshots**: Refreshed `README.md` and `README_ZH.md` with sanitized macOS screenshots and accurate `v4.5.x` feature, theme, shortcut, and dependency references.

---

### Chinese
### 优化与修复
- **AI 对话内联 Markdown 渲染**：新增 `ChatMarkdownText` 并复用 `AttributedString(markdown:options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))` 渲染历史回复与流式内容，修复粗体等语法显示字面 `**` 的问题，同时保留换行与划词复制。
- **AI 对话快捷开关栏自适应换行**：开放现有 `FlowLayoutLayout` 的行列间距参数并在 `ChatInputView` 中复用，确保窄侧栏下全部 6 枚胶囊按钮完整换行展示，消除右侧裁切。
- **导出预览顶部下拉框排版修复**：移除 `ExportPreviewView` 中 `导出风格` 与 `纸张尺寸` 选择器的过窄固定宽度并调整弹窗最小宽度至 `820pt`，消除中英文界面截断。
- **文档与实机截图更新**：刷新 `README.md` 与 `README_ZH.md`，补充脱敏实机截图并校准 `v4.5.x` 主题、快捷键、内置工具数量与依赖版本说明。

## [4.5.2] - 2026-12-30

### Improved & Fixed
- **Native macOS 26+ Liquid Glass Overlays**: Introduced unified `LiquidGlassSurface` / `LiquidGlassContainer` components enabling system `.glassEffect(...)` and `GlassEffectContainer` across floating editor controls and panels (Search & Replace, Ghost Text capsule, Selection AI bar, Inline AI command/diff panel, Inline Entity popover, `[[WikiLink]]` completion, and Quick Open), while keeping native `NSPopover` translucency in Quick Entry and clean Material fallbacks on macOS 14–15.
- **Note List Sorting & Summary Performance**: Eliminated per-row redundant `O(N log N)` sorting in `NoteListView` and replaced full-document line splitting and repeated Markdown parsing in `NoteRowView` with O(1) early-exit `NoteSummaryFormatter` and `NoteSummaryCache`.
- **Faster Large-Document Editing (MDEditorKit 2.4.1)**: Upgraded `MDEditorKit` to `2.4.1` for O(1) zero-copy Markdown reconstruction on attachment-free documents, localized line-level incremental highlighting, and zero-allocation fence/math block scanning.

---

### Chinese
### 优化与修复
- **macOS 26+ 原生 Liquid Glass 浮层视觉**：新增统一的 `LiquidGlassSurface` / `LiquidGlassContainer` 封装，在 macOS 26+ 上为搜索替换栏、幽灵续写胶囊、选区 AI 工具条、内联 AI 指令与 Diff 面板、内联实体编辑弹窗、`[[WikiLink]]` 补全与快速打开面板启用系统原生 `.glassEffect(...)` 与 `GlassEffectContainer`（菜单栏速记浮窗直接复用原生 `NSPopover` 玻璃表面，macOS 14–15 平滑回退原生 Material）。
- **笔记列表排序与摘要渲染性能优化**：消除 `NoteListView` 每行重复触发的全量过滤与排序，将 `NoteRowView` 的全文切行与重复 `AttributedString` 解析改为 O(1) 早停摘要提取（`NoteSummaryFormatter`）与 `NoteSummaryCache` 缓存。
- **大文档编辑性能升级（MDEditorKit 2.4.1）**：升级至 `MDEditorKit 2.4.1`，引入无附件文档 O(1) 零拷贝源码重构、局部行级增量高亮与零分配围栏/数学块缓存扫描。

## [4.5.1] - 2026-12-29

### Improved & Fixed
- **Apple Intelligence Availability & Regional Compliance Handling**: Introduced unified `AppleIntelligenceAvailability` probing that distinguishes `.deviceNotEligible` (such as mainland China third-party `FoundationModels` eligibility gating), `.notEnabledInSettings`, `.modelNotReady`, and `.unsupportedOS` instead of showing misleading hardware requirements.
- **Clean Main UI & Disabled Settings State**: Automatically hides the Apple Intelligence tab in the main Dashboard when on-device Foundation Models are unavailable, and renders Apple Intelligence controls in Settings as greyed out and non-interactive with clear status explanations.
- **Standard Apple Intelligence Icon & Local LLM Fallback**: Standardized all Apple Intelligence icons to the official `apple.intelligence` SF Symbol (replacing generic `sparkles` icons), and enabled `AIAssistantView` and `DashboardAITab` to fall back cleanly to the configured Local LLM Engine without polluting chat history.

---

### Chinese
### 优化与修复
- **Apple 智能可用性与地区合规状态识别**：新增统一的 `AppleIntelligenceAvailability` 状态检测，精确区分设备/地区暂未开放第三方调用（如中国大陆 `FoundationModels` 门控）、系统设置未启用、模型准备中与系统版本不满足，取代原先误导性的硬件提示。
- **主界面自动隐藏与设置项置灰禁用**：检测到当前环境不支持第三方调用 Apple 智能时，主界面右侧仪表盘直接隐藏 Apple 智能图标；设置页中的 Apple 智能开关与翻译目标语言自动置灰不可操作，并展示明确的不可用原因说明。
- **标准 Apple 智能图标与本地 LLM 自动降级**：统一使用系统标准的 `apple.intelligence` 图标样式替代 `sparkles`（多个 ✨）；修复 `AIAssistantView` 与 `DashboardAITab` 在 Apple 智能不可用时连带不可用的问题，支持无历史污染地自动降级至已配置的本地 LLM 引擎。

## [4.5.0] - 2026-12-06

### Added
- **OpenAI `/v1/responses` Dual-Protocol Support**: Upgraded `OpenAIClient` and `SSEParser` to support both `/v1/responses` and `/v1/chat/completions` streaming protocols with automatic endpoint negotiation and fallback caching, reasoning summary deltas, multi-turn function tool calling, and optional API Key authentication for Ollama, vLLM, LM Studio, and OpenRouter.
- **Zero-Config Offline Micro-Model Ghost Text (Isolated XPC MLX Service)**: Added a dedicated out-of-process `MDWriterInferenceService.xpc` target powered by Apple MLX (`mlx-swift-lm`) supporting selectable `mlx-community/Qwen3-0.6B-4bit` (~340 MB) and `mlx-community/Qwen3.5-0.8B-MLX-4bit` (~480 MB) with one-click in-app on-demand download (Hugging Face & HF-Mirror + SHA-256 verification), idle memory auto-unload, and circuit-breaker crash isolation so the editor process stays lightweight and protected.
- **Floating Quick Open Library Search (`⇧⌘O`)**: Added a centered Spotlight-style library search panel with scope switching (`Library` / `Selected Group`), folder path and Markdown-cleaned excerpts, keyboard navigation, `↩` open, and `⌘↩` reveal-in-group.

### Changed & Fixed
- **Apple Silicon (`arm64`) Exclusive Build**: Discontinued Intel (`x86_64`) builds to enable native MLX Metal acceleration inside the isolated XPC inference service.
- **System Appearance & Toolbar Polish**: Fixed Light-to-System appearance switching via native `NSApp.appearance` management, right-aligned content and editor toolbars on macOS 26+, and prevented right sidebar header overlap.

---

### Chinese
### 新增
- **OpenAI `/v1/responses` 双协议流式支持**：升级 `OpenAIClient` 与 `SSEParser`，原生兼容 `/v1/responses` 与 `/v1/chat/completions` 双协议，支持端点自动探测与降级缓存、思考摘要流、多轮函数工具调用及可选 API Key 鉴权，适配 Ollama、vLLM、LM Studio 与 OpenRouter。
- **免安装离线微模型幽灵续写（独立 XPC MLX 子进程）**：新增完全进程隔离的 `MDWriterInferenceService.xpc` 子进程目标，基于 Apple MLX (`mlx-swift-lm`) 支持可选 `mlx-community/Qwen3-0.6B-4bit`（约 340 MB）与 `mlx-community/Qwen3.5-0.8B-MLX-4bit`（约 480 MB），支持应用内一键按需下载（Hugging Face / HF-Mirror 国内镜像与 SHA-256 校验）、空闲自动释放显存与熔断保护，断网即用且零主进程崩溃风险。
- **悬浮式文库快速打开 (`⇧⌘O`)**：新增居中悬浮检索面板，支持文稿库与当前分组切换、路径与清理后的 Markdown 摘要预览、上下键选择、回车打开与 `⌘↩` 定位到所属分组。

### 变更与修复
- **Apple Silicon (`arm64`) 专属发布**：放弃 Intel (`x86_64`) 构建，全面面向 Apple Silicon 原生 MLX Metal 加速。
- **外观刷新与工具栏优化**：通过原生 `NSApp.appearance` 修复从浅色切回跟随系统时的界面刷新错乱问题，将中栏与编辑栏工具按钮对齐至栏目右侧，并修复右侧仪表盘与 AI 对话顶栏遮挡。

## [4.0.1] - 2026-11-27

### Added
- **Next-Gen Native Editor Engine (MDEditorKit 2.4.0)**: Upgraded inline writing experience with smart auto-pairing and overtype skip, empty-pair backspace cleanup, automatic list/quote continuation with ordered-list renumbering, hanging-indent syntax markers (outdent tags), zero-reflow Focus Mode (Sentence / Line / Paragraph), current-line highlight band, enhanced typewriter anchor with scroll-wheel browse pause, two-stage Home (`⌘←`), and paragraph reordering (`⌥⌘↑` / `⌥⌘↓`).
- **Native Offline LaTeX Math Rendering**: Real-time inline (`$...$`) and display (`$$...$$`) LaTeX math rendering inside the editor with baseline-aligned CoreGraphics vector output, caret-aware raw editing, and `$$` block expansion—zero WebView overhead and 100% offline.
- **Inline Entity Editor & `[[WikiLink]]` Autocomplete Popovers**: Edit links, images, and live-preview LaTeX formulas inline via a focused floating popover (`⌘⇧E`), and insert or create linked notes instantaneously while typing `[[`.
- **Context-Aware Docked Quick Action Bar & Command Popover**: Redesigned the bottom markup bar as a full-width docked bar seamlessly matching the editor canvas with subtle fade-out, accurate horizontal centering, live 5-state cursor-context switching (empty line / paragraph start / inline prose / selection / multi-paragraph / math block), active-state toggling, and a scope-aware searchable keyboard-first command popover.
- **System Appearance & 8 Dual-Mode Writing Themes**: Added **System** appearance mode alongside Light and Dark, and rebuilt all 8 built-in writing themes (**Default**, **Warm Paper**, **Freestraction**, **D26 Mono**, **D22**, **Solarized**, **Yosemite**, and **Nord**) with calibrated Light & Dark dual palettes and split theme preview swatches.
- **Refined 3-Pane macOS Interface**: Polished native sidebar vibrancy, redesigned the middle sheet list with calm selection highlights and crisp hairline dividers, and fixed top title clipping in the editor.
- **Publication-Grade Export Styles & Paginated Vector PDF**: Introduced 6 curated export typography themes (**Swiss**, **Academic**, **Manuscript**, **Editorial**, **Business**, and **Editor Theme**) with A4 / US Letter paper sizes. Rebuilt PDF export using native `WKWebView` print pagination for crisp multi-page vector PDFs, full offline LaTeX & Base64 local image embedding, and WYSIWYG preview.

### Improved & Fixed
- **Localization & Security**: Bundled `Localizable.xcstrings` resources with explicit `CFBundleLocalizations`, completed full English & Simplified Chinese coverage for all new settings, themes, and export controls, and added the `disable-library-validation` entitlement.
- **UI Polish**: Refined sidebar top alignment, smooth spring transitions, capsule pill buttons, and hid unfinished iCloud sync controls behind a code flag.
- **Editor Stability**: Fixed editor view identity handling so changing preferences no longer resets `NSTextView` focus or scroll position, and connected all Format menu commands directly to the active editor.

---

### Chinese
### 新增
- **原生编辑引擎全面升级（MDEditorKit 2.4.0）**：全面增强行内写作体验，支持智能成对符号补全与越过、空配对退格清除、列表/引用自动续行与有序列表重排、行首语法标记悬挂缩进（Outdent Tags）、零重排专注模式（按句/按行/按段高亮）、当前行背景带、打字机锚点与滚轮浏览暂停、两段式行首跳转（`⌘←`）以及段落上下移动（`⌥⌘↑` / `⌥⌘↓`）。
- **离线原生 LaTeX 数学公式渲染**：编辑器内直接实时渲染行内公式（`$...$`）与块级公式（`$$...$$`），采用基于 CoreGraphics 的基线对齐矢量渲染与光标避让源码编辑，并支持 `$$` 自动展开，100% 离线零 WebView 开销。
- **行内实体编辑弹窗与 `[[WikiLink]]` 自动补全**：新增链接、图片及带实时预览的 LaTeX 公式悬浮编辑弹窗（`⌘⇧E`）；输入 `[[` 时实时弹出笔记联想列表，支持一键跳转或新建关联笔记。
- **上下文感知底部停靠快捷栏与命令面板**：重构底部快捷符号栏为全宽贴底、与纸面同色无缝融合并精准居中的停靠底栏；按 5 态光标几何位置自动切换精简 3 项快捷动作（空行 / 段落行首 / 正文句中与段尾 / 局部选区 / 多段选区 / 公式块），支持当前块状态高亮与点击取消前缀，内置随上下文动态排序的可搜索键盘命令面板。
- **跟随系统外观与 8 套全双模式写作主题**：新增 **跟随系统 (System)** 外观模式，全面重构 8 套内置写作配色（**默认**、**暖书纸**、**柔灰专注**、**极简单色**、**D22 高对比**、**Solarized**、**Yosemite**、**Nord**），每套均内建精调的浅色与深色双色板并提供双色分屏预览卡片，切换日夜模式整窗无缝适配。
- **三栏界面视觉重塑**：恢复左侧边栏原生毛玻璃层次，重做中栏文稿列表为克制柔和选中态与极细分隔线，修复编辑器顶部标题裁切问题。
- **出版级导出样式与原生分页矢量 PDF**：新增 6 套排版导出主题（**Swiss**、**Academic**、**Manuscript**、**Editorial**、**Business**、**跟随编辑器主题**）及 A4 / US Letter 纸张切换；全面重构 PDF 导出管线，改用原生 `WKWebView` 打印分页输出高清多页矢量 PDF，完整保留 Markdown 排版、离线 LaTeX 公式与本地图片内嵌，并提供所见即所得实时预览。

### 优化与修复
- **双语本地化与安全性**：完善 `Localizable.xcstrings` 资源打包与 `CFBundleLocalizations` 声明，补齐全部新增设置项、主题与导出控件的中英文翻译，并补充 `disable-library-validation` 权限配置。
- **界面细节打磨**：优化侧边栏顶部对齐、弹簧过渡动画与胶囊按钮质感，并在代码开关启用前隐藏未开放的 iCloud 同步入口。
- **编辑器稳定性**：修复偏好设置变更导致 `NSTextView` 重建丢失焦点与滚动位置的问题，并完整打通顶部“格式”菜单栏命令。

## [4.0.0] - 2026-10-18

### Added
- **Inline AI Assistant & Visual Diff Review (`⌘K`)**: Seamlessly invoke AI anywhere in the editor with a native floating command bar and selection pill. Supports 8 preset actions (Polish, Shorten, Expand, Fix Grammar, Translate, Professional, Casual, Continue) or custom prompts. Review changes with unified red-green line diffs, word delta counters, one-click accept (`⏎`), reject (`Esc`), retry (`⌘R`), and deduplicated safety snapshots.
- **Local RAG & Paragraph-Level Semantic Search**: Built-in vector embedding engine powered by Apple `NaturalLanguage`. Automatically chunks library notes and caches 640-dim (Chinese) and 512-dim (English) sentence vectors for lightning-fast offline semantic search, hybrid keyword fusion, and autonomous tool calling via `semantic_search_library`.
- **Bidirectional [[WikiLinks]] & Backlinks Panel**: Full Obsidian-style internal linking. Type `[[Note Title]]` to navigate or instantly create new notes. Dedicated Backlinks inspector tab in the right dashboard lists referring documents with contextual excerpts.
- **On-Device Vision OCR**: Offline high-precision text recognition for local images and PDFs using Apple Vision (`VNRecognizeTextRequest`). Includes a new `ocr_image_content` tool expanding the built-in tool suite to 29 tools.
- **Proactive Ghost Text Writing Predictions**: Lightweight inline auto-completion controller. After a 1.2s typing pause, predicts next sentences using local LLMs; press `Tab ⇥` to accept predictions instantly.
- **External Local Folders Mounting**: Mount arbitrary local folders with security-scoped bookmarks. Two-way synchronization between external files and MDWriter with atomic disk write-backs.
- **Menu Bar Quick Entry (`⌥⇧N`)**: Lightweight menu bar popover (`NSStatusItem`) for capturing fleeting thoughts, memos, or markdown notes directly into Inbox with `⌘⏎`.
- **CoreSpotlight System Search & Deep Linking**: Real-time macOS Spotlight indexing for all notes, keywords, and folders. Search globally via Spotlight and jump directly to notes via `mdwriter://note/<id>`.
- **macOS App Intents & Shortcuts Integration**: Native Shortcuts and Siri actions including `CreateNoteIntent`, `SearchNotesIntent`, and `AppendToNoteIntent`.
- **KaTeX Formulas & Mermaid Diagram Rendering**: Native LaTeX math rendering (`$...$` and `$$...$$`) and Mermaid visual diagram generation in previews, PDF exports, and image cards.
- **Multi-Document Combined Book Export**: Merge multiple sheets or entire folders into structured books with auto-generated tables of contents and chapter breaks.
- **Note Pinning, Note Templates & Social Card Export**: Pin critical documents to the top, create notes from customizable templates, and export beautiful social media card images.
- **iCloud (CloudKit) Sync Architecture**: Ready-to-use CloudKit private database synchronization architecture and status diagnostics (defaults to Local-First mode without requiring paid developer credentials).

### Improved & Fixed
- Streaming thinking model support: Smoothly parse and fold `<think>` tags and `reasoning_content` in chat.
- Context mentions: Type `@` in chat to mention specific `@Note`, `@Folder`, or `@Memo`.
- Full Swift 6 strict concurrency compliance and zero-hardcoded bilingual localization.

---

### Chinese
### 新增
- **编辑器内联 AI 与行级 Diff 审阅卡片 (`⌘K`)**：原生毛玻璃悬浮指令栏与选区胶囊工具条，支持 8 项写作预设与自由提问；统一红绿行级 Diff 审阅卡片，支持实时增减字数统计、`Accept (⏎)` 采纳、`Reject (Esc)` 放弃、`Retry (⌘R)` 重试及修改前自动去重快照备份。
- **本地向量语义检索引擎 (Local RAG via Apple `NaturalLanguage`)**：基于 Apple 原生系统句子向量（中文 640 维、英文 512 维），实现本地全库段落级向量切片、增量内存缓存、余弦相似度计算与关键字混合加权重排序（Hybrid Fusion），AI 可自主跨笔记调取全库知识切片。
- **`[[WikiLinks]]` 双向链接与反向链接面板 (Backlinks)**：支持正向链接跳转与未创建笔记一键新建；右侧大纲面板新增专属 Links Tab，全库检索引用当前文档的上下文摘录卡片。
- **本地多模态视觉 (Vision OCR)**：基于 Apple 原生 Vision 框架实现中文/英文毫秒级离线图片/PDF 文本识别与图表结构化转 Markdown，内置 Tool Calling 工具链扩充至 29 个。
- **Ghost Text 实时写作续写建议**：光标停止输入 1.2s 防抖触发，智能结合上下文预测生成 1~2 句续写内容，悬浮胶囊展示，按下 `Tab ⇥` 键瞬间采纳。
- **外部本地文件夹直接挂载 (External Folders)**：原生支持挂载任意本地目录并利用 Security-Scoped Bookmarks 持久化；外部磁盘改动双向同步，应用内编辑原子防抖写回磁盘对应 `.md` 文件。
- **菜单栏全局速记窗口 (Quick Entry ⌥⇧N)**：系统菜单栏常驻笔墨图标，弹出极简毛玻璃浮动卡片，支持 `⌘⏎` 秒速保存至收集箱并自动收起。
- **CoreSpotlight 系统级搜索索引与深度链接**：全自动建立 macOS 系统聚焦（Spotlight）索引，全局搜索笔记标题、正文与标签，点击通过 `mdwriter://` 瞬间唤醒定位打开文档。
- **macOS App Intents 原生快捷指令**：提供新建笔记、搜索笔记、追加文本至笔记等系统 Shortcuts 与 Siri 动作。
- **KaTeX 数学公式与 Mermaid 图表原生渲染**：导出 PDF、长图与 HTML 预览均原生解析渲染 `$...$` 公式与 Mermaid 图表。
- **多文档合订导出 (Book Mode)**：支持按文件夹或手动排序将多篇独立笔记拼接为包含总目录、规范章节标题与分隔线的合订本长文。
- **笔记置顶、笔记模板与社交长图卡片导出**：笔记列表置顶、多场景开箱即用模板，以及一键导出精致社交分享长图卡片。
- **iCloud (CloudKit) 同步架构**：完整实现 CloudKit 云端同步状态机与偏好设置面板（默认保持本地优先 Local-First 安全模式，无需付费开发者证书即可稳定运行）。

### 优化与修复
- 思考模型流式解析：优雅折叠 `<think>` 思考过程与 `reasoning_content`。
- 上下文引用系统：聊天框输入 `@` 瞬间联想并引用 `@Note`、`@Folder` 或 `@Memo`。
- 全量 Swift 6 严格并发检查通过与 100% 界面双语本地化覆盖。

## [3.2.1] - 2026-07-30

### Added
- **Automatic AI Document Context Awareness**: LLMs automatically perceive active document metadata, word statistics, tags, and content according to configurable context levels (Off / Metadata / Full Document), eliminating manual copy-pasting.
- **AI Quick Control Toggles Bar**: Added quick toggle pill buttons directly inside the chat input box for Extended Thinking, Web Search, MCP extensions, and Document Context levels.
- **Customizable System Prompt**: Enhanced default writing assistant prompt with support for user-defined custom system instructions in AI Settings pane.
- **Sidebar Tags Classification & Filtering**: Introduced a dedicated Tags section in the library sidebar, listing all document tags with real-time note counts for instant tag-based filtering.
- **Markdown Emphasis & Export PDF Styling Fix**: Fixed an issue where italic text (*text*) was wrongly tinted with gold/yellow emphasis colors in the editor, and normalized line breaks & CSS rules in exported PDF and HTML documents.

---

### Chinese
### 新增与修复
- **AI 智能文档上下文自动感知**：大模型可根据配置的上下文层级（关闭 / 元数据 / 完整文档）自动感知当前文档标题、标签、字数及文本内容，告别手动复制粘贴与文本拼接。
- **AI 对话控制快捷开关栏**：在对话输入框上方集成一键控制胶囊按钮，可实时开关深度思考 (Thinking)、联网搜索 (Web Search)、MCP 扩展工具以及一键循环切换文档上下文层级。
- **自定义 System Prompt 系统提示词**：升级了内置的 macOS 原生写作助手提示词，并在 AI 设置面板中提供了可自定义的 Prompt 编辑器。
- **侧边栏 Tags 标签分类与自动筛选**：在侧边栏导航中新增 Tags 专属分组，实时汇总呈现全库所有笔记标签及对应的关联文档数量，点击即可瞬间筛选对应标签文档。
- **Markdown 强调样式与 PDF 导出对齐修复**：彻底修正了编辑器中 `*斜体*` 被误染成黄色高亮下划线的问题（使强调样式精准继承正文色彩），并补齐了导出 PDF/HTML 中的段落与换行 CSS 规范。

## [3.1.0] - 2026-07-29

### Added
- **AES-256 Encrypted Backup & Restore**: Secure library backup export and import (`.mdwbk`) encrypted with AES-256-GCM and 20,000-round PBKDF2 key derivation. Master encryption password stored safely in macOS Keychain.
- **Dropbox Cloud Sync with E2EE**: End-to-end encrypted synchronization supporting both native local Dropbox directories and Dropbox REST API token modes. All synced documents are encrypted locally before uploading.
- **CJK Italic Obliqueness**: Fixed CJK and Chinese character italic rendering in AppKit TextKit 2 editor by applying `.obliqueness: 0.2` character slant.
- **Full Markdown Syntax Alignment**: Standardized inline Markdown regex parsing for `*italic*`, `_italic_`, `**bold**`, `__bold__`, `***bolditalic***`, and `___bolditalic___`.
- **PDF & HTML Line Break Alignment**: Ensured editor line breaks are preserved in exported PDF, HTML, and RTF documents by converting soft line breaks to hard breaks and applying `white-space: pre-wrap` CSS formatting.
- **Backup & Sync Settings Pane**: Dedicated `BackupSyncSettingsView` tab in Settings window (`⌘,`) for managing encryption passwords, library backups, and Dropbox sync configurations.

---

### Chinese
### 新增
- **AES-256 全库加密备份与恢复**：支持全量文档库导出为 `.mdwbk` 加密快照，基于 AES-256-GCM 算法与 20,000 次 PBKDF2 哈希派生，主解密密码可保存于 macOS Keychain 钥匙串。
- **Dropbox 端到端加密 (E2EE) 云端同步**：全面支持本地 Dropbox 目录与 Dropbox REST API 令牌双同步模式，同步数据在本地即时加密后再行上传，保障数据绝对私密。
- **中文与 CJK 斜体渲染修复**：针对 macOS 系统中文字体缺乏原生斜体字形的问题，增加了 `.obliqueness: 0.2` 字符倾斜度渲染，完美修复 `*中文斜体*` 显示。
- **Markdown 语法全量对齐**：全面补齐并规范了 `*斜体*`、`_斜体_`、`**加粗**`、`__加粗__`、`***加粗斜体***`、`___加粗斜体___` 等多重 Markdown 强调语法。
- **PDF / HTML 换行精准对齐**：排除了软换行合并掉段落换行的问题，导出的 PDF、HTML 以及 RTF 文档与编辑器看到的换行排版 100% 保持一致。
- **“备份与同步”设置面板**：在设置窗口（`⌘,`）中新增专属设置页，一站式配置数据加解密、全库备份恢复以及 Dropbox 同步模式。

## [3.0.0] - 2026-07-29

### Added
- **Local LLM Engine Integration**: Full support for local OpenAI-compatible AI engines including Ollama, LM Studio, oMLX, llama.cpp, MLX, Jan, and custom endpoints with zero data cloud uploads.
- **AI Chat Panel**: Integrated right sidebar panel (`⇧⌘L`) with instant model switching, note-bound SwiftData message history, and rich Markdown response rendering.
- **Full Tool Calling Suite**: Built-in 18-tool execution engine allowing AI to manipulate active document selections, manage library notes, edit metadata, format Markdown tables/code, and configure MCP servers.
- **Model Context Protocol (MCP)**: Native MCP Host integration powered by `mcp-swift-sdk @ 0.12.1`. Supports stdio servers, visual preset templates (Filesystem, Fetch, Puppeteer, Brave, GitHub), native folder picking, and AI-driven server registration.
- **Multi-Engine Privacy Web Search**: Integrated DuckDuckGo (zero API key), SearXNG (self-hosted), Brave, Tavily, Exa, Google, and Bing web search with collapsible search source cards in chat.
- **Apple Intelligence Division**: Clear functional division reserving Apple Intelligence for lightweight on-device summaries, title generation, auto-tagging, and translation, while offloading complex creative tasks to local LLMs.

---

### Chinese
### 新增
- **本地大模型引擎接入**：全量支持 Ollama、LM Studio、oMLX、llama.cpp、MLX、Jan 及自定义端点等本地大模型引擎，执行本地优先策略，数据绝不上云。
- **AI 对话面板**：新增右侧独立 AI 对话面板（快捷键 `⇧⌘L`），支持实时模型选择、与笔记绑定持久化的 SwiftData 对话历史以及 Markdown 富文本渲染。
- **全量 Tool Calling 工具链**：内置 18 个操控工具，允许大模型直接接管编辑器选区操控、文稿库笔记管理、元数据设置、Markdown 表格与代码块格式化及 MCP 服务管理。
- **Model Context Protocol (MCP) 扩展支持**：基于 `mcp-swift-sdk @ 0.12.1` 实现原生 MCP 宿主，内置零门槛预设库（文件系统、网页抓取、Puppeteer、Brave 搜索、GitHub）、原生文件夹选择器，并支持大模型通过对话直接添加扩展。
- **多引擎隐私网络搜索**：支持 DuckDuckGo（内置免 Key）、SearXNG（自建实例）、Brave、Tavily、Exa、Google、Bing 等 7 大搜索引擎，对话框中提供可折叠搜索来源卡片。
- **Apple Intelligence 分工优化**：明确端侧分工，Apple Intelligence 专注于轻量级摘要、标题生成、标签提取与快速翻译，复杂创作与功能操控交由本地大模型。
