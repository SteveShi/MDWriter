---
id: ulysses-mac-42-reverse-engineering
title: "UlyssesMac 42.2 Static Reverse Engineering & Architecture Reference"
category: reference
status: active
tags: [ulysses, reverse-engineering, architecture, editor, markup-bar, rea]
created: "2026-11-22T21:34:11"
updated: "2026-11-22T21:34:12"
---

<!-- compiled_truth -->
# UlyssesMac 42.2 Static Reverse Engineering & Architecture Reference

## Target Profile & Provenance
- **Bundle ID / Version**: `com.ulyssesapp.mac`, version `42.2` (Build `84543`), `LSMinimumSystemVersion: 15.4`, built with `macosx27.2` SDK (`DTXcode: 2720`).
- **Binary Format**: Universal Binary (`x86_64` + `arm64`).
- **System Integration**: URL schemes `ulysses://`, `ulys://`, `ulyz://`; iCloud container `X5AZV975AG.com.soulmen.ulysses3`; App Group `X5AZV975AG.com.soulmen.shared`; extensions `Quick Look Extension Mac.appex`, `Share Extension Mac.appex`, `Library/Spotlight/Ulysses.mdimporter` (`XPCServices` empty).
- **Analysis Coverage**: Static inspection via REA (`inspect_plist`, `inspect_macho`, `inspect_signature`, `inspect_desktop_application`, `inspect_with_objdump`) plus `ipsw macho info --objc` and unencrypted bundle resources (no function-body decompilation).
- **Security Note on Inspected Copy**: The local `/Users/steve/Downloads/UlyssesMac.app` copy was third-party re-signed (`https://macked.app`, `team_identifier: null`, `app-sandbox: false`, `hardened_runtime: false`) with an injected `Frameworks/macked.app.dylib`. Kept strictly for static architectural study; never run against user data.

## Modular Architecture
Ulysses follows a **thin AppKit/SwiftUI host + monolithic cross-platform core + dedicated sub-engines** pattern, incrementally migrating from Objective-C/ObjC++ to Swift/SwiftUI (parallel to [[mdeditorkit-separation]]):

| Module | Size (Universal) | Stack | Responsibility |
| :--- | :---: | :--- | :--- |
| `UlyssesMac` | ~12.4 MB | AppKit (`MainMenu.nib`) + SwiftUI + AppIntents | Host shell, menus, AppShortcuts/EntityQuery, modern settings/onboarding (`276` Swift type descriptors) |
| `UlyssesCoreMac.framework` | 27.01 MB | ObjC/ObjC++ (`857` exported ObjC classes) + Swift (`4,099` Swift exports) | Text engine, markup parser, themes, storage/sync, search index, text checker, export/publishing |
| `UlyssesUI.framework` | 780 KB | Pure Swift + SwiftUI + Combine | 19 shared UI components (`LinkCompletionCell`, `LinkReferenceView`, `CoachCardView`, `BottomSheet`, `ScreenRouter`, etc.) |
| `RTFKit.framework` | 1.65 MB | ObjC/C++ (`140` classes) + CoreText/CoreGraphics | Custom native pagination & document writer (multi-column PDF, OOXML DOCX, RTF) |
| `SyntaxKit.framework` | 367 KB | ObjC (`22` classes) | TextMate `.tmLanguage` tokenizer/highlighter with 59 bundled languages (including `ulss`) |
| `MathKit.framework` | 296 KB | Pure Swift + WebKit/JSC/PDFKit | Offscreen KaTeX LaTeX typesetting to baseline-aligned vector PDF |
| Supporting Frameworks | — | `CustomerLifecycle`, `ZipZap`, `KissXML`, `SAMKeychain`, `Sentry`, embedded `ShortcutRecorder` (`SR*`) | Lifecycle UI, ZIP/XML I/O, Keychain, telemetry, shortcut recorder |

## Core Editor Engine (TextKit 1 — Four-Layer Design)
Ulysses 42.2 remains **100% on TextKit 1** (`NSLayoutManager`, `NSTextStorage`, `NSTextContainer`, `NSTextView`, zero references to `NSTextLayoutManager`/`NSTextContentStorage`):

