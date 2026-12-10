import SwiftUI
import AppKit

/// 观测外层 `NSScrollView`，实时判定"是否贴底（用户是否希望跟随）"，并在需要时**直接滚动**。
///
/// 判定策略（关键）：
/// - 用户**向上滚动**（可见区起点变小）→ 立即脱底，停止自动跟随；
/// - 用户**到达/接近底部**（含滚回底部）→ 恢复跟随；
/// - 内容增长只改变文档高度、不改变滚动偏移，因此不会误判为脱底。
///
/// 滚动执行：内容变高且处于跟随态时，直接设置 `NSScrollView` 的可见区偏移到底部
/// （无动画、无 Reflow），比 `ScrollViewReader.scrollTo` 更顺滑。
/// 滚动视图仍由 SwiftUI 托管，因此嵌套滚动、事件处理照常。
///
/// 只在状态真正变化时回写一次 binding，避免滚动高频事件触发 SwiftUI 重算导致卡顿。
///
/// 需放在滚动内容内部（能沿 superview 链找到外层 NSScrollView）。
struct ScrollObserver: NSViewRepresentable {
    @Binding var isPinnedToBottom: Bool
    /// 距底部是否已足够远（用于决定「回到底部」按钮是否浮出）
    @Binding var isScrolledFromBottom: Bool
    /// 变化即请求滚到底部（用于「回到底部」按钮 / 切换会话 / 首次进入）
    var scrollToBottomTrigger: Int = 0

    func makeCoordinator() -> Coordinator {
        Coordinator(isPinnedToBottom: $isPinnedToBottom, isScrolledFromBottom: $isScrolledFromBottom)
    }

    func makeNSView(context: Context) -> NSView {
        let view = LifecycleView(frame: .zero)
        view.onMoved = { [weak view, weak coordinator = context.coordinator] in
            guard let view else { return }
            coordinator?.attachIfNeeded(from: view)
        }
        context.coordinator.attachIfNeeded(from: view)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.isPinnedToBottom = $isPinnedToBottom
        context.coordinator.isScrolledFromBottom = $isScrolledFromBottom
        context.coordinator.attachIfNeeded(from: nsView)
        context.coordinator.handleTrigger(scrollToBottomTrigger)
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.detach()
    }

    /// 距底部该距离内视为"贴底"（用于跟随判定/贴底跳过）。脱底由位移方向触发，故容差可放宽。
    private static let bottomTolerance: CGFloat = 24
    /// "重新恢复跟随"的严格容差：只有真正滚到最底部才重新贴底，
    /// 避免内容较短（如折叠后仅略高于视口）时向上滚动被误判为贴底而拉回底部。
    private static let rePinTolerance: CGFloat = 2
    /// 离底部超过该距离才浮出「回到底部」按钮（避免刚上滑一点就弹出）
    private static let showButtonDistance: CGFloat = 80

    /// 在加入窗口/父视图时回调，用于可靠地找到外层 NSScrollView
    final class LifecycleView: NSView {
        var onMoved: (() -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            onMoved?()
        }

        override func viewDidMoveToSuperview() {
            super.viewDidMoveToSuperview()
            onMoved?()
        }
    }

    final class Coordinator {
        var isPinnedToBottom: Binding<Bool>
        var isScrolledFromBottom: Binding<Bool>

        private weak var scrollView: NSScrollView?
        private var observers: [NSObjectProtocol] = []
        private var isAttaching = false
        /// 上一次的可见区起点（用于判断滚动方向）；负值表示尚未初始化
        private var lastOffsetY: CGFloat = -1
        private var lastTrigger: Int?
        /// 是否已排队一次异步贴底（合并高频内容增长）
        private var autoScrollScheduled = false
        /// 用户滚动后抑制自动贴底的截止时刻（避免抢滚动）
        private var suppressUntil = Date.distantPast
        /// 上一次程序化滚动的目标偏移（用于区分用户滚动）；负值表示无
        private var lastProgrammaticTarget: CGFloat = -1

