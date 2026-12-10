# Verba v0.4.0

A native macOS LLM chat client that works with any OpenAI-compatible API. This release rebuilds the conversation view on **WebKit** for buttery-smooth scrolling, unifies all local data in **SQLite**, and makes the **knowledge base** far more capable (images, OCR, organize-to-KB, opt-in retrieval).

## Highlights

- **New message area (WebKit-rendered)** — the whole conversation is rendered in a single `WKWebView`: native text selection/copy, clickable links, colored diffs, inline code, and a hover toolbar (copy / edit / retry / run details). Long-message and long-code folding are no longer needed.
  - **Progressive Markdown** — finished blocks are formatted **while streaming**; only the in-progress tail stays as plain text (with a blinking cursor), so nothing "pops in" all at once at the end.
  - **Live status** — "thinking / searching / reading files…" shows as an inline spinner + label; each reply starts with a three-dot typing animation.
  - **Image viewer** — click a knowledge-base image to open a full-screen viewer (zoom / reset / arrow-key navigation).
  - **Follows system appearance** — the transcript tracks the system light/dark theme automatically.
  - **Robust rendering** — survives sending right after switching chats, page (re)loads, and WebContent process recycling; messages are always kept in the correct order, and expanded tool cards stay expanded across updates.
- **Unified local storage** — chats (conversations + messages), usage, run traces, and small config now live in one local **SQLite** database (`verba.sqlite`) with per-message incremental writes; the knowledge base stays in its own `rag.sqlite`. Existing JSON / `rag.json` data migrates automatically (old files kept as `.bak`).
- **Run details are now persisted** — the "Run Details" timeline is stored with the conversation; the latest **20** runs are kept per conversation, and open correctly even after a restart or in older messages.
- **Knowledge base (RAG) overhaul**
  - Vectors now live in local SQLite (`rag.sqlite`, binary BLOBs) with background **vDSP** search; existing JSON data migrates automatically.
  - Import **files / a folder (recursive) / an Obsidian vault**; a collapsible source→file tree (folder nodes show the absolute path); per-source and refresh-all with content-hash change detection (Markdown-aware chunking + dedup).
  - **KB images & OCR** — images referenced in a hit document (local or web) are shown as thumbnails; optional on-device OCR (on by default) makes text inside local images searchable.
  - **Organize into the knowledge base** — a composer action turns a conversation into a virtual note stored locally, running **in the background** (non-blocking) with a top-right progress popup and cancel; the `save_to_knowledge` tool lets the model save too. Notes can be exported to a real `.md` file.
  - **Auto-scan on launch** — when the knowledge base is enabled, sources are refreshed in the background at startup (only changed files re-embedded), with a brief completion notice.
  - **Retrieval is now opt-in** — auto-retrieval is **off by default**; toggle it per chat with the composer's book icon (on = auto-retrieve each message), or let the model call `search_knowledge` on demand. A configurable **relevance threshold** (default 0.5) keeps weak matches from being injected. Hits are listed above the answer (click to reveal in Finder, hover for score).
- **Performance** — smoother scrolling even in very long chats; a forced layout before pinning avoids a blank flash; the knowledge-base auto-scan is delayed to 4s after launch so startup stays snappy.
- **Composer focus** — switching to a conversation focuses the input field, ready to type immediately.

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

## Also included (from v0.3.0 / v0.2.0)

**Workspace** (per conversation) with sandboxed file tools (`list_dir`, `search_text`, `read_file`, `edit_file`, `write_file`, `delete_file`), diff-confirmed edits, `run_task` / `run_command` with a live run panel, Git tools, and one-time authorization. Reasoning display; inline tool cards with red/green diffs. Skills (`SKILL.md`), Agents (prompt + model + tools + skills), MCP client, Guardrails + human-in-the-loop, Workflows, custom tools, edit & re-answer, bilingual UI (中文 / English), unified logging.