1. **Semantic Chunked Document Model**: `ULChunkString` (C++ backed) -> `ULString`/`ULMutableString` -> `ULParagraph`, `ULTextElement`, `ULTextAtom`, `ULTextTag`, `ULDefinition`. Source of truth is a semantic tree rather than plain text re-scanned with global regexes; `ULTextParser` performs incremental paragraph/element reparsing with `reusingTextElements:`.
2. **TextKit Projection Cache (`ULTextStorage`)**: Projects `ULString` into styled attributed text (`updateCacheInRange:withRange:inString:`), maps rich entities to `ULBlockObjectAttachment`/`ULTextElementAttachment`, and delegates code block runs to `SyntaxKit`.
3. **Custom Layout & Zero-Reflow Rendering (`ULLayoutManager`)**:
   - **Outdent Tags**: `ULLayoutManager(Typesetting)` (`setOutdentTags:`, `updateInsetsAndTagLocationsForParagraphAtIndex:`) pushes heading `#` markers outside the left body margin.
   - **Layered Drawing**: Custom background, pill bezels (`ULTextElementDrawingStrategy`), block object views (`ULBlockObjectEditor`, `ULTableView`), and invisible characters (`MacInvisibleCharacters`).
   - **Zero-Reflow Focus/Highlight**: `ULFocusModeRenderingModifier`, `ULHighlightRenderingModifier`, and `ULDesaturatedTextRenderingModifier` override glyph colors at draw time (`fadedCharacterRange`) without mutating `NSTextStorage` attributes or triggering layout invalidation.
4. **Decoupled Editing Semantics & Typewriter Container**:
   - `ULTextActor` (`244` methods) centralizes smart pair auto-matching/overtype (`processAutomaticMatchingTagsExcept:`), list continuation & auto-renumbering (`autoupdateItemizedGroupingsStartingFromIndex:`), paragraph reordering (`moveParagraphInDirection:`), smart Home (`performMoveToBeginningOfLineWithProposedLocation:`), and block-object caret traversal.
   - `ULSheetContainerView(TypewriterMode)` owns fixed scroll fraction (`fixedPositionFractionForMode:`), selection highlight band (`layoutSelectionHighlightIfNeeded`), and scroll-wheel arbitration.

## Quick Action Bar / Markup Bar Architecture
Relevant classes: `ULQuickActionBarController`, `ULQuickActionBarBackgroundView`, `ULEditorActionResponder` (on `NSResponder`), `ULEditorActionConfiguration`, `ULEditorActionItem`, `ULEditorActionWindow`, `ULSheetScrollViewElement`.

- **Responder-Chain Driven**: Active editor views (`ULTextView`, `ULTableView` with cell/row/column configs, revision mode) expose a unified `ULEditorActionConfiguration` via `NSResponder.editorActionResponder`. `ULQuickActionBarController` binds to `firstResponder` changes.
- **4-Tier Action Structure**: `quickItems` (bar slots, capped by `_ULTextViewMaximumQuickActionCount`, with `useShortTitle(forItem:amongItems:)`), `moreQuickItems`, `primaryItems` (popover top tier), and `secondaryItems` (collapsed behind `MoreItem` until expanded).
- **Searchable Keyboard-First Command Popover (`ULEditorActionWindow`)**: Clicking `···` opens a filterable table with `filterField`, match highlighting (`highlightedText`), arrow-key navigation, and direct shortcut passthrough (`shortcutMatchesWithEvent:`).
- **Non-Intrusive Polish**:
  - Width aligned to body column (`_textWidthConstraint`).
  - `ULQuickActionBarBackgroundView` swallows mouse clicks and overrides `cursorUpdate:` to prevent I-Beam flicker or focus loss.
  - Conforms to `ULSheetScrollViewElement` to sync theme background color (`scrollViewChangedBackgroundColor:`) and auto-hide when search/overlays appear (`hiddenByOverlay`).
  - Debounced show/hide animation (`scheduleBarVisible:delay:animated:`) + `NSVisualEffectView` blending.

## Other Notable Subsystems
- **Data-Driven Markup & Themes**: `Resources/Markups/*.xml` (`markdownxl.xml`, `markdown.xml`, `minimark.xml`, `textiled.xml`) decouple semantic `ULDefinition` IDs from syntax delimiters, enabling lossless/loss-reported format conversion. `Themes/*._ultheme/Theme.xml` uses light/dark palettes + index/luminance-offset encoding + font scale tiers (`4XL`/`XL`/`M`).
- **MathKit Pipeline**: Offscreen `WKWebView` loads bundled KaTeX + fonts; JS unions leaf `span`/`svg` bounding rects under `.katex-html` and appends a temporary `vertical-align: baseline` `<img>` at `1px` and `1ex` to measure exact `baseline` offset and `xHeight`; `HTMLToPDFRenderer` renders vector PDF for inline/block attachments (`RKDOCXOMMLWriter` outputs native Word OMML on DOCX export).
- **Publishing Engine (`RTFKit` + `.ulss`)**: Custom CSS/Sass-like `.ulss` stylesheet DSL parsed via `ULExportStyleSheetParser.peg` (variables, mixins, node relations, `syntax-*` selectors) driving CoreText/CoreGraphics multi-column pagination, orphan/widow control, TOC page numbers, and OOXML/ePub/11 publishing targets (WordPress REST+XML-RPC, Ghost, Medium, Microblog, Basecamp, Substack).
- **Storage, Sync & Indexing**: `ULStorage` abstracts native `.ulysses` XML packages (`ULNativeSheetSerializer`) and external folders (`ULDirectoryMappingStorage`/`ULFileReferenceStorage`); dual-track sync via `NSFileCoordinator`/`ULUbiquitousStore` (with shadow copies + property-level `ULMergableStore`) + `ULCloudRecordStore` (CloudKit); tiered hourly/daily/weekly `ULBackupStore`; semantic inverted index (`ULSearchIndex`/`ULStringIndex`) powering smart filters, incoming links (`ULIndexedLink`/`ULIncomingLinkItem`), and outline (`ULTextStructureObserver`); LanguageTool integration (`ULTextChecker`).