        init(isPinnedToBottom: Binding<Bool>, isScrolledFromBottom: Binding<Bool>) {
            self.isPinnedToBottom = isPinnedToBottom
            self.isScrolledFromBottom = isScrolledFromBottom
        }

        /// 找到外层 NSScrollView 并挂载观察者（仅未挂载时执行，且不重复排队）
        func attachIfNeeded(from view: NSView) {
            guard scrollView == nil, !isAttaching else { return }
            isAttaching = true
            DispatchQueue.main.async { [weak self, weak view] in
                guard let self else { return }
                self.isAttaching = false
                guard let view, self.scrollView == nil else { return }
                guard let found = Self.findScrollView(from: view) else { return }
                self.attach(to: found)
            }
        }

        private func attach(to scrollView: NSScrollView) {
            self.scrollView = scrollView
            // 关闭弹性回弹：程序化贴底若越界会回弹露白（"弹一下"）；关掉更稳
            scrollView.verticalScrollElasticity = .none
            let center = NotificationCenter.default

            // 用户开始拖动（触控板手势）→ 立即脱底，保证能顺畅上滑
            observers.append(center.addObserver(
                forName: NSScrollView.willStartLiveScrollNotification,
                object: scrollView,
                queue: .main
            ) { [weak self] _ in
                self?.markUserScroll()
            })

            observers.append(center.addObserver(
                forName: NSScrollView.didEndLiveScrollNotification,
                object: scrollView,
                queue: .main
            ) { [weak self] _ in
                guard let self else { return }
                if self.atBottom(tolerance: ScrollObserver.rePinTolerance) { self.report(true) }
                self.lastOffsetY = self.currentOffsetY()
                self.updateScrolledFromBottom()
            })

            // 鼠标滚轮/惯性也会触发；按方向与位置判定
            observers.append(center.addObserver(
                forName: NSView.boundsDidChangeNotification,
                object: scrollView.contentView,
                queue: .main
            ) { [weak self] _ in
                self?.boundsChanged()
            })

            // 内容变高（流式增长/新消息）时，若处于跟随态则异步贴底。
            // 关键：不能在布局事务内同步修改滚动偏移，否则会让滚动视图闪出空白帧（白屏）。
            if let document = scrollView.documentView {
                observers.append(center.addObserver(
                    forName: NSView.frameDidChangeNotification,
                    object: document,
                    queue: .main
                ) { [weak self] _ in
                    guard let self else { return }
                    guard self.isPinnedToBottom.wrappedValue, Date() >= self.suppressUntil else { return }
                    self.scheduleScrollToBottom()
                })
            }

            if atBottom() { report(true) }
            lastOffsetY = currentOffsetY()
            updateScrolledFromBottom()
        }

        func detach() {
            let center = NotificationCenter.default
            observers.forEach { center.removeObserver($0) }
            observers.removeAll()
            scrollView = nil
            lastOffsetY = -1
            lastTrigger = nil
            autoScrollScheduled = false
        }

        /// 用户主动滚动：立即脱底，并抑制随后一小段时间的自动贴底
        private func markUserScroll() {
            suppressUntil = Date().addingTimeInterval(0.3)
            report(false)
        }

        /// 合并多次内容增长，异步（下一个 runloop）执行一次贴底，避免在布局事务内改偏移
        private func scheduleScrollToBottom() {
            guard !autoScrollScheduled else { return }
            autoScrollScheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.autoScrollScheduled = false
                guard self.isPinnedToBottom.wrappedValue, Date() >= self.suppressUntil else { return }
                self.scrollToBottom()
            }
        }

        /// 外部请求滚到底部（按钮/切会话/首次进入）
        func handleTrigger(_ trigger: Int) {
            guard lastTrigger != trigger else { return }
            lastTrigger = trigger
            suppressUntil = Date.distantPast
            if isPinnedToBottom.wrappedValue == false {
                isPinnedToBottom.wrappedValue = true
            }
            DispatchQueue.main.async { [weak self] in
                self?.scrollToBottom()
            }
        }

