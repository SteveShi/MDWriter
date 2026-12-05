---
version: alpha
name: MDWriter Design System
description: Editorial warm-paper design system for the MDWriter macOS native Markdown writing app, its decoupled export typography styles, and its bilingual landing website.
colors:
  primary: "#2A4866"
  secondary: "#B86E3D"
  tertiary: "#D8A47A"
  neutral: "#F4EFE3"
  surface: "#FBF7EC"
  surface-warm: "#EEE7D6"
  on-surface: "#1F1B16"
  muted: "#6B6357"
  dark-console: "#191612"
  dark-on-surface: "#E7DECC"
  error: "#D32F2F"
typography:
  headline-display:
    fontFamily: "Source Serif 4, Noto Serif SC, Songti SC, Georgia, serif"
    fontSize: 46px
    fontWeight: 600
    lineHeight: 1.18
    letterSpacing: -0.01em
  headline-lg:
    fontFamily: "Source Serif 4, Noto Serif SC, Songti SC, Georgia, serif"
    fontSize: 40px
    fontWeight: 600
    lineHeight: 1.18
  headline-md:
    fontFamily: "Source Serif 4, Noto Serif SC, Songti SC, Georgia, serif"
    fontSize: 38px
    fontWeight: 600
    lineHeight: 1.2
  headline-sm:
    fontFamily: "Source Serif 4, Noto Serif SC, Songti SC, Georgia, serif"
    fontSize: 20px
    fontWeight: 600
    lineHeight: 1.35
  body-lg:
    fontFamily: "Source Serif 4, Noto Serif SC, Songti SC, Georgia, serif"
    fontSize: 18px
    fontWeight: 400
    lineHeight: 1.65
  body-md:
    fontFamily: "Source Serif 4, Noto Serif SC, Songti SC, Georgia, serif"
    fontSize: 17px
    fontWeight: 400
    lineHeight: 1.65
    fontFeature: "\"kern\", \"liga\", \"calt\""
  body-sm:
    fontFamily: "Source Serif 4, Noto Serif SC, Songti SC, Georgia, serif"
    fontSize: 15px
    fontWeight: 400
    lineHeight: 1.65
  label-lg:
    fontFamily: "Source Serif 4, Noto Serif SC, serif"
    fontSize: 15px
    fontWeight: 600
    lineHeight: 1.4
  label-md:
    fontFamily: "Source Serif 4, Noto Serif SC, serif"
    fontSize: 13px
    fontWeight: 500
    lineHeight: 1.4
  label-sm:
    fontFamily: "Source Serif 4, Noto Serif SC, serif"
    fontSize: 12px
    fontWeight: 600
    lineHeight: 1.3
    letterSpacing: 0.12em
  mono-body:
    fontFamily: "JetBrains Mono, SF Mono, Menlo, monospace"
    fontSize: 12px
    fontWeight: 400
    lineHeight: 1.6
  mono-badge:
    fontFamily: "JetBrains Mono, SF Mono, Menlo, monospace"
    fontSize: 11px
    fontWeight: 500
    lineHeight: 1.2
spacing:
  xs: 4px
  sm: 8px
  md: 14px
  lg: 20px
  xl: 28px
  gutter: 24px
  container-padding: 32px
  hero-gap: 56px
  section-y: 88px
  container-max: 1180px
rounded:
  none: 0px
  xs: 3px
  sm: 4px
  md: 6px
  lg: 8px
  full: 9999px
components:
  button-primary:
    backgroundColor: "{colors.on-surface}"
    textColor: "{colors.neutral}"
    typography: "{typography.label-lg}"
    rounded: "{rounded.md}"
    padding: 13px
  button-primary-hover:
    backgroundColor: "#000000"
    textColor: "{colors.neutral}"
  button-ghost:
    backgroundColor: "{colors.neutral}"
    textColor: "{colors.on-surface}"
    typography: "{typography.label-lg}"
    rounded: "{rounded.md}"
    padding: 13px
  feature-card:
    backgroundColor: "{colors.surface}"
    textColor: "{colors.on-surface}"
    rounded: "{rounded.lg}"
    padding: "{spacing.xl}"
  install-band:
    backgroundColor: "{colors.surface-warm}"
    textColor: "{colors.on-surface}"
    padding: "{spacing.section-y}"
  console-card:
    backgroundColor: "{colors.dark-console}"
    textColor: "{colors.dark-on-surface}"
    typography: "{typography.mono-body}"
    rounded: "{rounded.lg}"
    padding: "{spacing.lg}"
  version-badge:
    backgroundColor: "{colors.primary}"
    textColor: "#FFFFFF"
    typography: "{typography.mono-badge}"
    rounded: "{rounded.xs}"
    padding: 4px
  tag-chip:
    backgroundColor: "{colors.surface-warm}"
    textColor: "{colors.muted}"
    typography: "{typography.label-sm}"
    rounded: "{rounded.sm}"
    padding: 4px
