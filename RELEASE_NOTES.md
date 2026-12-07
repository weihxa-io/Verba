# Verba v0.2.0

A native macOS LLM chat client that works with any OpenAI-compatible API. This release adds a full agent stack — skills, agents, MCP, guardrails, workflows, a local knowledge base — plus a bilingual UI.

## Highlights

- **Skills** — `SKILL.md` instruction packs, auto-invoked or manually picked in the composer; bundled resources and tool scoping (narrow-only).
- **Agents** — bundle prompt + model + tools + skills; task planning, sub-agent delegation, and multi-agent handoff.
- **MCP client** — connect external MCP servers via local command (stdio) or Streamable HTTP; browse each server's exposed tools.
- **Guardrails + human-in-the-loop** — input/output rules (keyword or regex) and a per-tool approval policy (auto / ask / deny).
- **Workflows** — multi-step pipelines with model steps and manual approval; can also be triggered from chat (`run_workflow`).
- **Local knowledge base (RAG)** — import documents, on-device vector retrieval, and automatic context injection; plus a `search_knowledge` tool.
- **Custom tools** — no-code HTTP-request and local-command tools.
- **Built-in tools** — added `search_knowledge` and `run_workflow`; files can now be saved with any extension.
- **Run details** — a per-generation trace timeline (model requests, tool calls, sub-agent and handoff steps).
- **Edit & re-answer** — edit or re-ask a user message; the new question is appended at the end without altering history, with jump links between them.
- **Bilingual UI (中文 / English)** — switch in Settings; the UI, model prompts, and built-in content follow the language. The Dock name follows the system language.
- **Unified logging** — macOS Unified Logging with an in-app "Export Diagnostic Log".

## Downloads

- Apple silicon (M series): `Verba-<version>-arm64.dmg`
- Intel: `Verba-<version>-intel.dmg`

Both packages are ad-hoc signed and not notarized. If macOS blocks the first launch, **right-click the app → Open**, or run:

```
xattr -dr com.apple.quarantine /Applications/知言.app
```

## Requirements

macOS 13.7 or later (Intel and Apple silicon).
