# MacPDF

A fast, lightweight, native macOS & Android PDF reader and annotator — clean, simple, watermark-free, and built for 100% cross-viewer compatibility across Preview, iPhone, Android, Chrome, and WhatsApp.

## Direct Download

- **macOS (Apple Silicon — `MacPDF.dmg`)**: [Download `MacPDF.dmg`](https://github.com/binoy-kumar-changmha/macPDF/raw/main/releases/MacPDF.dmg) — open and drag **MacPDF.app** to **Applications**.
- **Android (`MacPDF-Android.apk`)**: [Download `MacPDF-Android.apk`](https://github.com/binoy-kumar-changmha/macPDF/raw/main/releases/MacPDF-Android.apk) — install directly on your phone (compatible with MacPDF's dual-layer editable annotations!).

## What's New in v2.4

- **Android — True OLED Black Background (`#000000`)**: Pure `#000000` black default backdrop across the Home screen and Reader with crisp obsidian surfaces and Golden Gate International Orange accents (Light and Sepia modes remain toggleable).
- **Android — Compact 2-Row Portrait Toolbar + Auto-Rotation Landscape Side Rail**: In portrait, all 10 annotation tools sit cleanly in a compact 2-row grid with zero horizontal scrolling. Rotating to landscape automatically switches the toolbar into a slim vertical side rail with a collapsible options popover, giving the PDF maximum reading height.
- **Android — Faster Rendering & Smoother Drawing**: Added synchronous cached bitmap display on scroll/rotation, adjacent-page background prefetching, isolated canvas recomposition scopes, reused `Path` instances, and thinned ink drag points.
- **Android — Automatic Update Notifications**: Built-in `UpdateChecker` checks [`releases/android-update.json`](https://raw.githubusercontent.com/binoy-kumar-changmha/macPDF/main/releases/android-update.json) on launch (and on demand via the update icon / Reader menu), posts an Android notification on newer releases, and displays an in-app update banner & download dialog. *(Note: Users on pre-v2.4.0 Android builds should install v2.4.0 once manually to enable automatic future notifications.)*
- **macOS — Clean Hover Shortcut Notes & `N` Toolbar Shortcut**: Removed duplicate shortcut chips from hover notes so each control displays one crisp note (e.g., `Pen · Press P`, `Highlight · Press H`, `Eraser · Press R`, `Size Slider · Press [ / ]`, `Hide Toolbar · Press N`). Press **`N`** or **`n`** anytime to smoothly fold/unfold the navbar.
- **macOS — Pixel-Locked Text Tool (0px Shift on Enter)**: Unified the inline text editor, `CrispFreeTextAnnotation`, drag preview, and baked dual-layer vector PDF rendering on one shared TextKit 1 `NSLayoutManager` in unscaled PDF-point coordinates so saved text renders identically to what you typed (`dx = 0.0 px, dy = 0.0 px`).

## What's New in v2.3

- **Single-Key Shortcuts & Hover Shortcut Notes (macOS)**: Press **`H`** (Highlight), **`P`** (Pen), **`S`** (Shape), **`T`** (Text), **`R`** or **`E`** (Remover / Eraser), **`U`** (Underline), **`K`** (Strikethrough), **`M`** (Marker), **`A`** (Select Area), **`[`** / **`]`** (Size Slider down/up), **`B`** (Sidebar), and **`G`** (Page Grid) — pressing the active tool key again returns to Mouse mode. Hovering any toolbar control shows a sleek instant Golden Gate shortcut note badge!
- **Direct GitHub Downloads (macOS + Android)**: Prebuilt `releases/MacPDF.dmg` and `releases/MacPDF-Android.apk` ready for one-click download and install.
- **Refined Bottom-Pointy Papaya Icon**: Removed the inner seed cavity and placed the clean, slightly-pointy tip at the bottom of the 2D bitten papaya icon across both macOS and Android.
- **Outer-Ring-Only Color Palette Swatches**: Removed the inner center dot across all 12 swatches and custom color wheel (both macOS and Android), keeping only the crisp self-harmonized outer ring with a clean gap.
- **Smooth Foldable Toolbar (macOS)**: Hide/show the navbar with a smooth animated transition (`⌥⌘T` or the toolbar chevron pill).
- **Android Companion App (`/android`)**: Full Kotlin + Jetpack Compose Material 3 PDF reader & annotator with lossless dual-layer `/MacPDFOv` + `/MacPDFState` round-trip compatibility with MacPDF for macOS.

## What's New in v2.2

- **Golden Gate macOS UI Theme**: Refreshed light and dark mode chrome with a warm International Orange / Golden Amber palette, frosted glass floating pill toolbar capsules, and a cohesive warm neutral reader canvas.
- **Eaten Papaya App Icon**: New minimalist 2D eaten papaya app icon styled to match the Golden Gate aesthetic.
- **Self-Harmonized Color Panel**: Redesigned circular swatch pills with a matching outer ring and luminance-adaptive center dot (fixing the clashing blue selection ring) plus a sleek circular custom color picker button.
- **Medium Highlight Opacity**: Recalibrated Highlight, Marker, and Shape Highlight Fill opacities to a softer, medium Apple-Preview-like balance while keeping black text crisp via Multiply blending.
- **Pixel-Locked Inline Text Editing**: Inline text editor now shares exact Helvetica font, zero line-fragment padding, and PDF-space insets with `CrispFreeTextAnnotation` and baked vector rendering so notes never shift or resize on Return.
- **10x Faster Page Grid & O(selected) Extraction**: Instant Save panel opening for page extraction, O(selected) `CGPDFDocument`-backed extraction with non-mutating annotation preservation, and parallel Golden Gate thumbnail rendering with fingerprint cache validation in the Page Grid.

## Features

- **Dual-Layer Universal Saving (Visible Everywhere, Still Editable)**: Every normal Save and Autosave bakes all highlights, underlines, strikethroughs, pen strokes, marker strokes, text notes, boxes, circles, and curved arrows directly into each page's vector `/Contents` stream using a non-isolated `/BM /Multiply` Form XObject (`/MacPDFOv`) so they stay 100% visible even in mobile **File Managers** (`draw_annots=False`), WhatsApp, iOS Files, Preview, and Chrome — while storing a tiny reversible `/MacPDFState` layer so reopening the PDF in MacPDF restores every mark as 100% live, editable, movable, resizable, and erasable.
- **Export Flattened PDF (For Sharing) (`⌥⇧⌘E`)**: One-click option to bake all annotations into pure page vector content without any editable `/MacPDFState` metadata for permanent, compact sharing.
- **Automatic Save**: Changes automatically save to disk ~0.8 seconds after editing (plus on app switch, window close, and quit) while preserving full `⌘Z` / `⇧⌘Z` Undo/Redo and showing a subtle `Saving…` / `Saved` indicator in the toolbar.
- **Balanced Medium Highlights**: Perceptual sRGB medium-opacity calibration with Multiply blending keeps Yellow, Cyan, Pink, Orange, and Green highlights clear, pleasant, and crisp both live and after saving — never harsh, never washed out, and never covering the black text underneath.
- **Multi-Tab Reading**: Open multiple PDFs in native macOS tabs (`⌘T` or `+` in the tab bar) with a collapsible thumbnail sidebar (`⌥⌘S`).
- **Page Grid & Extract Pages (`⌥⌘G` / `⇧⌘E`)**: Switch to a zoomable grid overview of all pages (slider, pinch, or `⌘`/`⌥`+Scroll), select pages by clicking, `Shift`-clicking ranges, dragging a marquee box, or `⌘A`, double-click to jump to a page, and extract selected pages into a new watermark-free PDF (preserving all annotations and highlights, with optional new-tab open).
- **Default Mouse Mode**: Always starts in standard Mouse/Select mode. Click any tool to use it; click it again (or press `Esc`) to return to Mouse mode. You can also directly grab, move, resize, or double-click text notes, shapes, and ink strokes right from Mouse mode!
- **Text & Image-Slide Markup**: Highlight (`⌘1`), Underline (`⌘2`), and Strikethrough (`⌘3`) selected text in any color — including scanned PDFs and image-based slides via built-in macOS Vision OCR.
- **Freehand Marking**: Smooth vector **Pen** (`⌘4`, 1–30 pt) and Multiply-blended **Marker** (`⌘5`, 4–40 pt) with 12 color swatches plus a custom color picker.
- **Inline Text Notes (`⌘6`)**: Click anywhere on a page to open a transparent inline text box right at that spot — type and press `Return` to attach (`Shift+Return` for a newline). Drag to move smoothly at 120 FPS or click to edit.
- **Independent Per-Shape Palettes (`⌘7`)**:
  - **Box**, **Circle**, and **Curved Arrow** each remember their own persistent color, stroke width, and Highlight Fill setting independently (defaults: Yellow Box, Pink Circle, Orange Arrow).
  - **Box & Circle**: Drag to draw, grab any of the 8 handles to resize (hold `Shift` to lock aspect ratio), and toggle **Highlight Fill** (`drop`) for Multiply-blended background tinting.
  - **Curved Arrow**: Click and drag along any path — it automatically smooths your curve and attaches a crisp arrowhead on release.
- **Select Area & Move (`⌘9`)**: Drag a marquee box over any group of Pen strokes, Marker strokes, Text notes, Boxes, Circles, or Arrows, then drag them together smoothly, nudge with Arrow keys (`Shift` = 10 pt), or press `Delete` to remove them with single-step Undo/Redo.
- **Two Eraser Modes (`⌘8`)**:
  - **Whole**: Touch any highlight, shape, stroke, or note and it vanishes immediately.
  - **Partial**: Rub away specific sections of Pen or Marker strokes cleanly.
- **Universal Zoom**: Trackpad pinch-to-zoom, smart zoom, `⌘`/`⌥` + Scroll, or `⌘=` / `⌘-` / `⌘0` works while any tool is active.

## Keyboard Shortcuts

| Action | Shortcut |
| --- | --- |
| Highlight / Underline / Strikethrough | `H` / `U` / `K` |
| Pen / Marker | `P` / `M` |
| Inline Text Note | `T` |
| Shape (Box / Circle / Curved Arrow) | `S` |
| Eraser / Remover (Whole / Partial) | `R` (also accepts `E`) |
| Select Area & Move | `A` |
| Size Slider Down / Up | `[` / `]` (`Shift` = larger step) |
| Toggle Toolbar (Foldable Navbar) | `N` / `n` |
| Return to Mouse Mode | `Esc` (or press active tool shortcut again) |
| Nudge Selection | `Arrow Keys` (`Shift` + Arrow = 10 pt) |
| Delete Selected Items | `Delete` / `Backspace` |
| Open / Open in New Tab | `⌘O` / `⌘T` |
| Save / Save As / Print | `⌘S` / `⇧⌘S` / `⌘P` |
| Undo / Redo | `⌘Z` / `⇧⌘Z` |
| Zoom In / Out / Fit | `⌘=` / `⌘-` / `⌘0` (or pinch / `⌘`+Scroll) |
| Toggle Sidebar | `B` |
| Page Grid & Extract | `G` |
| Extract Selected Pages… | `⇧⌘E` |
| Export Flattened PDF (For Sharing)… | `⌥⇧⌘E` |

## Download & Install

- **Direct macOS download**: [`releases/MacPDF.dmg`](https://github.com/binoy-kumar-changmha/macPDF/raw/main/releases/MacPDF.dmg) — open it and drag **MacPDF.app** to **Applications**.
- **Direct Android download**: [`releases/MacPDF-Android.apk`](https://github.com/binoy-kumar-changmha/macPDF/raw/main/releases/MacPDF-Android.apk) — install directly on your Android phone.
- Or build from source on Apple Silicon:

```bash
./scripts/build_app.sh
./scripts/install.sh
```

To set **MacPDF** as your default PDF reader: select any `.pdf` in Finder → press `⌘I` (**Get Info**) → under **Open with**, select **MacPDF.app** → click **Change All…**.
