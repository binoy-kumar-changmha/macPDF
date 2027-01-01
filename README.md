# MacPDF

A fast, lightweight, native macOS PDF reader and annotator for Apple Silicon — clean, simple, watermark-free, and built for 100% cross-viewer compatibility across Preview, iPhone, Android, Chrome, and WhatsApp.

## Features

- **Universal Cross-Viewer PDF Saving**: Built-in pure-Swift PDF sanitizer strips proprietary Apple AnnotationKit wrappers, repairs font stream lengths, normalizes `/DA` strings to `/Helv`, and sets standard print/display flags (`/F 4`) so every Pen stroke, Marker stroke, Highlight, Shape, Arrow, and Text note shows up permanently in Preview, iPhone, Android, and WhatsApp.
- **Export Flattened PDF (For Sharing) (`⌥⇧⌘E`)**: One-click option to bake all annotations directly into page vector content so nothing can ever be stripped or altered by any viewer or messaging app.
- **Automatic Save**: Changes automatically save to disk ~0.8 seconds after editing (plus on app switch, window close, and quit) while preserving full `⌘Z` / `⇧⌘Z` Undo/Redo and showing a subtle `Saving…` / `Saved` indicator in the toolbar.
- **Vivid, Non-Fading Highlights**: Perceptual sRGB opacity calibration with Multiply blending keeps Yellow, Cyan, Pink, Orange, and Green highlights rich and crisp both live and after saving — never washed out, and never covering the black text underneath.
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
| Highlight / Underline / Strikethrough | `⌘1` / `⌘2` / `⌘3` |
| Pen / Marker | `⌘4` / `⌘5` |
| Inline Text Note | `⌘6` |
| Shape (Box / Circle / Curved Arrow) | `⌘7` |
| Eraser (Whole / Partial) | `⌘8` |
| Select Area & Move | `⌘9` |
| Return to Mouse Mode | `Esc` (or press active tool shortcut again) |
| Nudge Selection | `Arrow Keys` (`Shift` + Arrow = 10 pt) |
| Delete Selected Items | `Delete` / `Backspace` |
| Open / Open in New Tab | `⌘O` / `⌘T` |
| Save / Save As / Print | `⌘S` / `⇧⌘S` / `⌘P` |
| Undo / Redo | `⌘Z` / `⇧⌘Z` |
| Zoom In / Out / Fit | `⌘=` / `⌘-` / `⌘0` (or pinch / `⌘`+Scroll) |
| Toggle Sidebar | `⌥⌘S` |
| Page Grid & Extract | `⌥⌘G` |
| Extract Selected Pages… | `⇧⌘E` |
| Export Flattened PDF (For Sharing)… | `⌥⇧⌘E` |

## Download & Install

- Download **`MacPDF.dmg`** from [Releases](https://github.com/binoy-kumar-changmha/macPDF/releases), open it, and drag **MacPDF.app** to **Applications**.
- Or build from source on Apple Silicon:

```bash
./scripts/build_app.sh
./scripts/install.sh
```

To set **MacPDF** as your default PDF reader: select any `.pdf` in Finder → press `⌘I` (**Get Info**) → under **Open with**, select **MacPDF.app** → click **Change All…**.
