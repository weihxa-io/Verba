# Verba v0.5.0

A native macOS LLM chat client that works with any OpenAI-compatible API. This release is a big **Workflows** upgrade — a redesigned, deterministic orchestration engine with a native three-column UI, parallel runs, run artifacts, in-place termination, and scheduled/folder triggers — plus document read/write, a built-in web/report skill, and smoother streaming.

## Highlights

- **Workflows, rebuilt** — a dedicated **"Workflows" section** (separate from chat) with a deterministic, repeatable engine.
  - **Step types**: model / agent / tool / transform / approval / loop / branch, with **typed inputs** and `{{var}}` references (plus `{{input.key}}` / `{{prev}}`).
  - **Agent steps can use tools & skills**, and each step can **scope** which tools/skills it may use.
  - **Parallel runs** (cap 3 by default, configurable; extra runs queue) with **system notifications** on completion / failure / approval-needed (in-app only while foregrounded).
  - **Run artifacts** — every file a run produces or saves is collected into an **Artifacts card** on the run/history page (Open / Reveal in Finder), and persisted with the run.
  - **Stop a run in place** — running no longer navigates away; a run can be **terminated** from the launch bar, the run page, or the list (with confirmation). Terminating keeps **no artifacts** and records only basic info marked **Terminated**.
  - **Submit feedback** — starting a run highlights the new entry, scrolls it into view, and shows a "Run submitted" note.
  - **Triggers** — run on a schedule (every N minutes / daily) or on a folder change.
  - **Editor as a real window** — create/edit workflows in a movable, resizable window (native title-bar drag + resize handles).
- **Workflows sidebar** — three collapsible cards (**Built-in / Mine / Run history**) with **pinned section headers** and a **per-section search**; active runs sit atop history. A run appears exactly once (no more duplicate rows).
- **Document read & write** — `read_file` and knowledge-base import now extract text from **PDF / Word / Excel / PowerPoint**; `write_file` / `save_file` and the run's "Save as" generate **real `.xlsx` / `.docx` / `.pptx` / `.pdf`** files by extension.
- **Built-in "Web / Report Page" skill** — turns a request into a **self-contained HTML page / illustrated report** (inlined CSS + SVG sketches + emoji, no external resources), saved to the "知言输出" folder and opened in the browser. Ships with an open, easy-to-override `report.css` baseline. Includes a **"图文计划 / Illustrated Plan"** workflow template.
- **Custom tools, stronger** — HTTP tools support **response extraction paths** (`a.b.c` / `a[0].b`) and **named secrets** (`{{secret:name}}`, stored in the Keychain) injected into headers/URL/body; command tools support a **working directory** policy (follow workspace / fixed / home), `{dir}` sandboxing, and `useShell`. Editor gains a row-based headers/secret UI and a **Test** button.
- **Save feedback everywhere** — the top notice ("Saved: X" / "Saved N files", merged per run) is now shown in **both** the chat and workflow sections, with a **Reveal in Finder** action, and lingers longer for saves.
- **Chat unread dot** — a conversation that finishes generating in the background shows an **unread dot** by its name, cleared when you open it.
- **Terminate confirmations** — stop actions and other destructive actions now ask for confirmation.
- **Performance** — workflow streaming output is **coalesced** (published ~16×/s instead of per token) so long runs stay smooth; only the tail is rendered while running.
- **Removed "task plan"** — the old runtime to-do/planning feature has been removed in favor of the deterministic Workflows engine.
- **Native three-column window** — section menu (Chat / Workflows) · list + actions · detail; the **window title follows the language** (知言 / Verba).
- **Bilingual fixes** — all new strings (built-in template names, artifacts, terminate, etc.) are localized.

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

## Also included (from v0.4.0 / v0.3.0 / v0.2.0)

**WebKit-rendered conversation view** with progressive Markdown, live status, image viewer, system-appearance theme, and robust streaming. **Unified SQLite storage** (`verba.sqlite` + `rag.sqlite`) with JSON migration. **Knowledge base (RAG)** with images, OCR, organize-to-KB, opt-in retrieval, and auto-scan. **Workspace** with sandboxed file tools, diff-confirmed edits, live run panel, Git tools, and one-time authorization. Reasoning display; inline tool cards. Skills (`SKILL.md`), Agents (prompt + model + tools + skills, sub-agent delegation + handoff), MCP client, Guardrails + human-in-the-loop, custom tools, edit & re-answer, usage stats, persisted run traces, bilingual UI (中文 / English).
