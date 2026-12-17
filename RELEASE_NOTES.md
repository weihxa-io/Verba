# Verba v0.6.0

A native macOS LLM chat client that works with any OpenAI-compatible API. This release is a **graphical, node-canvas rework of Workflows** — build, run, and inspect pipelines as a visual graph — plus richer built-in templates, smarter folder triggers, and a large batch of editor/UX and localization fixes.

## Highlights

- **Workflows become a node canvas** — replace the form editor with a **visual graph** (React Flow embedded in a WebView).
  - **Node types**: Start / Model / Agent / Tool / Knowledge / Transform / Aggregate / If-Else / Approval / End.
  - **Dependency-based parallelism** and **real conditionals** (Yes/No ports; the untaken branch is auto-skipped).
  - **Iteration**: run a node once per list item, and even as an **iteration sub-flow** (a multi-step body inside the node) — drill in to edit/view.
  - **Aggregate** merges upstream outputs; **Approval** pauses for confirmation; **Agent** nodes can use tools & skills (individually scoped).
  - Right-hand **inspector** edits the selected node; **run status is painted on the nodes**.
- **Edit and run are decoupled** — clicking Run launches an **independent run (graph snapshot)**; editing is unaffected. The sidebar **Runs list** pins active runs over history, and **the same workflow can run multiple times in parallel** (configurable cap, queued beyond) with **system notifications** on completion.
- **Read-only two-pane run view** — graph on the left, run log on the right (steps / branch direction / output / artifacts), collapsible, with **follow-the-running-node** auto-centering and **live drill-in** to iteration sub-flows. Copy / Save-as (txt/md/pdf/docx/xlsx/csv/pptx) for the final output; **stop in place** (keeps no artifacts; history marked **Terminated**).
- **Editor UX** — **drag/click a palette to add nodes**; delete edges by hovering "×" or Delete; **auto-layout**; node **validation badges**; **cross-container move** (drag onto an iterate node); **graph JSON import/export**; a **"?" help window**; tool nodes **auto-fill a JSON argument skeleton from the selected tool with a field table**; one-click variable insertion; a **condition builder (with and/or)**.
- **Triggers, upgraded** — schedule a workflow by **interval / daily / folder change** and run it automatically while the app is open.
  - **Folder change uses FSEvents**: **recursive**, detects **content edits**, picks the **actual changed file**, and fires **after it stabilizes**.
  - You can **preset input values** for automatic runs (path injection is limited to path-type inputs and never overwrites others).
- **Built-in templates** — all **hand-drawn graphs**: Writing Pipeline, Meeting→Actions, Knowledge Report, Organize Single File, Illustrated Plan, plus an **all-node-type sample** and an **iterate sub-flow sample**.
- **Second column** — collapsible cards (Built-in / Mine / Run history) with **pinned headers**, a global search, and per-row delete / clear-all.
- **Localization & polish** — many missing English strings fixed; built-in templates now switch language live; the window title follows the language; window/editor history entries, unread dots, and reveal-in-Finder refinement.
- **Bilingual fixes**, robustness fixes (run id ↔ history id unified; no stale canvas when a run has no diagram; deleting the viewed item clears the detail pane).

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

## Also included (from earlier releases)

WebKit-rendered conversation view with progressive Markdown; unified SQLite storage; knowledge base (RAG) with images, OCR, organize-to-KB, opt-in retrieval; workspace (read/write files, live run panel, Git); reasoning display; Skills; Agents (tool/skill scoping, delegation, handoff); MCP; Guardrails + human-in-the-loop; custom tools (HTTP/command, named secrets, response extraction); usage stats; persisted run traces; bilingual UI (中文 / English).
