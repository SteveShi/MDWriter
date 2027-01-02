# MDWriter

<p align="center">
  <img src="MDWriter/Assets.xcassets/AppIcon.appiconset/mac_1024x1024@1x.png" alt="MDWriter Icon" width="112" />
</p>

<p align="center">
  <b>A native, local-first Markdown writing desk for macOS.</b><br/>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/Version-4.5.3-007AFF.svg?style=flat-square" alt="Version 4.5.3" />
  <img src="https://img.shields.io/badge/Platform-macOS%2014.0+-000000.svg?style=flat-square&logo=apple" alt="Platform macOS 14.0+" />
  <img src="https://img.shields.io/badge/Language-Swift%206.0-F05138.svg?style=flat-square&logo=swift" alt="Language Swift 6.0" />
  <img src="https://img.shields.io/badge/Architecture-Apple%20Silicon%20(arm64)-blue.svg?style=flat-square" alt="Apple Silicon Only" />
  <img src="https://img.shields.io/badge/License-MPL%202.0-green.svg?style=flat-square" alt="License MPL 2.0" />
</p>

<p align="center">
  <a href="./README_ZH.md">简体中文</a>
</p>

MDWriter is a native macOS Markdown writing desk built with **SwiftUI**, **SwiftData**, and **TextKit 2** (`MDEditorKit`). Designed for focused long-form writing and personal knowledge management, it combines a quiet three-pane workspace with local-first AI (Ollama, LM Studio, MLX, and isolated offline XPC micro-models), bidirectional `[[WikiLinks]]`, on-device Vision OCR, external folder mounting, offline LaTeX math, and publication-grade PDF/HTML/card export.

<p align="center">
  <img src="images/screenshots/editor-workspace.png" alt="MDWriter three-pane workspace with inline Markdown styling and macOS 26+ Liquid Glass toolbar" width="900" />
</p>

---

## Screenshots

> All screenshots below are captured directly from **MDWriter 4.5.x** running on macOS using public-domain classical literature (*Luo Shen Fu* / 《洛神赋》) with no personal data, paths, or credentials.

<table>
  <tr>
    <td width="50%" align="center">
      <img src="images/screenshots/quick-open.png" alt="Floating Quick Open panel with Liquid Glass" /><br/>
      <sub><b>Floating Quick Open (⇧⌘O)</b> — Spotlight-style library search with Liquid Glass</sub>
    </td>
    <td width="50%" align="center">
      <img src="images/screenshots/inline-ai.png" alt="Inline AI command bar overlay with Liquid Glass" /><br/>
      <sub><b>Inline AI Command Bar (⌘K)</b> — Cursor-anchored AI editing overlay</sub>
    </td>
  </tr>
  <tr>
    <td width="50%" align="center">
      <img src="images/screenshots/dashboard-inspector.png" alt="Document Dashboard Inspector panel" /><br/>
      <sub><b>Dashboard Inspector (⌘4)</b> — Overview, stats, outline, backlinks, media & notes</sub>
    </td>
    <td width="50%" align="center">
      <img src="images/screenshots/export-preview.png" alt="Publication-grade Export Preview dialog" /><br/>
      <sub><b>Export Preview</b> — Vector PDF, HTML & social image cards with 6 typography styles</sub>
    </td>
  </tr>
</table>

---

## What's New in v4.5.x

### v4.5.3 — AI Chat & Export Preview Polish
* **Chat Inline Markdown & Wrapping Toggle Bar**: Renders bold/italic/inline code cleanly in persisted and streaming chat bubbles (`ChatMarkdownText`), and wraps all 6 quick-control pills via `FlowLayoutLayout` on narrow sidebars without clipping.
* **Export Preview Toolbar Layout**: Eliminates truncation on the `Export Style` and `Paper Size` pickers (`minWidth: 820`) across English and Simplified Chinese.
* **Refreshed Documentation**: Adds sanitized macOS screenshots and aligned `v4.5.x` references across `README.md` and `README_ZH.md`.

### v4.5.2 — Native macOS 26+ Liquid Glass & Large-Document Performance
* **Liquid Glass Overlays**: Unified `LiquidGlassSurface` / `LiquidGlassContainer` components apply native `.glassEffect(...)` and `GlassEffectContainer` across floating editor overlays (Find & Replace, Ghost Text capsule, Selection AI bar, Inline AI command/diff panel, Inline Entity popover, `[[WikiLink]]` completion, and Quick Open), with native `NSPopover` translucency in Quick Entry and Material fallbacks on macOS 14–15.
* **Note List Sorting & Summary Cache**: Removed redundant per-row sorting in `NoteListView` and introduced O(1) early-exit `NoteSummaryFormatter` and `NoteSummaryCache` for smooth scrolling in large libraries.
* **MDEditorKit 2.4.1**: Zero-copy O(1) Markdown reconstruction on attachment-free documents, localized line-level incremental highlighting, and zero-allocation fence/math block scanning.

