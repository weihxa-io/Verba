import SwiftUI

/// 全局设计令牌：颜色、字号、间距、圆角、Markdown 主题集中在此，
/// 其它视图只能引用这里的常量，禁止硬编码。
enum AppTheme {
    /// 颜色。优先使用系统语义色，随深浅色模式自动适配
    enum Colors {
        /// 消息区唯一背景（由 ChatView 使用，子视图不得再设背景）
        static let messageBackground = Color(nsColor: .textBackgroundColor)
        /// 侧边栏背景
        static let sidebarBackground = Color(nsColor: .controlBackgroundColor)
        /// 用户消息气泡填充
        static let userBubble = Color.accentColor
        /// 用户消息气泡文字
        static let userBubbleText = Color.white
        /// 助手消息左侧强调竖线
        static let assistantAccent = Color.accentColor
        /// 分隔线 / 输入框描边
        static let separator = Color.secondary.opacity(0.15)
        /// 输入框聚焦描边
        static let inputFocus = Color.accentColor
        /// 代码块背景
        static let codeBackground = Color.secondary.opacity(0.12)
        /// 代码块专用背景：比消息背景深一档，深浅色模式各取一组
        static let codeBlockBackground = Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return isDark
                ? NSColor(calibratedWhite: 1.0, alpha: 0.10)
                : NSColor(calibratedWhite: 0.0, alpha: 0.06)
        })
        /// 次要文字（角色名、时间戳等）
        static let secondaryText = Color.secondary
        /// 侧边栏会话行选中态填充
        static let selectionFill = Color.accentColor.opacity(0.15)
        /// 危险操作（停止生成、删除）
        static let danger = Color.red
        /// diff 新增行
        static let diffAddition = Color.green
        /// diff 删除行
        static let diffDeletion = Color.red
        /// diff 折叠/上下文标记
        static let diffContext = Color.secondary
        /// 次要按钮 / 行的 hover 背景
        static let hoverColor = Color.secondary.opacity(0.1)
        /// 对话类模型徽标色
        static let kindChat = Color.accentColor
        /// 图片类模型徽标色
        static let kindImage = Color.purple
        /// 向量（嵌入）类模型徽标色
        static let kindEmbedding = Color.teal
        /// 图片生成中占位方块背景
        static let imagePlaceholder = Color.secondary.opacity(0.08)
        /// 图片放大查看器背景
        static let viewerBackground = Color(nsColor: .underPageBackgroundColor)
        /// 浮层控件（如「回到底部」按钮）背景
        static let floatingBackground = Color(nsColor: .windowBackgroundColor)
        /// 浮层控件阴影
        static let floatingShadow = Color.black.opacity(0.18)
        /// 图表配色（按序取用，深浅色下均可辨识）
        static let chartPalette: [Color] = [
            Color.accentColor,
            Color.purple,
            Color.orange,
            Color.green,
            Color.pink,
            Color.teal,
            Color.indigo,
            Color.brown
        ]
    }

    /// 圆角
    enum Radius {
        static let bubble: CGFloat = 16
        static let bubbleTight: CGFloat = 6
        static let input: CGFloat = 12
        static let code: CGFloat = 6
        /// 手动切分渲染的代码块圆角
        static let codeCornerRadius: CGFloat = 8
        static let sidebarRow: CGFloat = 8
        /// 次要控件（模型切换按钮等）圆角
        static let control: CGFloat = 6
        /// 消息内图片圆角
        static let image: CGFloat = 8
        /// 生成中占位方块圆角
        static let imagePlaceholder: CGFloat = 12
    }

    /// 间距
    enum Spacing {
        /// 相邻消息间距
        static let messageGap: CGFloat = 16
        /// 角色切换时的额外间距
        static let roleSwitchGap: CGFloat = 8
        /// 消息区整体内边距
        static let messageAreaPadding: CGFloat = 20
        /// 气泡水平内边距
        static let bubbleHorizontal: CGFloat = 12
        /// 气泡垂直内边距
        static let bubbleVertical: CGFloat = 8
        /// 输入框内容内边距
        static let inputPadding: CGFloat = 10
        /// 输入栏整体内边距
        static let inputBarPadding: CGFloat = 12
        /// 侧边栏会话行高度
        static let sidebarRowHeight: CGFloat = 32
        /// Markdown 块间距
        static let markdownBlockGap: CGFloat = 8
        /// Markdown 标题上间距
        static let markdownHeadingTop: CGFloat = 12
    }

    /// 控件尺寸
    enum Sizes {
        /// 输入框最小高度
        static let inputMinHeight: CGFloat = 40
        /// 输入框最大高度（超出滚动）
        static let inputMaxHeight: CGFloat = 160

        /// 输入框文本区可调高度的下限 / 上限（拖拽调整）
        static let inputTextMinHeight: CGFloat = 44
        static let inputTextMaxHeight: CGFloat = 320
        /// 拖拽手柄区域高度
        static let inputResizeHandleHeight: CGFloat = 12
        /// 发送按钮直径
        static let sendButton: CGFloat = 28
        /// 消息气泡最大宽度占消息区宽度的比例
        static let bubbleMaxWidthRatio: CGFloat = 0.8
        /// 模型切换行控件高度
        static let modelSwitcherHeight: CGFloat = 24
        /// 图片最大高度占窗口高度的比例
        static let imageMaxHeightRatio: CGFloat = 0.6
        /// 「回到底部」按钮图标字号
        static let backToBottomIcon: CGFloat = 11
    }

    /// 字号与字体。正文 13pt，最小字号 11pt
    enum Typography {
        static let baseSize: CGFloat = 13
        static let smallSize: CGFloat = 11
        static let codeSize: CGFloat = 12
        /// 手动切分渲染的代码块字号
        static let codeFontSize: CGFloat = 12

        /// 正文
        static let body = Font.system(size: baseSize)
        /// 次要信息（角色名、时间戳）
        static let small = Font.system(size: smallSize)
        /// 侧边栏会话标题
        static let sessionTitle = Font.system(size: 12, weight: .medium)
        /// 空状态欢迎语
        static let welcomeTitle = Font.system(size: 15, weight: .medium)
        /// 代码块等宽字体
        static let code = Font.system(size: codeSize, design: .monospaced)

        /// 正文行高 1.5，对应额外行间距约为字号的 0.5 倍
        static let lineSpacing: CGFloat = baseSize * 0.5

        /// Markdown 标题字号：相对正文按 1.4 / 1.25 / 1.15 / 1 倍缩放
        static let heading1 = Font.system(size: baseSize * 1.4, weight: .semibold)
        static let heading2 = Font.system(size: baseSize * 1.25, weight: .semibold)
        static let heading3 = Font.system(size: baseSize * 1.15, weight: .semibold)
        static let heading4 = Font.system(size: baseSize, weight: .semibold)
        /// 行内代码
        static let inlineCode = Font.system(size: baseSize, design: .monospaced)
        /// 引用块正文
        static let quote = Font.system(size: baseSize)
    }

    /// 动画令牌：所有时长与缓动曲线集中在此，视图里禁止硬编码
    enum AnimatedTokens {
        /// 快速反馈：hover 淡入、按钮状态切换
        static let quick = Animation.easeOut(duration: 0.15)
        /// 标准过渡：滚动、列表增删
        static let standard = Animation.easeOut(duration: 0.2)
        /// 弹性入场：新消息首次出现
        static let spring = Animation.spring(response: 0.3, dampingFraction: 0.85)
        /// typing indicator 循环周期（秒）
        static let typingCycle: Double = 1.0
        /// 回答耗时计时刷新间隔（秒）
        static let durationTick: Double = 1.0
    }
}