        /// 直接把可见区偏移设到底部（无动画、夹取范围、已在底部则跳过）
        func scrollToBottom() {
            guard let scrollView, let document = scrollView.documentView else { return }
            // 先强制布局，确保拿到的是真实内容高度（避免 LazyVStack 估算高度导致偏移越界露白）
            document.layoutSubtreeIfNeeded()
            let viewportHeight = scrollView.contentView.bounds.height
            let contentHeight = document.frame.height
            guard contentHeight > 0, viewportHeight > 0 else { return }
            let maxOffset = max(0, contentHeight - viewportHeight)
            // 已在底部容差内则不折腾
            if atBottom() { return }
            let target = document.isFlipped ? maxOffset : 0
            let clamped = min(max(target, 0), maxOffset)
            lastProgrammaticTarget = clamped
            var origin = scrollView.contentView.bounds.origin
            origin.y = clamped
            scrollView.contentView.scroll(to: origin)
            scrollView.reflectScrolledClipView(scrollView.contentView)
            lastOffsetY = currentOffsetY()
            updateScrolledFromBottom()
        }

        /// 偏移变化：程序化滚动忽略；否则视为用户滚动 → 脱底（滚到最底则恢复跟随）。
        /// 用"程序化标记"区分，触控板与鼠标滚轮都可靠。
        private func boundsChanged() {
            guard scrollView != nil else { return }
            let offsetY = currentOffsetY()
            let changed = abs(offsetY - lastOffsetY) > 0.5
            lastOffsetY = offsetY
            if changed {
                if lastProgrammaticTarget >= 0, abs(offsetY - lastProgrammaticTarget) < 1.0 {
                    lastProgrammaticTarget = -1   // 命中程序化目标 → 忽略
                } else if atBottom(tolerance: ScrollObserver.rePinTolerance) {
                    report(true)                  // 用户滚到最底 → 恢复跟随
                } else {
                    markUserScroll()              // 其余为用户滚动 → 脱底 + 抑制
                }
            }
            updateScrolledFromBottom()
        }

        /// 距底部足够远时才浮出「回到底部」按钮
        private func updateScrolledFromBottom() {
            guard let scrollView, let document = scrollView.documentView else { return }
            let maxOffset = max(0, document.frame.height - scrollView.contentView.bounds.height)
            let value = (maxOffset - currentOffsetY()) > ScrollObserver.showButtonDistance
            if isScrolledFromBottom.wrappedValue != value {
                isScrolledFromBottom.wrappedValue = value
            }
        }

        private func currentOffsetY() -> CGFloat {
            scrollView?.documentVisibleRect.origin.y ?? 0
        }

        private func atBottom(tolerance: CGFloat = ScrollObserver.bottomTolerance) -> Bool {
            guard let scrollView, let document = scrollView.documentView else { return true }
            let visibleMaxY = scrollView.documentVisibleRect.maxY
            return visibleMaxY >= document.bounds.height - tolerance
        }

        /// 与当前值比较去重后**同步**回写：脱底要立即生效，否则自动滚动会与用户手势抢滚动。
        private func report(_ value: Bool) {
            guard value != isPinnedToBottom.wrappedValue else { return }
            isPinnedToBottom.wrappedValue = value
        }

        private static func findScrollView(from view: NSView) -> NSScrollView? {
            var current: NSView? = view
            while let candidate = current {
                if let scrollView = candidate as? NSScrollView { return scrollView }
                current = candidate.superview
            }
            guard let root = view.window?.contentView else { return nil }
            return containingScrollView(in: root, target: view)
        }

        private static func containingScrollView(in root: NSView, target: NSView) -> NSScrollView? {
            for subview in root.subviews {
                if let scrollView = subview as? NSScrollView,
                   let document = scrollView.documentView,
                   document === target || target.isDescendant(of: document) {
                    return scrollView
                }
                if let found = containingScrollView(in: subview, target: target) {
                    return found
                }
            }
            return nil
        }
    }
}
