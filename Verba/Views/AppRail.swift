import SwiftUI

/// 最左侧竖向导航条：切换顶层分区（对话 / 工作流）
struct AppRail: View {
    @ObservedObject private var nav = AppNavigation.shared
    @ObservedObject private var runs = WorkflowRunController.shared

    var body: some View {
        VStack(spacing: 4) {
            ForEach(AppSection.allCases) { section in
                railButton(section)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 8)
        .frame(width: 66)
        .frame(maxHeight: .infinity)
        .background(AppTheme.Colors.sidebarBackground)
    }

    private func railButton(_ section: AppSection) -> some View {
        let active = nav.section == section
        return Button {
            nav.section = section
        } label: {
            VStack(spacing: 3) {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: section.symbol)
                        .font(.system(size: 16))
                        .frame(width: 24, height: 20)
                    if section == .workflow, runs.needsAttentionCount > 0 {
                        Circle()
                            .fill(AppTheme.Colors.danger)
                            .frame(width: 7, height: 7)
                            .offset(x: 3, y: -2)
                    }
                }
                Text(section.title)
                    .font(.system(size: 10))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .foregroundStyle(active ? AppTheme.Colors.assistantAccent : AppTheme.Colors.secondaryText)
            .background(active ? AppTheme.Colors.hoverColor : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 6)
        .help(section.title)
    }
}