## Concrete Implications for MDWriter & MDEditorKit
### Immediate Markup Bar Refactor (`MDWriter/Features/Editor/UlyssesMarkupBar.swift`)
1. **Eliminate full-document reconstruction on every caret move**: `MDEditorView.notifySelectionChange` currently calls `reconstructMarkdown(from:)` on every selection change and `UlyssesMarkupBar` rescans `0..<location` for ```` ``` ````. Move cursor-context classification into `MDEditorKit` and emit a lightweight `EditorCursorContext` value type.
2. **Unify action execution across bar, popover, and menus**: Fix the divergence where bar buttons call `controller.applyBlockPrefix(...)` while `MarkupPopover` calls `controller.insertMarkup(...)`.
3. **Upgrade `···` popover**: Add live filter field, keyboard navigation, and primary/secondary disclosure; remove unused legacy `MDWriter/Features/Editor/UlyssesBottomToolbar.swift`.
4. **Visual & overlay hygiene**: Align bar width to editor text column, auto-hide when `UlyssesSearchBar` or `InlineAICommandBar` is open, add 50–80ms selection debounce, and isolate cursor/clicks on empty bar areas.

### High-ROI Editor & App Roadmap Items
1. **Editing semantics actor (`MDEditorKit`)**: Smart pair auto-closing/overtype, automatic list continuation & ordered-list renumbering, `⌥⌘↑/↓` paragraph move, and smart two-stage `⌘←` line-start jump.
2. **Outdent tags + zero-reflow Focus Mode**: Outdent `#`/`>`/`-` via `NSParagraphStyle`; implement sentence/paragraph dimming using TextKit 2's native `NSTextLayoutManager.setRenderingAttributes(_:for:)` (zero layout reflow).
3. **Enhanced Typewriter Mode**: Configurable top/middle/bottom anchor, subtle active-line highlight band, and scroll-wheel temporary browsing that resumes anchoring on next keystroke.
4. **Inline Entity Popover**: Compact link/image editing popover anchored at caret while keeping raw Markdown source intact.
5. **Cross-note Link Autocomplete & Backlinks**: Extend `DashboardLinksTab` with incoming links and in-editor `[[` / `[` link completion.
6. **Future LaTeX Math**: Reuse `MathKit`'s single offscreen KaTeX -> baseline/xHeight probe -> cached vector PDF attachment design.

### Explicitly Rejected (Do Not Copy)
- **Do not build a custom CoreText/PEG publishing engine like `RTFKit`/`.ulss`**: Too high maintenance cost; leverage HTML/CSS Paged Media or Typst for high-fidelity PDF export.
- **Do not adopt proprietary `.ulysses` XML packages**: Keeping open plain Markdown (+ optional external folder mounting) is a core competitive advantage for Git/Obsidian/AI workflows.


## Timeline

- time: 2026-11-22T21:34:11
  kind: decision
  summary: "UlyssesMac 42.2 Static Reverse Engineering & Architecture Reference"
  source: "REA static analysis of /Users/steve/Downloads/UlyssesMac.app (v42.2 build 84543)"
  affects: [ulysses-mac-42-reverse-engineering]

- time: 2026-11-22T21:34:12
  kind: decision
  summary: Recorded full REA static reverse-engineering findings of UlyssesMac 42.2 and concrete adoption recommendations for MDWriter and MDEditorKit
  source: "REA static analysis (inspect_plist, inspect_macho, inspect_signature, inspect_desktop_application, inspect_with_objdump, ipsw macho info)"
  affects: [ulysses-mac-42-reverse-engineering]
