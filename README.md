<div align="center">

<img src="docs/assets/logo.png" width="120" alt="Verba logo" />

# 知言（Verba）

**原生 macOS 大模型对话客户端 · Native macOS LLM chat client**

调用任意 OpenAI 兼容接口，支持多服务商、联网搜索、内置工具、技能、智能体、MCP 等。
Works with any OpenAI-compatible API, with multi-provider, web search, built-in tools, skills, agents, MCP, and more.

[![Platform](https://img.shields.io/badge/platform-macOS%2013.7%2B-black)](https://www.apple.com/macos/)
[![Swift](https://img.shields.io/badge/Swift-5.9-orange)](https://swift.org)
[![License](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

**语言 / Language：** [中文](#中文) · [English](#english)

[下载 Download](https://github.com/weihxa-io/Verba/releases/latest) ·
[主页 Homepage](https://weihxa-io.github.io/Verba) ·
[问题反馈 Issues](https://github.com/weihxa-io/Verba/issues)

</div>

---

# 中文

知言是一款用 SwiftUI 编写的原生 macOS 对话客户端。它不绑定任何厂商，只要目标服务提供 **OpenAI 兼容**接口，就能接入并流式对话；同时内置联网搜索、常用工具、技能、智能体、工作流与本地知识库，让模型能查、能算、能读写文件，也能按你的方式工作。

**原生 SwiftUI，轻量小巧 —— 安装包仅约 16 MB，无需 Electron 运行时。**

> 完整使用文档见 [文档页](https://weihxa-io.github.io/Verba/docs.html)；项目主页见 [主页](https://weihxa-io.github.io/Verba)。

## 功能特性

- **流式对话**：逐块实时输出，**已完成段落即时 Markdown 排版**（进行中的尾部保持纯文本 + 光标）；支持停止生成、编辑并重发、重新回答
- **会话视图（WebKit 渲染）**：整段对话在单个 WebView 内排版，长会话滚动顺滑；原生选择 / 复制、可点链接、图片全屏查看，随系统深浅色自动切换
- **多服务商 / 多模型**：自由添加服务商与模型（对话 / 图片 / 向量；对话模型可标记为**多模态**），Key 存于系统钥匙串
- **联网搜索**：内置本地搜索 [starry](https://weihxa-io.github.io/starry/)，另支持 Firecrawl、DuckDuckGo、Tavily、SearXNG、自定义接口；触发方式与结果条数可配
- **工作区（可读写文件）**：按对话绑定一个文件夹，模型可在其内列目录、检索文本、读取/编辑/写入/删除文件，并运行构建 / 测试 / 运行 / 静态检查等命令；改动前弹出**带行号的 diff 对比确认**，命令输出实时显示在底部**运行面板**，并内置 `git_status` / `git_diff`；支持**一次授权**（本会话/始终不再询问）；绑定工作区后输入栏出现 **计划 / 工作** 模式：**计划模式只调研出方案、不写文件不产出**（可跑只读命令），**工作模式正常执行**（需确认的仍停下）；快捷键 **⌘⇧P** 切换（可在设置自定义）
- **思考过程**：兼容 `reasoning` / `reasoning_content`，推理模型的思考以可折叠区块展示（附 token 数）；每次工具改动在会话内内联成**可展开卡片**（含红绿 diff）
- **内置工具**：联网搜索、网页抓取、查本地知识库、计算、单位换算、时区换算、**读/写文件**（读：文本/代码，以及 **PDF / Word / Excel / PPT** 的文本提取；写：普通文本，且按扩展名可**生成 `.xlsx` / `.docx` / `.pptx` / `.pdf`**）、**生成图片**、**渲染文档**、**下载字体**、打开链接或文件、运行工作流
- **图文生成**：在「设置 → 模型」配置**默认图片模型**后，对话模型可**按需调用图片生成工具**（先润色提示词再出图），生成的图片**直接内嵌在对话中**（多张以**网格**展示，与知识库命中图一致）；支持**一次生成多张并发生成**（并发上限可配，默认 3）；图片可**点击在独立窗口**中查看/轮播/缩放，并可**保存**（查看器按钮、右键、或用户明确要求时自动存一份到「知言输出」）。可多图串联后再让**模型自行编写美观 HTML**（图片用 `{{img:文件名}}` 引用，工具自动内联 base64），用「渲染文档」工具渲染为**自包含 HTML / PDF / PNG / JPG**（**格式由模型据需求自行选择**，版式由模型决定，**不内置模板**；PDF 纸张/方向随文档 `@page`（A4/A3/A5/Letter 等，横/竖均可）、按内容块**智能分页**、不切断图/文，并**确保图片（含 `<img>`）正确渲染进 PDF/PNG**；图片尺寸/比例由模型按需求决定）。图片在上下文与摘要中只以 `[图片]` 占位，**不回传、不浪费 tokens**
- **技能（Skills）**：`SKILL.md` 指令包，模型可自动调用，也可在输入栏手动选择；支持附带资源与限定工具；**可从链接导入**（SKILL.md 直链或 Git 仓库，浅克隆后取其中的 SKILL.md）。内置含 **「网页/报告生成」**、**「绘本 / 图文册」**（满幅插画 + 文字悬浮 + 页码 + 封面/封底 + 萌体 + A4 横/竖）、**「翻译润色」**、**「摘要与笔记」**、**「数据分析」** 等
- **智能体（Agents）**：把「提示词 + 模型 + 工具 + 技能」打包；支持子代理委派、多智能体交接
- **MCP**：接入本地命令（stdio）或 HTTP 接口形式的外部 MCP 服务器
- **护栏 + 人在环**：输入/输出规则；工具审批策略（自动 / 询问 / 禁止）
- **工作流（图形化编排）**：独立于对话的**「工作流」分区**，用**节点画布（React Flow）**拖拽/连线编排——节点类型：**开始 / 模型 / 智能体 / 工具 / 知识库 / 转换 / 聚合 / 条件(If-Else) / 人工确认 / 结束**；**智能体节点可用工具与技能（可单独限定）**、任意节点可**对列表逐项执行**（并支持**迭代子流程**：在节点内跑多步 body，可下钻编辑）；支持**类型化输入**与 `{{变量}}` 引用；**按依赖并行**执行、**真正的条件分支**（是/否双出口、未走分支自动跳过）；右侧**检查器**编辑选中节点；**运行态直接画在节点上**；**编辑与运行解耦**——点「运行」发出一次**独立运行（图快照）**，第二栏「运行」列表**运行中置顶 + 历史在下**，**同一工作流可多次并行**（上限可配、超出**排队**），完成后**系统通知**；点开某次运行为**左图右记录的只读两栏**（含步骤/走向/输出/产物，可**跟随当前节点**自动居中，迭代子流程可**下钻实时查看**）；编辑未保存就切换会**提示保存/放弃**；可就地**终止**（不保留产物、历史标**已终止**）；点「运行」会**自动进入运行视图**并**实时给节点着色**、**跟随居中**运行中的节点
- **工作流编辑体验**：**拖拽/点击左侧调色板加节点**、删除连线（悬停「×」或 Delete）、**自动布局**、节点**校验徽标**（缺模型/工具/非法 JSON 等）、**跨容器移动**（拖到迭代节点即可移入子流程）、**图 JSON 导入/导出**、**? 填写帮助**窗口；工具节点**按选中工具自动填 JSON 参数骨架并列出参数字段（名/类型/必填/说明）**、可用变量一键插入、**条件构建器（含且/或）**
- **触发器**：工作流可配**定时 / 每天 / 目录变化**并在应用运行期自动运行；**目录变化用 FSEvents**（递归、感知内容修改、取**实际变动的那个文件**、稳定后触发）；可为开始节点各输入**预填自动运行的值**（路径注入仅限路径类型输入、不覆盖其它输入）
- **内置模板**：写作流水线 / 会议→行动项 / 资料型报告 / 单文件整理（均为**手绘图**）/ **绘本·批量配图**（分页文字 + 逐页插图 + 模型写 HTML **配文** / 图文并茂）/ **综合示例·竞品调研报告** / **逐项整理（迭代子图示例）**
- **对话**：后台会话生成完成后在会话名处显示**未读小圆点**，切回即清除；保存/导出文件后横幅可在**访达中显示**
- **本地知识库（RAG）**：导入文件 / 目录（递归）/ Obsidian 仓库（**含 PDF / Word / Excel / PPT 等文档的文本提取**），树形展示与刷新；向量存于本地 SQLite、后台 vDSP 检索；命中文档内的图片以缩略图展示，可选本地 OCR；可把对话「整理进知识库」（后台生成虚拟笔记、可导出 `.md`）；检索默认关闭、按会话开启，并带可调相关度阈值
- **自定义工具**：无代码创建 HTTP 请求或本地命令工具；HTTP 支持**响应提取路径**与**命名密钥占位**（`{{secret:名称}}`，值存钥匙串）注入多个 Header；命令类可选**工作目录**（跟随会话工作区 / 固定 / 主目录）与 **shell 执行**（支持管道）
- **图片 OCR**：粘贴图片可离线提取文字（Apple Vision）
- **长对话压缩 / 用量统计 / 多会话并发 / 深浅色 / 中英双语 / 更新提示**

## 截图

> 点击图片可查看原图。

<p align="center">
  <a href="docs/assets/screenshot-chat.png"><img src="docs/assets/screenshot-chat.png" width="260" alt="对话" /></a>
  <a href="docs/assets/screenshot-workflow.png"><img src="docs/assets/screenshot-workflow.png" width="260" alt="工作流" /></a>
  <a href="docs/assets/screenshot-workflow-run.png"><img src="docs/assets/screenshot-workflow-run.png" width="260" alt="运行视图" /></a>
  <a href="docs/assets/screenshot-image.png"><img src="docs/assets/screenshot-image.png" width="260" alt="图文生成" /></a>
  <a href="docs/assets/screenshot-search.png"><img src="docs/assets/screenshot-search.png" width="260" alt="联网搜索" /></a>
  <a href="docs/assets/screenshot-settings.png"><img src="docs/assets/screenshot-settings.png" width="260" alt="设置" /></a>
</p>

## 下载安装

前往 [Releases](https://github.com/weihxa-io/Verba/releases/latest)，按芯片下载：

- **Apple 芯片（M 系列）** → `Verba-<版本>-arm64.dmg`
- **Intel 芯片** → `Verba-<版本>-intel.dmg`

> 不确定芯片？点左上角  →「关于本机」看"芯片"：`Apple M1/M2/M3/M4…` 选 **arm64**；`Intel` 选 **intel**。

1. 打开 DMG，将「知言」拖入「应用程序」。

> **首次打开被系统拦截？** 本应用为 **ad-hoc 签名、未公证**，macOS 会提示"无法验证开发者"。任选其一：
> - **右键法**：在「应用程序」里 **右键点击「知言」→ 打开 → 再次点「打开」**
> - **命令法**：终端执行 `xattr -dr com.apple.quarantine /Applications/知言.app`

**系统要求**：macOS 13.7 或更高（同时支持 Intel 与 Apple Silicon）。

## 从源码构建

需要 **Xcode 15+**。

```bash
git clone https://github.com/weihxa-io/Verba.git
cd Verba
open Verba.xcodeproj
```

选择 `Verba` scheme 直接运行即可。仓库已内置 `starry` 运行时（含 `arm64` 与 `amd64`）。命令行构建通用二进制并打包 DMG：

```bash
./scripts/package.sh              # 通用
ARCH=arm64 ./scripts/package.sh   # 仅 Apple 芯片
ARCH=intel ./scripts/package.sh   # 仅 Intel
# 产物输出到 dist/
```

## 配置速览

- **服务商 / 模型**（设置）：Base URL 只填根地址，不要带 `/v1/chat/completions`。
  - OpenAI `https://api.openai.com` · DeepSeek `https://api.deepseek.com` · Moonshot `https://api.moonshot.cn` · Ollama `http://127.0.0.1:11434`
- **联网搜索**（设置）：内置搜索免配置；其它需填 Key 或地址。
- **工具 / 技能 / 智能体 / MCP / 护栏 / 工作流 / 知识库**：集中在 **工具与管理** 窗口（工具栏扳手图标）。

## 数据与隐私

- **API Key** 存于系统 **钥匙串（Keychain）**，不写入配置文件。
- **对话、用量与配置** 存于本地 `~/Library/Application Support/com.verba.verba/verba.sqlite`（SQLite；知识库为独立的 `rag.sqlite`）。
- **运行轨迹**（「运行详情」时间线）随会话持久化于同一库；每个会话保留最近 **20** 条。
- **日志** 走 macOS 统一日志系统（subsystem `com.verba.verba`），可用「帮助 → 导出诊断日志…」导出。
- 所有请求直连你配置的服务商，应用本身不收集、不上传任何数据。

## 内置搜索 starry

[starry（繁星）](https://weihxa-io.github.io/starry/) 是随本应用分发的本地搜索运行时；首次使用「内置搜索」时以子进程方式拉起。

## 常见问题

- **提示未配置模型 / API Key？** 先在「设置」添加服务商与模型并填写 Key。
- **内置搜索第一次较慢？** 首次会启动本地搜索运行时，之后复用。
- **如何反馈问题？** 到 [Issues](https://github.com/weihxa-io/Verba/issues) 提交，并附上「帮助 → 导出诊断日志…」生成的文件。

## 参与贡献

欢迎提交 Issue 与 Pull Request。提交前建议对照 [`REGRESSION-TEST.md`](REGRESSION-TEST.md) 做一遍回归。

## 许可证

本项目基于 [MIT License](LICENSE) 开源，© 2026 weihxa-io。

---

# English

Verba is a native macOS chat client written in SwiftUI. It is vendor-neutral: any service exposing an **OpenAI-compatible** API works with streaming chat. It also bundles web search, common tools, skills, agents, workflows, and a local knowledge base — so the model can search, compute, read/write files, and work the way you want.

**Native SwiftUI, small and light — the installer is only ~16 MB, no Electron runtime.**

> Full usage guide: [Docs](https://weihxa-io.github.io/Verba/docs.html) · [Homepage](https://weihxa-io.github.io/Verba).

## Features

- **Streaming chat**: chunked real-time output with **progressive Markdown** (finished blocks render live; only the in-progress tail stays plain, with a cursor); stop, edit & resend, re-answer
- **Conversation view (WebKit-rendered)**: the whole conversation is laid out in a single WebView for smooth scrolling in long chats; native selection/copy, clickable links, full-screen image viewer, follows system dark/light
- **Multi-provider / multi-model**: add providers and models (chat / image / embedding; chat models can be marked **multimodal**); keys in the system Keychain
- **Web search**: built-in local search [starry](https://weihxa-io.github.io/starry/), plus Firecrawl, DuckDuckGo, Tavily, SearXNG, and custom endpoints; trigger mode and result count configurable
- **Workspace (read & write files)**: bind a folder per conversation; the model can list, search, read, edit, write and delete files inside it, and run build / test / run / lint commands. Edits are confirmed with a **line-numbered diff preview**, command output streams into a bottom **run panel**, and `git_status` / `git_diff` are built in; supports **one-time authorization** (this session / always). Once a workspace is bound, a **Plan / Work** mode appears: **Plan only researches and proposes — no writes, no outputs** (read-only commands allowed); **Work executes normally** (confirmations still stop). Toggle with **⌘⇧P** (customizable in Settings)
- **Reasoning**: supports `reasoning` / `reasoning_content`; a reasoning model's thoughts show as a collapsible block (with token count), and each tool change appears inline as an **expandable card** (with red/green diff)
- **Built-in tools**: web search, page fetch, knowledge-base lookup, calculator, unit conversion, time-zone conversion, **read/write file** (read: text/code, plus text extraction from **PDF / Word / Excel / PPT**; write: plain text, and **generates `.xlsx` / `.docx` / `.pptx` / `.pdf` by extension**), **image generation**, **render document** (model writes HTML → self-contained HTML/PDF/PNG/JPG), **download font**, open link/file, run workflow
- **Image generation**: set a **default image model** in Settings → Models, then the chat model can **invoke the image-generation tool on demand** (refining the prompt first); generated images appear **inline in the chat** (multiple shown as a **grid**, matching knowledge-base hit images). Supports **generating several images concurrently** (configurable concurrency cap, default 3). Images open in a **separate viewer window** (carousel/zoom) and can be **saved** (viewer button, right-click, or auto-saved to the "知言输出" folder when the user explicitly asks). Chain several images, let the **model write attractive HTML itself** (reference images with `{{img:filename}}`, inlined as base64), and use the "Render document" tool to produce a **self-contained HTML / PDF / PNG / JPG** (layout is model-driven, **no built-in templates**; PDF paper size/orientation follows the document's `@page` — A4/A3/A5/Letter, landscape/portrait — paginated on content blocks, and **images, including `<img>`, render correctly**). In the context and summaries, images are represented only as a `[图片]` placeholder — **never sent back, no wasted tokens**
- **Skills**: `SKILL.md` instruction packs, auto-invoked or manually picked in the composer; with bundled resources and tool scoping. Ships a **"Web / Report Page"** skill that turns a request into a **self-contained HTML page / illustrated report** (inlined styles and SVG sketches, no external links), saved to the "知言输出" folder and opened in the browser
- **Agents**: bundle prompt + model + tools + skills; sub-agent delegation and multi-agent handoff
- **MCP**: connect external MCP servers via local command (stdio) or HTTP endpoint
- **Guardrails + human-in-the-loop**: input/output rules; per-tool approval policy (auto / ask / deny)
- **Workflows (graph orchestration)**: a dedicated **"Workflows" section** with a **node canvas (React Flow)** — drag nodes and connect edges. Node types: **Start / Model / Agent / Tool / Knowledge / Transform / Aggregate / If-Else / Approval / End**; **agent nodes can use tools & skills (individually scoped)** and any node can **run once per list item** (and supports **iteration sub-flows**: a multi-step body inside a node, edited by drilling in); **typed inputs** and `{{var}}` references; **dependency-based parallel** execution and **real conditionals** (Yes/No ports, untaken branch auto-skipped); a right-hand **inspector** edits the selected node; **run status is painted on the nodes**; **edit and run are decoupled** — clicking Run launches an **independent run (graph snapshot)**, the **Runs list** in the sidebar pins active runs on top of history, and **the same workflow can run multiple times in parallel** (configurable cap, queued beyond) with **system notifications**; opening a run shows a **read-only two-pane view (graph left, log right)** with steps/branch direction/output/artifacts, optional **follow-the-running-node** auto-centering, and **live drill-in to iteration sub-flows**; switching away with unsaved edits prompts **save/discard**; **stop in place** (keeps no artifacts; history marked **Terminated**); clicking Run **auto-opens the run view**, **colors nodes live**, and **centers on the running node**
- **Editor UX**: **drag/click a palette to add nodes**, delete edges (hover "×" or Delete), **auto-layout**, node **validation badges**, **cross-container move** (drag onto an iterate node to move it into the sub-flow), **graph JSON import/export**, a **"?" help window**; tool nodes **auto-fill a JSON argument skeleton from the selected tool with a field table**, one-click variable insertion, and a **condition builder (with and/or)**
- **Triggers**: schedule a workflow by **interval / daily / folder change** and run it automatically while the app is open; **folder change uses FSEvents** (recursive, detects content edits, picks the **actual changed file**, fires after it stabilizes); you can **preset input values** for automatic runs (path injection is limited to path-type inputs and never overwrites others)
- **Built-in templates**: Writing Pipeline / Meeting→Actions / Knowledge Report / Organize Single File (all **hand-drawn graphs**) / **Picture Book · Batch Illustrations** / an **all-node-type sample** / an **iterate sub-flow sample**
- **Chat**: conversations finishing in the background show an **unread dot** by their name, cleared on open; saved/exported files can be revealed in **Finder** from the banner
- **Local knowledge base (RAG)**: import files / folder (recursive) / Obsidian vault (**including text extraction from PDF / Word / Excel / PPT documents**), tree view with refresh; vectors in local SQLite with background vDSP search; images in hits shown as thumbnails with optional on-device OCR; organize a conversation into the KB (background virtual note, exportable to `.md`); retrieval is opt-in per chat, with a configurable relevance threshold
- **Custom tools**: no-code HTTP request or local-command tools; HTTP supports a **response path** and **named secret placeholders** (`{{secret:name}}`, values in the Keychain) injected into multiple headers; local-command tools can follow the conversation workspace / use a fixed or home **working directory**, and optionally **run via shell** (pipes supported)
- **Image OCR**: paste images for offline OCR (Apple Vision)
- **Rolling summary / usage stats / concurrent chats / dark & light / bilingual (中文·English) / update check**

## Screenshots

> Click to view full size.

<p align="center">
  <a href="docs/assets/screenshot-chat.png"><img src="docs/assets/screenshot-chat.png" width="260" alt="Chat" /></a>
  <a href="docs/assets/screenshot-workflow.png"><img src="docs/assets/screenshot-workflow.png" width="260" alt="Workflows" /></a>
  <a href="docs/assets/screenshot-workflow-run.png"><img src="docs/assets/screenshot-workflow-run.png" width="260" alt="Run view" /></a>
  <a href="docs/assets/screenshot-image.png"><img src="docs/assets/screenshot-image.png" width="260" alt="Image generation" /></a>
  <a href="docs/assets/screenshot-search.png"><img src="docs/assets/screenshot-search.png" width="260" alt="Web search" /></a>
  <a href="docs/assets/screenshot-settings.png"><img src="docs/assets/screenshot-settings.png" width="260" alt="Settings" /></a>
</p>

## Download & Install

Go to [Releases](https://github.com/weihxa-io/Verba/releases/latest) and pick by chip:

- **Apple silicon (M series)** → `Verba-<version>-arm64.dmg`
- **Intel** → `Verba-<version>-intel.dmg`

> Not sure?  → "About This Mac" → "Chip": `Apple M1/M2/M3/M4…` → **arm64**; `Intel` → **intel**.

1. Open the DMG and drag **知言 (Verba)** into Applications.

> **Blocked on first launch?** The app is **ad-hoc signed, not notarized**, so macOS warns "unverified developer". Either:
> - **Right-click**: in Applications, **right-click "知言" → Open → Open** again
> - **Terminal**: `xattr -dr com.apple.quarantine /Applications/知言.app`

**Requirements**: macOS 13.7 or later (Intel & Apple silicon).

## Build from Source

Requires **Xcode 15+**.

```bash
git clone https://github.com/weihxa-io/Verba.git
cd Verba
open Verba.xcodeproj
```

Run the `Verba` scheme directly. The `starry` runtime (arm64 + amd64) is bundled. Command-line universal build + DMG:

```bash
./scripts/package.sh              # universal
ARCH=arm64 ./scripts/package.sh   # Apple silicon only
ARCH=intel ./scripts/package.sh   # Intel only
# output in dist/
```

## Configuration

- **Providers / Models** (Settings): enter the root URL only, without `/v1/chat/completions`.
  - OpenAI `https://api.openai.com` · DeepSeek `https://api.deepseek.com` · Moonshot `https://api.moonshot.cn` · Ollama `http://127.0.0.1:11434`
- **Web search** (Settings): the built-in search needs no setup; others require a key or URL.
- **Tools / Skills / Agents / MCP / Guardrails / Workflows / Knowledge Base**: in the **Tools & Manage** window (toolbar wrench icon).

## Data & Privacy

- **API keys** are stored in the system **Keychain**, not in config files.
- **Chats, usage & settings** live in a local `~/Library/Application Support/com.verba.verba/verba.sqlite` (SQLite; the knowledge base is a separate `rag.sqlite`).
- **Run traces** (the "Run Details" timeline) persist with the conversation in the same database; the most recent **20** are kept per conversation.
- **Logs** use macOS Unified Logging (subsystem `com.verba.verba`); export via Help → Export Diagnostic Log.
- Requests go directly to your provider; the app collects and uploads nothing.

## Built-in search: starry

[starry](https://weihxa-io.github.io/starry/) is a local search runtime shipped with the app; launched as a subprocess on first use.

## FAQ

- **"No model / API key configured"?** Add a provider and model in Settings and fill in the key.
- **Built-in search slow the first time?** The local runtime starts once, then is reused.
- **How to report issues?** Open an [Issue](https://github.com/weihxa-io/Verba/issues), attaching the file from Help → Export Diagnostic Log.

## Contributing

Issues and PRs are welcome. Please run through [`REGRESSION-TEST.md`](REGRESSION-TEST.md) before submitting.

## License

Released under the [MIT License](LICENSE), © 2026 weihxa-io.
