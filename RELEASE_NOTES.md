# Verba v0.3.0

A native macOS LLM chat client that works with any OpenAI-compatible API. This release adds a **workspace** — let the model inspect and edit files (code or any text) inside a folder you choose, with diff-confirmed edits and a live run panel.

## Highlights

- **Workspace (per conversation)** — pick a folder with the composer's folder chip; file tools are strictly sandboxed to that folder.
- **File tools** — `list_dir`, `search_text`, `read_file` (with line ranges), `edit_file` (anchored replace), `write_file`, `delete_file`.
- **Diff-confirmed edits** — every edit/write shows a red/green diff before it is applied.
- **Build / test / run / lint** — `run_task` auto-detects the project type (Swift Package, Xcode, Node, Cargo, Go, Python, Make) and runs the matching command; `run_command` runs any shell command. The exact command is shown before you approve.
- **Live run panel** — command output streams into a bottom panel with a Stop button; cancelling the response terminates the child process.
- **Git tools** — `git_status` and `git_diff` are available automatically when the workspace is a Git repository.
- **Human-in-the-loop defaults** — reads are automatic; edits, writes, deletes and commands require confirmation. Writes and commands can be disabled in Settings → Workspace.
- **One-time authorization** — the confirm dialog offers "Always allow this session / Always allow", plus a "Allow all tool actions for this session" toggle, so repeated actions stop prompting.
- **Inline tool cards** — every edit/command/git action appears in the conversation as an expandable card with a **line-numbered red/green diff**; read/search appear as one-line hints.
- **Reasoning display** — for reasoning models (supports `reasoning` / `reasoning_content`), the chain of thought is shown as a collapsible "Reasoning" block with token count; empty/truncated responses now give a clear notice.
- **Knowledge base (RAG) improvements** — import **files / a folder (recursive) / an Obsidian vault**; a collapsible source→file tree (folder nodes show the absolute path); per-source and refresh-all with content-hash change detection (Markdown-aware chunking + dedup). A per-chat **knowledge toggle** (on by default) appears in the composer when the master switch is on.
- **Knowledge hits & local storage** — auto-retrieval lists the matched files above the answer (click to reveal in Finder, hover for score). Vectors now live in a local **SQLite** database (`rag.sqlite`, binary BLOBs) with background **vDSP** search; existing JSON data migrates automatically.
- **KB images & OCR** — images referenced in a hit document (local or web) are shown as thumbnails; optional on-device OCR (on by default) makes text inside local images searchable.
- **Organize into the knowledge base** — a composer action turns a conversation into a virtual note stored locally, running **in the background** (non-blocking) with a top-right progress popup and cancel; the `save_to_knowledge` tool allows the model to save too. Notes can be exported to a real `.md` file.
- **Auto-scan on launch** — when the knowledge base is enabled, sources are refreshed in the background at startup (only changed files re-embedded), with a brief completion notice.
- **Retrieval is now opt-in** — knowledge-base auto-retrieval is **off by default**; toggle it per chat with the composer's book icon (on = auto-retrieve each message), or let the model call `search_knowledge` on demand. A configurable **relevance threshold** (default 0.5) keeps weak matches from being injected.
- **New message area (WebKit-rendered)** — the conversation is now rendered in a single `WKWebView` for buttery-smooth scrolling even in very long chats, with native text selection/copy, clickable links, colored diffs, inline code highlighting, and a hover toolbar (copy / retry / edit / run details). Long-message and long-code folding are no longer needed.
- **Presets** — new **Documents Assistant** agent; the **Code Assistant** now carries the full coding toolset.
- **Shared infrastructure** — custom local-command tools also stream into the run panel.
- **Unified local storage** — chats (conversations + messages), usage, and small config now live in a single local **SQLite** database (`verba.sqlite`), with per-message incremental writes; the knowledge base stays in its own `rag.sqlite`. Existing JSON/`rag.json` data migrates automatically (old files kept as `.bak`).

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

## Also included (from v0.2.0)

Skills (`SKILL.md`), Agents (prompt + model + tools + skills), MCP client, Guardrails + human-in-the-loop, Workflows, local knowledge base (RAG), custom tools, run details, edit & re-answer, bilingual UI (中文 / English), unified logging.
