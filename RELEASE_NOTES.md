# Verba v0.7.3

A native macOS LLM chat client that works with any OpenAI-compatible API. This release makes the app **prompt-cache friendly** (big input-cost savings on DeepSeek/OpenAI-style automatic prefix caching), adds **time awareness to workflows**, and the **Windows build is now available**.

## Highlights

### Prefix-cache friendly design (lower input costs)
- The **system prompt no longer contains any timestamp** — it is byte-stable across every request, which is the precondition for automatic prefix caching (DeepSeek, OpenAI, Qwen, GLM, etc.).
- Time context moved to a **per-message marker**: every user message carries a deterministic `[发送时间：yyyy-MM-dd 星期E HH:mm]` derived from its own `createdAt` (injected at payload build time, not stored). History replay is byte-identical, so each turn only misses on the newest message — the system prompt and the entire prior history stay cache hits (roughly 1/10 input price on DeepSeek).
- The model still answers "what time is it / what's today" precisely, from the newest message's marker.

### Workflow time awareness
- **Template variables** injected per run (fixed for the whole run): `{{date}}`, `{{weekday}}`, `{{time}}`, `{{datetime}}`, `{{now}}` — usable in node prompts and tool arguments (e.g. filename `日报-{{date}}.md`); iteration sub-flows inherit them.
- **Automatic time markers**: `.llm` and `.agent` nodes append `[当前时间：…]` to their first user message (fixed at node start), so every node knows the current time even without template changes. Multi-round agent loops keep byte-stable messages, preserving cache hits.

### Cache observability
- Parses DeepSeek `prompt_cache_hit_tokens` / OpenAI `prompt_tokens_details.cached_tokens` and logs per round: `缓存命中=X 未命中=Y`. Watch the hit count jump to ≈ system + entire prior history from the second turn onward.

### Windows build available
- The Windows version (Tauri-based **verba-desktop**) is now published at
  [github.com/weihxa-io/verba-desktop/releases](https://github.com/weihxa-io/verba-desktop/releases) —
  `Verba_x.y.z_x64-setup.exe`, **Windows 10/11 (x64)**. The homepage download section now lists it alongside the macOS DMGs.

## Downloads

- Apple silicon (M series): `Verba-0.7.3-arm64.dmg`
- Intel: `Verba-0.7.3-intel.dmg`
- Windows 10/11 (x64): from the [verba-desktop releases](https://github.com/weihxa-io/verba-desktop/releases)

Both macOS packages are ad-hoc signed and not notarized. If macOS blocks the first launch, **right-click the app → Open**, or run:

```
xattr -dr com.apple.quarantine /Applications/知言.app
```

## Requirements

- macOS 13.7 or later (Intel and Apple silicon)
- Windows 10/11 (x64) — via the verba-desktop project
