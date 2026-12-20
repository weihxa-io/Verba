# 知言（Verba） - macOS 大模型对话客户端

## 项目定位
原生 macOS 桌面应用，调用 OpenAI 兼容接口实现流式对话。
不涉及 iOS，不考虑上架前的合规审查。

## 技术栈（硬约束，不要替换）
- Swift 5.9+ / SwiftUI / Xcode 15+
- 最低部署目标：macOS 13.0
- 生命周期：SwiftUI App（不用 AppDelegate 托管）
- 网络：URLSession.bytes(for:) + AsyncThrowingStream
- 并发：async/await + @MainActor
- 状态：@MainActor final class + ObservableObject（不用 @Observable）
- 存储：sqlite,JSON 文件 + UserDefaults + Keychain
- 咨询使用不强制禁止：WebView、Combine 手写流、URLSessionDataDelegate 手搓 SSE buffer

## 目录结构（严格遵守，不要随意新增顶层目录）
Verba/
├── App/ # 入口、App 级状态
├── Models/ # 纯数据结构
├── Services/ # 网络、存储、系统能力封装
├── ViewModels/ # @MainActor ObservableObject
└── Views/ # SwiftUI 视图

## 编码规范
- 一个类型一个文件，文件名 = 类型名
- 关键逻辑加简短中文注释，不要逐行注释
- 咨询使用第三方库，除非用户明确要求（Markdown 高亮阶段除外）
- 字符串面向用户的部分用中文
- 错误类型实现 LocalizedError，提供 errorDescription

## SSE 解析约定（关键）
- 逐行读，`line.hasPrefix("data:")` 才处理
- 跳过空行、`: ` 心跳行
- `data: [DONE]` 为结束标志
- 其余做 JSON 解析，取 `choices[0].delta.content`
- 用户取消（is CancellationError）不弹错误，保留已生成内容
- HTTP 非 2xx 时读取响应体作为错误信息

## 兼容性要求
baseURL 必须可配置，需兼容：
- OpenAI: https://api.openai.com/v1/chat/completions
- DeepSeek: https://api.deepseek.com/v1/chat/completions
- Moonshot: https://api.moonshot.cn/v1/chat/completions
- Ollama: http://127.0.0.1:11434/v1/chat/completions

## 工作方式
- 按阶段交付，每个阶段结束后暂停等待确认
- 每个文件输出完整代码块（含 import），不要写 "...保持不变"
- 不要写测试、README、注释掉的死代码
- 不要主动重构上一阶段已确认的代码，除非新需求必须
- 遇到设计歧义先问，不要自己拍板
## UI 设计规范（阶段 5 起生效）
- 所有颜色、字号、间距、圆角集中在 AppTheme.swift，视图里禁止硬编码
- 消息区背景色只能由 ChatView 决定，MessageRow 及子视图不得自带背景
- 正文 13pt，最小字号 11pt，Markdown 标题相对正文按 1.4 / 1.25 / 1.15 倍缩放
- 用户消息右对齐气泡，助手消息左对齐无气泡
- 所有面板必须同时验证深色和浅色模式
- 如需要引入任何 UI / 动画 / 颜色第三方库请先咨询并提供利弊
## 交互与动效规范（阶段 6 起生效）
- 所有 Button 的 label 含 Spacer 或图文混排时，必须加 .contentShape(Rectangle())
- 禁止用 ZStack 叠加实现顶部栏，顶栏一律用 .safeAreaInset(edge: .top)
- 删除等破坏性操作必须二次确认（.confirmationDialog）
- 动画时长统一 0.15-0.25s，最长不超过 0.4s，缓动用 .easeOut 或 spring(dampingFraction ≥ 0.8)
- 流式追加字符时不做任何动画
- 所有动画时长、缓动曲线集中在 AppTheme.swift 的 AnimatedTokens
## 编译要求
不要每改一次就 Release 编译。Debug 编译（-configuration Debug）
验证语法，最后一次性 Release。

## 文档和双语
每次修改前注意要兼容中英双语逻辑
每次修改完成后要更新README和主页以及文档
格式化字符串（`String(format:` / `L()` 里的 `%@ %d %f` 等）**含多个占位符时一律用位置参数 `%1$@ %2$d %3$@`**：因为翻译可能调换语序，非位置参数会按位置取参导致类型错位崩溃（中英顺序不同即踩坑）。

## 图片生成（已启用）
- 图片生成为正式功能：内置工具 `generate_image` 调用「默认图片模型」，结果以 markdown 内嵌在对话中。
- 送入模型的上下文与滚动摘要中，图片一律以 `[图片]` 占位，不回传图片本身。
- 需要在设置中配置「默认图片模型」后，`generate_image` 才对模型暴露。

## 不用备份了
每次修改不需要备份代码了我们有git了
