# Verba v0.7.1

A native macOS LLM chat client that works with any OpenAI-compatible API. This release adds an **on-demand font downloader**, a **built-in skill library with link import**, and makes the **document renderer actually render images in PDF/PNG** with proper **paper size & orientation**.

## Highlights

### Document renderer: images now render (and paper is respected)
- **Fixed: images were missing in exported PDF** (and in PNG posters). Rendering now uses **`WKWebView.takeSnapshot`** (which paints `<img>`) instead of `createPDF` (which does **not** paint `<img>`), so illustrations, photos and background art all show up.
- **Paper size & orientation from the document**: reads `@page { size: … }` — now supports **A4 / A3 / A5 / Letter / Legal / Tabloid** and **landscape/portrait** (and `WxH` in mm), instead of forcing A4.
- **Paginated books** (a `.page` per sheet) are rendered **one page at a time** and merged, so each illustration lands exactly on its page (no off-page art, no lost pages).
- **Print-friendly**: `@media print` neutralization so printing to PDF from the browser keeps the same page breaks.
- Output remains a **self-contained HTML / PDF / PNG / JPG** (format chosen by the filename extension); layout is entirely model-driven.

### Fonts — built-in tool `fetch_font`
- The model can request a **specific font** (cute/kids body, handwriting, etc.) and the built-in **`fetch_font`** tool downloads it, stores it locally, and inlines it into rendered documents.
- **CDN mirrors with fallback** (fastly / gcore / jsdmirror / jsdelivr) and an expanded built-in name→path map.
- **Cache-first**: checks the local font cache before going online; only asks for confirmation when a download is actually needed (and respects "remember"/policy without double prompts). Falls back to system fonts on failure.
- Settings gained a **Fonts** section to view/clear downloaded fonts.

### Skills — built-in library + import
- **Built-in skills**: **Picture Book / Illustrated Book** (full-bleed art + overlaid text + page numbers + cover/back cover + cute font + A4 landscape/portrait, with `book.css`), plus **Translation**, **Summarize & Notes**, and **Data Analysis** (each with Chinese + English `SKILL.md`).
- **Import from a link**: import a skill from a raw `SKILL.md` URL or a **Git repository** (shallow clone, extracts `SKILL.md`).
- **Workflow agent nodes now truly honor `skillIDs` / `toolIDs`**, and the skill's bundled files are available to the node.

## Downloads

- Apple silicon (M series): `Verba-0.7.1-arm64.dmg`
- Intel: `Verba-0.7.1-intel.dmg`

Both packages are ad-hoc signed and not notarized. If macOS blocks the first launch, **right-click the app → Open**, or run:

```
xattr -dr com.apple.quarantine /Applications/知言.app
```

## Requirements

macOS 13.7 or later (Intel and Apple silicon).