### v4.5.1 — Apple Intelligence Availability & Graceful Fallback
* **Accurate Runtime Probing**: `AppleIntelligenceAvailability` distinguishes `.deviceNotEligible` (e.g. regional `FoundationModels` third-party gating), `.notEnabledInSettings`, `.modelNotReady`, and `.unsupportedOS`.
* **Clean Adaptive UI**: Automatically hides the Apple Intelligence Dashboard tab when unavailable, disables related Settings controls with clear explanations, standardizes on the `apple.intelligence` SF Symbol, and falls back cleanly to the configured Local LLM Engine without polluting chat history.

### v4.5.0 — Dual-Protocol Local LLM, Isolated Offline MLX & Quick Open
* **OpenAI `/v1/responses` Dual Protocol**: Automatic negotiation between `/v1/responses` and `/v1/chat/completions` with fallback caching, streaming reasoning summaries, multi-turn function tool calling, and optional API key auth (Ollama, vLLM, LM Studio, OpenRouter).
* **Offline Micro-Model Ghost Text (Isolated XPC MLX)**: One-click on-demand download of `mlx-community/Qwen3-0.6B-4bit` (~340 MB) or `mlx-community/Qwen3.5-0.8B-MLX-4bit` (~480 MB) with Hugging Face / HF-Mirror selector and SHA-256 verification. Runs exclusively inside an out-of-process `MDWriterInferenceService.xpc` worker for crash isolation and idle memory auto-unload.
* **Floating Quick Open (`⇧⌘O`)**: Centered library search with scope switching (`Library` / `Selected Group`), path and cleaned excerpt previews, `↩` to open, and `⌘↩` to reveal in group.
* **Apple Silicon Exclusive (`arm64`)**: Targets Apple Silicon Macs (M1 or later) to unlock native MLX Metal acceleration. Intel (`x86_64`) builds are discontinued (v4.0.1 remains available for Intel Macs).

---

## Core Features