---

# MDWriter Design System

## Overview

MDWriter is a focused, native macOS Markdown writing studio built with SwiftUI and SwiftData, paired with a bilingual editorial landing page (`website/index.html`). The brand evokes a **quiet professional writing desk** — book-grade serif typography, warm paper surfaces, restrained ink hierarchy, and zero decorative clutter.

The product separates two complementary visual planes:

- **Native macOS Application (`MDWriter/App/AppTheme.swift`, `MDWriter/Features/Export/ExportStyle.swift`)**: Native macOS first, honoring system light/dark/automatic appearances, crisp paper writing surfaces (`#FFFFFF` / `#1E1E1E`), translucent AppKit/SwiftUI materials (`.thinMaterial`, `.regularMaterial`, `.ultraThinMaterial`), and decoupled publication export styles (`Swiss`, `Academic`, `Manuscript`, `Editorial`, `Business`, `Editor Theme`).
- **Editorial Marketing Website (`website/index.html`)**: Warm archival paper palette (`#F4EFE3`) with deep ink (`#1F1B16`), ink-blue (`#2A4866`) and copper (`#B86E3D`) accents, punctuated by a dark ink AI & MCP showcase band (`#1F1B16` / `#191612`).

## Colors

### Editorial Web Palette (`website/index.html`)

- **Neutral (`#F4EFE3`) & Surface Warm (`#EEE7D6`)**: Archival cream paper page canvas and secondary warm band (Install section).
- **Surface (`#FBF7EC`)**: Elevated ivory cards framed by hairline **Rule (`#D9D1BD`)** and **Rule Soft (`#E5DEC9`)** borders.
- **On-Surface (`#1F1B16`) & On-Surface Soft (`#3A332B`)**: Warm espresso-charcoal ink for headings, body copy, and primary CTA buttons, avoiding sterile pure `#000000` for body text.
- **Muted (`#6B6357`) & Muted Subtle (`#908674`)**: Warm taupe grays for navigation links, metadata, tags, and footer colophons.
- **Primary (`#2A4866`)**: Slate ink-blue for eyebrows, italicized editorial emphasis, version badges, and install links.
- **Secondary (`#B86E3D`) & Tertiary (`#D8A47A`)**: Burnished copper/ochre accents used for dark-section italic emphasis, active console tabs, CLI flags, and terminal left-border highlights, paired with **Terminal Accent (`#5BE0CE`)** for status output.

### Native App & Editor Themes (`AppTheme.swift` & Theme Showcase)

- **System Light / Dark Chrome**: Paper surface `#FFFFFF` (light) / `#1E1E1E` (dark); secondary sidebar surface `#F5F5F7` (`0.961, 0.961, 0.969`) / `#252527` (`0.145, 0.145, 0.153`); native accent `#0088FF` (light) / `#0091FF` (dark) or `.accentColor` in System mode.
- **Built-in Editor Color Schemes**: Pure (`#FBF7EC` / `#1F1B16`), Paper (`#F2EDDD` / `#2B2620`), Solarized (`#FDF6E3` / `#586E75`), GitHub (`#FFFFFF` / `#24292F`), Dracula (`#282A36` / `#F8F8F2`), Nord (`#2E3440` / `#ECEFF4`), Monokai (`#272822` / `#F8F8F2`), Night Owl (`#011627` / `#D6DEEB`).

## Typography

Readability is the first principle, with intentional pairing for bilingual English and Simplified Chinese prose:

- **Editorial Serif (English default)**: `Source Serif 4` (optical sizes `8..60`, weights `300`–`700`) with OpenType kerning, ligatures, and contextual alternates (`"kern", "liga", "calt"`). Hero titles sit at `46px` (`line-height: 1.18`, `-0.01em`), section titles at `38px`–`40px`, and body prose at `17.5px` (`line-height: 1.65`). Italic `<em>` inside headings drops to weight `400` tinted with Primary (`#2A4866`) or Tertiary (`#D8A47A`).
- **CJK Editorial Serif (`body.lang-zh`)**: Promotes `Noto Serif SC` ahead of `Source Serif 4` and `Songti SC` for balanced Chinese stroke weight and calm long-form reading rhythm.
- **Technical Monospace**: `JetBrains Mono` falling back to `SF Mono` and `Menlo` (`12px`, `line-height: 1.6`) for version badges, terminal install snippets, and MCP console previews.
- **Decoupled Export Typography (`ExportStyle.swift`)**: Writing themes are decoupled from export presets (`Swiss` geometric sans, `Academic` formal serif, `Manuscript` double-spaced draft, `Editorial` warm magazine serif, `Business` structured report) supporting A4 (`595.28 x 841.89 pt`) and US Letter (`612 x 792 pt`).

