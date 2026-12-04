<div align="center">

<img src="docs/assets/logo.png" width="120" alt="知言 Logo" />

# 知言（Verba）

**原生 macOS 大模型对话客户端**

调用任意 OpenAI 兼容接口，支持多服务商、联网搜索与内置工具。

[![Platform](https://img.shields.io/badge/platform-macOS%2013.7%2B-black)](https://www.apple.com/macos/)
[![Swift](https://img.shields.io/badge/Swift-5.9-orange)](https://swift.org)
[![License](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

[下载](https://github.com/weihxa-io/Verba/releases/latest) · [主页](https://weihxa-io.github.io/Verba) · [问题反馈](https://github.com/weihxa-io/Verba/issues)

</div>

---

## 简介

知言是一款用 SwiftUI 编写的原生 macOS 对话客户端。它不绑定任何厂商，只要目标服务提供 **OpenAI 兼容**的接口，就能接入并流式对话；同时内置联网搜索与一组常用工具，让模型能查、能算、能读写文件。

原生 SwiftUI 实现，轻量小巧 —— **安装包仅约 13 MB，无需 Electron 运行时**。

## 功能特性

- **流式对话**：逐块实时输出，支持停止生成、重新生成、重新搜索并回答
- **多服务商 / 多模型**：自由添加服务商与模型，Key 存于系统钥匙串
- **联网搜索**：内置本地搜索 [starry](https://weihxa-io.github.io/starry/)，另支持 Firecrawl、DuckDuckGo、Tavily、SearXNG、自定义接口
- **触发方式**：自动（按需）或每题必搜；结果条数可调
- **内置工具**：联网搜索、网页抓取、计算器、单位换算、时区换算、保存文件、读取文件、打开链接或文件（工具调用轮数可配）
- **图片能力**：调用图片模型生成图片；粘贴图片可离线 OCR 提取文字（基于 Apple Vision）
- **长对话压缩**：滚动摘要，自动压缩较早的历史
- **用量统计**：按天、按服务商、按模型查看 token 用量
- **多会话并发生成**：不同会话可同时生成
- **深浅色模式**：跟随系统自动适配
- **更新提示**：检测 GitHub Releases 新版本并提醒

## 截图

> 点击图片可查看原图。

<p align="center">
  <a href="docs/assets/screenshot-chat.png"><img src="docs/assets/screenshot-chat.png" width="260" alt="对话界面" /></a>
  <a href="docs/assets/screenshot-search.png"><img src="docs/assets/screenshot-search.png" width="260" alt="联网搜索" /></a>
  <a href="docs/assets/screenshot-settings.png"><img src="docs/assets/screenshot-settings.png" width="260" alt="设置" /></a>
</p>

## 下载安装

前往 [Releases](https://github.com/weihxa-io/Verba/releases/latest)，按你的芯片下载对应安装包：

- **Apple 芯片（M 系列）** → `Verba-<版本>-arm64.dmg`
- **Intel 芯片** → `Verba-<版本>-intel.dmg`

> 不确定芯片？点左上角  →「关于本机」，看"芯片"一栏：`Apple M1/M2/M3/M4…` 选 **arm64**；`Intel` 选 **intel**。

1. 打开 DMG，将 **知言** 拖入「应用程序」

> **首次打开被系统拦截？**
> 本应用为 **ad-hoc 签名、未公证**，macOS 会提示"无法验证开发者"。任选其一：
>
> - **右键法**：在「应用程序」里 **右键点击「知言」→ 打开 → 再次点「打开」**
> - **命令法**：在终端执行
>
>   ```bash
>   xattr -dr com.apple.quarantine /Applications/知言.app
>   ```
>
> 之后即可正常双击启动。

**系统要求**：macOS 13.7 或更高（同时支持 Intel 与 Apple Silicon）。

## 从源码构建

需要 **Xcode 15+**。

```bash
git clone https://github.com/weihxa-io/Verba.git
cd Verba
open Verba.xcodeproj
```

在 Xcode 中选择 `Verba` scheme 直接运行即可。仓库已内置 `starry` 运行时（`Verba/Resources/Starry/`，含 `arm64` 与 `amd64`），无需额外配置。

命令行构建（通用二进制）：

```bash
xcodebuild -project Verba.xcodeproj -scheme Verba \
  -configuration Release \
  ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO \
  CODE_SIGN_IDENTITY="-" build
```

打包为 DMG：

```bash
./scripts/package.sh
```

产物输出到 `dist/`。

## 配置

### 服务商与模型

在 **设置 → 服务商 / 模型** 中添加。Base URL 只填根地址，不要带 `/v1/chat/completions`。已验证兼容：

| 服务商 | Base URL |
| --- | --- |
| OpenAI | `https://api.openai.com` |
| DeepSeek | `https://api.deepseek.com` |
| Moonshot | `https://api.moonshot.cn` |
| Ollama | `http://127.0.0.1:11434` |

### 联网搜索

在 **设置 → 联网搜索** 中选择服务商：

- **内置搜索（本地）**：免配置，首次搜索时自动启动内置的 starry 运行时
- **Firecrawl / Tavily**：需填入 API Key
- **DuckDuckGo**：免配置；部分地区需代理
- **SearXNG**：填写自建实例地址（需开启 JSON 输出）
- **自定义**：填写含 `{query}`、`{count}` 占位符的地址，返回 `{"results":[...]}` JSON

### 内置工具

在 **设置 → 内置工具** 中按需开启。开启后，支持工具调用的模型会自动调用；不支持工具调用的模型则走「预检索」（先用问题检索一次再回答）。

## 数据与隐私

- **API Key** 保存在系统 **钥匙串（Keychain）**，不写入配置文件
- **对话与配置** 保存在 `~/Library/Application Support/com.verba.verba/`
- **日志** 使用 macOS 统一日志系统（subsystem `com.verba.verba`），可在「帮助 → 导出诊断日志…」导出
- 所有请求直连你配置的服务商，应用本身不收集、不上传任何数据

## 更新检查

应用启动时会查询本仓库的 GitHub Releases 并提示新版本（也可通过菜单「知言 → 检查更新…」手动检查）。**仅提示，不自动下载或安装。**

## 内置搜索 starry

[starry（繁星）](https://weihxa-io.github.io/starry/) 是随本应用分发的本地搜索运行时（https://github.com/weihxa-io/starry）；本应用在首次使用「内置搜索」时以子进程方式拉起它。

## 常见问题

**Q：发消息提示未配置模型 / API Key？**
A：先在「设置」里添加服务商与模型，并填写可用的 API Key。

**Q：内置搜索第一次较慢？**
A：首次使用会启动本地搜索运行时，之后复用，速度很快。

**Q：如何反馈问题？**
A：请到 [Issues](https://github.com/weihxa-io/Verba/issues) 提交，并尽量附上「帮助 → 导出诊断日志…」生成的文件。

## 参与贡献

欢迎提交 Issue 与 Pull Request。提交前建议对照 [`REGRESSION-TEST.md`](REGRESSION-TEST.md) 做一遍回归。

## 许可证

本项目基于 [MIT License](LICENSE) 开源，© 2026 weihxa-io。