### Native TextKit 2 Editor (`MDEditorKit 2.4.1`)
* **In-Place Markdown Styling**: Pure TextKit 2 rendering with hanging-indent syntax markers (outdent tags), smart auto-pairing & overtype skip, empty-pair backspace cleanup, automatic list/quote continuation with ordered-list renumbering, and CJK italic obliqueness.
* **Offline Native LaTeX Math**: Real-time inline (`$...$`) and display (`$$...$$`) vector math rendered via CoreGraphics with caret-aware raw editing—zero WebView overhead.
* **Inline Entity & `[[WikiLink]]` Popovers**: Edit links, images, and live-preview LaTeX inline (`⌘E`), and autocomplete or create linked notes while typing `[[`.
* **Context-Aware Docked Quick Action Bar**: Full-width bottom bar adapting live across cursor contexts, paired with a searchable keyboard-first command popover (`···` / `⌘\`).
* **Focus & Typewriter Modes**: Zero-reflow Focus Mode (`Off` / `Sentence` / `Paragraph`), current-line highlight band, typewriter anchor with scroll-wheel browse pause, two-stage Home (`⌘←`), and paragraph reordering (`⌥⌘↑` / `⌥⌘↓`).
* **System Appearance & 8 Dual-Mode Writing Themes**: **System**, **Light**, and **Dark** appearances across **Default**, **Warm Paper**, **Studio Gray**, **Monochrome**, **D22**, **Solarized**, **Yosemite**, and **Nord**—each calibrated with both Light and Dark palettes.

### Local-First AI, RAG & Vision OCR
* **Universal Local LLM Support**: Ollama, LM Studio, oMLX, llama.cpp, MLX (`mlx-lm`), Jan, and custom OpenAI-compatible servers.
* **Inline AI & Visual Diff Review (`⌘K`)**: 8 preset actions (`Polish`, `Shorten`, `Expand`, `Fix Grammar`, `Translate`, `Professional`, `Casual`, `Continue`) plus freeform instructions, selection floating pill, unified red-green line diff cards with word deltas, `⏎` accept / `Esc` reject / `⌘R` retry, and automatic deduplicated safety snapshots.
* **AI Chat Panel (`⇧⌘L`)**: Note-bound persistent SwiftData histories, `<think>` streaming foldables, `@Note` / `@Folder` / `@Memo` mentions, and quick toggles for Thinking, Web Search, MCP, Document Context level, and Vision OCR.
* **29 Built-in Tool Calling Tools**: Full library, editor, outline, formatting, snapshot, diff, web search, webpage fetch, export, MCP management, semantic search (`semantic_search_library`), and Vision OCR (`ocr_image_content`) tools.
* **Local RAG (`NaturalLanguage`)**: On-device paragraph-level sentence vector embeddings with in-memory caching and hybrid keyword fusion.
* **Proactive Ghost Text**: Context-aware offline sentence continuation after a typing pause; press `Tab` to accept.
* **MCP Host & Privacy Web Search**: Native `mcp-swift-sdk @ 0.12.1` stdio host plus 7 search engines (**DuckDuckGo**, **SearXNG**, **Brave**, **Tavily**, **Exa**, **Google**, **Bing**).

### Library, System Integration & Publishing
* **Three-Pane Library & Dashboard (`⌘4`)**: SwiftData SQLite storage, folders, tags with counts, document pinning, templates, version snapshots, and a 6-tab Dashboard (**Overview**, **Statistics**, **Outline**, **Links / Backlinks**, **Media**, **Notes**; **Apple Intelligence** tab appears automatically where supported).
* **External Folders Mounting**: Two-way synchronized local Markdown folders via Security-Scoped Bookmarks with atomic disk write-backs.
* **System Integrations**: Menu Bar Quick Entry (`⌥⇧N`), CoreSpotlight indexing with `mdwriter://` deep links, and macOS App Intents / Shortcuts.
* **Publication-Grade Export**: 6 typography styles (**Swiss**, **Academic**, **Manuscript**, **Editorial**, **Business**, **Editor Theme**) with **A4** / **US Letter** paper sizes. Native `WKWebView` paginated vector PDF export with offline LaTeX & Base64 image embedding, plus HTML, RTF/Word, Markdown, Multi-Document Book Mode, and Social Image Cards.
* **Encrypted Backups & Sync**: AES-256-GCM `.mdwbk` full-library encrypted backups (PBKDF2 + Keychain) and Dropbox E2EE sync.

---

## Keyboard Shortcuts

| Action | Shortcut |
| :--- | :--- |
| New Sheet / New Group | `⌘N` / `⇧⌘N` |
| Menu Bar Quick Entry | `⌥⇧N` |
| Floating Quick Open | `⇧⌘O` |
| Inline AI Assistant | `⌘K` |
| AI Chat Panel | `⇧⌘L` |
| Edit Link or Formula at Caret | `⌘E` |
| Show All Markup / Command Popover | `⌘\` |
| Inline Math / Display Math | `⌃⌘M` / `⌃⇧⌘M` |
| Move Paragraph Up / Down | `⌥⌘↑` / `⌥⌘↓` |
| Toggle Library / Dashboard | `⌘1` / `⌘4` |
| Find / Find & Replace | `⌘F` / `⌥⌘F` |
| Keyboard Shortcuts Reference | `⌘/` |

---

## Installation

### Download Prebuilt App
Download the latest **Apple Silicon (`arm64`)** build from [Releases](https://github.com/SteveShi/MDWriter/releases).

> **System Requirement (v4.5+):** Apple Silicon Mac (M1 or later) running macOS 14.0+. For Intel (`x86_64`) Macs, please use v4.0.1.

### Homebrew Cask
```bash
brew tap SteveShi/tap
brew install --cask mdwriter
```

### Build from Source
**Requirements:** Apple Silicon Mac, macOS 14.0+, Xcode 16.0+, [Tuist](https://tuist.io/).

```bash
git clone https://github.com/SteveShi/MDWriter.git
cd MDWriter
tuist generate --no-open
xcodebuild -workspace MDWriter.xcworkspace -scheme MDWriter -configuration Debug -destination 'platform=macOS' build
```

---

## Tech Stack

- **SwiftUI & SwiftData**: Native macOS UI and SQLite persistence (`Swift 6.0` strict concurrency).
- **MDEditorKit (`2.4.1+`)**: TextKit 2 in-place Markdown editing engine with offline CoreGraphics LaTeX math.
- **Apple MLX (`mlx-swift-lm 3.33.0+`) & `swift-transformers (1.1.0+)`**: Isolated out-of-process `MDWriterInferenceService.xpc` offline continuation runtime.
- **Apple NaturalLanguage & Vision**: On-device semantic vector RAG and offline OCR.
- **Apple AppIntents & CoreSpotlight**: System Shortcuts and Spotlight search indexing.
- **mcp-swift-sdk (`0.12.1+`)**: Model Context Protocol host implementation.
- **Sparkle (`2.9.4+`)**: Native in-app auto-updates.

---

## License

MDWriter is released under the **Mozilla Public License 2.0 (MPL-2.0)**.
