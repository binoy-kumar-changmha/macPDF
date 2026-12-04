# MacPDF

A lightweight, fast, native macOS PDF reader and annotator for Apple Silicon — clean, simple, and watermark-free.

## Features

- **Multi-Tab Reading**: Open multiple PDFs in native macOS tabs (`⌘T` or `+` in the tab bar) with a collapsible thumbnail sidebar (`⌥⌘S`).
- **Page Grid & Extract Pages (`⌥⌘G` / `⇧⌘E`)**: Switch to a zoomable grid overview of all pages (slider, pinch, or `⌘`/`⌥`+Scroll), select pages by clicking, `Shift`-clicking ranges, dragging a marquee box, or `⌘A`, double-click to jump to a page, and extract selected pages into a new watermark-free PDF (preserving all annotations and highlights, with optional new-tab open).
- **Default Mouse Mode**: Always starts in standard Mouse/Select mode. Click any tool to use it; click it again (or press `Esc`) to return to Mouse mode.
- **Text & Image-Slide Markup**: Highlight (`⌘1`), Underline (`⌘2`), and Strikethrough (`⌘3`) selected text in any color — including scanned PDFs and image-based slides via built-in macOS Vision OCR, keeping text crisp underneath without covering it.
- **Freehand Marking**: Smooth vector **Pen** (`⌘4`, 1–30 pt) and Multiply-blended **Marker** (`⌘5`, 4–40 pt) with 12 color swatches plus a custom color picker.
- **Inline Text Notes (`⌘6`)**: Click anywhere on a page to open a transparent inline text box right at that spot — type and press `Return` to attach (`Shift+Return` for a newline). Click any note to edit or drag to move it.
- **Shapes (`⌘7`)**:
  - **Box & Circle**: Drag to draw, click and drag any of the 8 handles to resize width/height anytime (hold `Shift` to lock aspect ratio). **Highlight Fill** (`drop` toggle) uses Multiply blending so the shape tints the background without covering the text inside.
  - **Curved Arrow**: Click and drag along any path — it automatically smooths your curve and attaches a crisp arrowhead on release.
- **Two Eraser Modes (`⌘8`)**:
  - **Whole**: Touch any highlight, shape, stroke, or note and it vanishes immediately.
  - **Partial**: Rub away specific sections of Pen or Marker strokes cleanly.
- **Universal Zoom**: Trackpad pinch-to-zoom, smart zoom, `⌘`/`⌥` + Scroll, or `⌘=` / `⌘-` / `⌘0` works while any tool is active.
- **Clean Save & Undo**: Full `⌘Z` / `⇧⌘Z` Undo/Redo, encrypted PDF password prompt, print support (`⌘P`), and `⌘S` / `⇧⌘S` saving with zero watermarks.

## Keyboard Shortcuts

| Action | Shortcut |
| --- | --- |
| Highlight / Underline / Strikethrough | `⌘1` / `⌘2` / `⌘3` |
| Pen / Marker | `⌘4` / `⌘5` |
| Inline Text Note | `⌘6` |
| Shape (Box / Circle / Curved Arrow) | `⌘7` |
| Eraser (Whole / Partial) | `⌘8` |
| Return to Mouse Mode | `Esc` (or press active tool shortcut again) |
| Delete Selected Shape | `Delete` / `Backspace` |
| Open / Open in New Tab | `⌘O` / `⌘T` |
| Save / Save As / Print | `⌘S` / `⇧⌘S` / `⌘P` |
| Undo / Redo | `⌘Z` / `⇧⌘Z` |
| Zoom In / Out / Fit | `⌘=` / `⌘-` / `⌘0` (or pinch / `⌘`+Scroll) |
| Toggle Sidebar | `⌥⌘S` |
| Page Grid & Extract | `⌥⌘G` |
| Extract Selected Pages… | `⇧⌘E` |

## Download & Install

- Download **`MacPDF.dmg`** from [Releases](https://github.com/binoy-kumar-changmha/macPDF/releases), open it, and drag **MacPDF.app** to **Applications**.
- Or build from source on Apple Silicon:

```bash
./scripts/build_app.sh
./scripts/install.sh
```

To set **MacPDF** as your default PDF reader: select any `.pdf` in Finder → press `⌘I` (**Get Info**) → under **Open with**, select **MacPDF.app** → click **Change All…**.
