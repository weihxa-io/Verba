# Verba v0.6.1

A native macOS LLM chat client that works with any OpenAI-compatible API. A small follow-up to v0.6.0 (the graphical, node-canvas Workflows release): trigger/iteration refinements, a history-management addition, and updated docs & screenshots.

## What's new

- **Triggers** — the folder-change **"fire after stable" wait is now configurable** (0–10 s; `0` = fire immediately). The wait avoids reading a half-written file. (Extension filtering is intentionally not added.)
- **Iteration sub-flows** — files produced inside an iteration sub-flow now **collect into the parent run's artifacts** (and thus show on the run page and in run history), instead of being attributed to the internal sub-run.
- **Run history window** — added **per-row delete** (right-click → Delete, with confirmation); "Clear all" remains.

## Docs

- Homepage and docs now include a **Workflows editor** screenshot and a **run view** (two-pane) screenshot; the preview gallery also shows the knowledge base, agents, and tools.

## Downloads

- Apple silicon (M series): `Verba-<version>-arm64.dmg`
- Intel: `Verba-<version>-intel.dmg`

Both packages are ad-hoc signed and not notarized. If macOS blocks the first launch, **right-click the app → Open**, or run:

```
xattr -dr com.apple.quarantine /Applications/知言.app
```

## Requirements

macOS 13.7 or later (Intel and Apple silicon).

---

## Full feature set (from v0.6.0)

Graphical **node-canvas Workflows** (parallel, conditionals, iteration & sub-flows, aggregate, approval, artifacts, stop-in-place, parallel runs + queue + notifications, read-only two-pane run view, follow-the-running-node, drill-in sub-flows, validation badges, palette add, edge delete, auto-layout, tool argument tables with auto JSON, variable insertion, condition builder, graph JSON import/export, help window); **FSEvents** folder triggers with input presets; hand-drawn built-in templates; WebKit conversation view; unified SQLite storage; knowledge base (RAG) with images/OCR; workspace; Skills; Agents; MCP; Guardrails + HITL; custom tools; usage stats; run traces; bilingual UI (中文 / English).
