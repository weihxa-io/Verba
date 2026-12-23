# Verba v0.7.2

A native macOS LLM chat client that works with any OpenAI-compatible API. This release fixes the **Picture Book workflow** (clean HTML output, overlay typography, built-in font step), hardens **workflow iteration**, and **completes usage statistics** for image generation, embeddings and workflow model calls.

## Highlights

### Picture Book workflow fixes
- **No more preamble / code fences in the document**: `compose_document` now defensively extracts the real HTML — takes the largest ` ```html ` fenced block if present, otherwise trims everything before `<!DOCTYPE`/`<html` and after `</html>`. Applies to chat and workflows alike.
- **Skill-grade typography in the template**: the "write picture-book HTML" node prompt now matches the built-in Picture Book skill — A4 landscape `@page`, full-bleed illustrations, **text overlaid on a bottom gradient scrim**, page numbers, cover/back cover, consistent palette.
- **Built-in font step**: a new **`fetch_font`** node ("下载儿童体字体", ZCOOL KuaiLe) runs before HTML composition; the returned `@font-face` snippet is pasted into `<style>` (falls back to system fonts if unavailable/declined).

### Workflow iteration hardening
- **Splitting fixed**: scene lists are split **by newlines when present** (commas only as fallback) — prompts containing ASCII commas no longer create phantom pages / wrong page counts.
- **Explicit page ordering**: per-item results are joined with a **`【第N项】` prefix**, and the compose prompt states that list order = page order (zh/en).
- **Concurrency made visible**: per-item logs (`迭代 #i/N 开始/完成 耗时`) and batch totals (`并发开始 项数/并发上限`, `批量完成 总耗时`) so parallel execution is verifiable in the app log; the generate step now passes `count: 1` explicitly.

### UI polish
- **Skill editor "restrict tools" is now a checkbox list** (localized display names + English id as secondary text; stored as the same comma-separated English names — SKILL.md frontmatter and imported skills stay compatible). The agent editor already used this pattern.
- **Workflow tool picker shows localized names** for built-in tools (with the English id as small secondary text); custom/MCP tools keep their own names.

### Usage statistics completed
- **Image generation**: the images API response `usage` is parsed (prompt/completion/input/output/total) and recorded under the image model — **only when the server returns usage** (per-image billed / self-hosted endpoints are simply not recorded).
- **Embeddings**: `/v1/embeddings` usage is captured and recorded for knowledge-base retrieval and indexing, attributed to the embedding model.
- **Workflow model calls**: `.llm` nodes and `.agent` rounds now record usage — real values when the stream includes `usage`, otherwise estimated (marked as estimated in the UI).

## Downloads

- Apple silicon (M series): `Verba-0.7.2-arm64.dmg`
- Intel: `Verba-0.7.2-intel.dmg`

Both packages are ad-hoc signed and not notarized. If macOS blocks the first launch, **right-click the app → Open**, or run:

```
xattr -dr com.apple.quarantine /Applications/知言.app
```

## Requirements

macOS 13.7 or later (Intel and Apple silicon).