## Layout

- **Native App**: Three-column macOS workspace (Library sidebar → Note list → Markdown editor/preview), adhering to native macOS spacing, keyboard navigation, and restrained inspector panels without decorative chrome.
- **Marketing Website**: Centered `1180px` max-width container with `32px` horizontal padding and `88px`–`96px` vertical section cadence.
  - Hero split grid: `1fr : 1.15fr` (`56px` gap); collapses to single column below `1024px`.
  - Feature cards: 3-column grid (`24px` gap) → 2 columns at `<=1024px` → 1 column at `<=600px`.
  - Theme swatches: 4-column grid (`16px` gap) → 2 columns below `1024px`.
  - Install methods: 3-column grid (`20px` gap) → 1 column below `1024px`.

## Elevation & Depth

Depth is communicated through **tonal paper layering and hairline rules** rather than heavy drop shadows:

- **Website**: Primary separation relies on subtle background shifts (`#F4EFE3` canvas → `#EEE7D6` warm bands → `#FBF7EC` cards → `#1F1B16` dark showcase) bounded by `1px solid #D9D1BD` borders. Only the high-resolution Hero app screenshot carries a restrained grounding shadow (`0 16px 40px -16px rgba(31, 27, 22, 0.22)`).
- **Native App**: Uses native macOS window vibrancy via `AppTheme.material` (`.thinMaterial` in light, `.ultraThinMaterial` in dark, `.regularMaterial` in system mode) to separate sidebars and floating bars from the solid paper editor canvas.

## Shapes

Restrained, bookish precision with tight corner radii across the entire system:

- `3px` (`xs`) for compact monospace version badges (`.brand-ver`).
- `4px` (`sm`) for inline feature tags and console tab pills.
- `5px`–`6px` (`md`) for buttons (`.btn`), language toggles, and dark code/install command blocks.
- `8px` (`lg`) for all cards (`.feature-card`, `.console-card`, `.theme`, `.install-card`) and hero screenshot frames.

## Components

- **Buttons (`.btn`)**: `13px 22px` padding, `6px` radius, `15.5px` serif Semi-Bold (`600`).
  - *Primary (`.btn-primary`)*: Deep ink (`#1F1B16`) fill with warm paper (`#F4EFE3`) text, deepening to `#000000` on hover.
  - *Ghost (`.btn-ghost`)*: Transparent fill, `1px solid #D9D1BD` border, darkening border to `#3A332B` with subtle `rgba(31,27,22,0.04)` hover tint.
- **Feature & Install Cards**: `#FBF7EC` card fill, `1px solid #D9D1BD` border, `8px` radius, `28px` padding, flex column layout pinning metadata tags or install links to the bottom edge.
- **Dark AI / MCP Console Card**: `#191612` interior panel, `1px solid rgba(216,164,122,0.2)` border, interactive tab switcher highlighting the active tab in `#D8A47A`, and recessed `rgba(0,0,0,0.4)` log box with `3px` `#D8A47A` left accent bar.
- **Language Toggle**: Compact `5px 11px` bordered button (`1px solid #D9D1BD`, `5px` radius) switching `.lang-zh` / `.lang-en` cleanly with `.current` ink emphasis.

## Do's and Don'ts

- **Do** keep native macOS views aligned with standard SwiftUI/AppKit controls, keyboard shortcuts, and `AppTheme` semantic properties before inventing custom widgets.
- **Do** preserve the warm paper (`#F4EFE3` / `#FBF7EC`) and deep ink (`#1F1B16`) editorial palette on the website and ensure both English (`Source Serif 4`) and Chinese (`Noto Serif SC`) views remain balanced.
- **Do** keep editor writing color schemes decoupled from publication export styles (`ExportStyle.swift`).
- **Don't** introduce neon gradients, glassmorphic blur cards, or large `24px+` rounded pills onto MDWriter's editorial surfaces.
- **Don't** hardcode user-visible strings in Swift views; always register them in `MDWriter/Resources/Localizable.xcstrings`.
- **Don't** mix unrelated sans-serif body fonts into the website's serif editorial narrative except for technical monospace (`JetBrains Mono`) snippets and badges.
