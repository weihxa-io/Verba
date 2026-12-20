# Verba v0.7.0

A native macOS LLM chat client that works with any OpenAI-compatible API. This release adds **image generation**, a **model-driven document renderer**, and a **Plan / Work mode** for workspace chats, plus workflow run-view fixes.

## Highlights

### Image generation (multimodal)
- **Model config**: mark chat models as **multimodal**; add image models with a configurable default size; set a global **default image model**.
- **Built-in tool `generate_image`**: the chat model refines the prompt and generates images on demand (exposed only when a default image model is set). Supports `count` (1–8), `prompts[]`, `aspect` (`1:1 / 3:2 / 2:3 / 4:3 / 3:4 / 16:9 / 9:16`), `size`, and `save`.
- **Concurrent generation**: multiple images per call run in parallel (configurable cap, default 3); multiple `generate_image` calls in one turn also run concurrently.
- **Inline & viewer**: images show as a grid in the chat; click to open a **separate viewer window** (carousel / zoom). **Save** via the viewer button, right-click, or `save=true`.
- **Context**: images are sent to the model only as a `[图片]` placeholder (never re-uploaded); a plain-text filename list lets the model reuse them without regenerating.
- The old separate "image conversation" type was removed — everything happens in the normal chat.

### Document renderer `compose_document`
- The **model writes the HTML**; the tool inlines referenced images as base64 and outputs a **self-contained HTML / PDF / PNG / JPG** (format chosen by `filename` extension).
- **PDF is rendered via WebKit** and paginated at **A4** using content-aware page breaks (images/text are not cut); a single-page fast path keeps posters intact.
- No built-in templates — layout is entirely model-driven.

### Workspace: Plan / Work mode
- For chats with a **workspace bound**, a **Plan / Work** selector appears.
- **Plan**: research only — no file writes, no outputs, no state-changing operations (read-only inspection/filter commands allowed); the model ends by telling you to switch to Work mode.
- **Work**: executes normally, still stopping for confirmations.
- Toggle with **⌘⇧P** (customizable in Settings → Workspace).

### Workflows
- Built-in **"Picture Book / Batch Illustrations"** template now produces **illustrated output** (per-page text + illustrations + model-written HTML).
- Run view: clicking Run **auto-opens the run view**, with **live node coloring** and **follow-the-running-node** centering.
- Fixed the run-history row **stuck showing "loading"** after a run finished (row identity).
- Tool settings (max tool-call rounds, concurrency cap, per-tool toggles) are now editable and refresh immediately.

### Other
- i18n fix: `search_text` result header uses positional format specifiers (fixes a crash with English ordering).
- Docs, README and homepage screenshots updated.

## Downloads

- Apple silicon (M series): `Verba-<version>-arm64.dmg`
- Intel: `Verba-<version>-intel.dmg`

Both packages are ad-hoc signed and not notarized. If macOS blocks the first launch, **right-click the app → Open**, or run:

```
xattr -dr com.apple.quarantine /Applications/知言.app
```

## Requirements

macOS 13.7 or later (Intel and Apple silicon).
