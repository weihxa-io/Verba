import SwiftUI
import AppKit

/// 「关于知言」窗口：图标、版本、简介与相关链接
struct AboutView: View {
    @ObservedObject private var appLanguage = AppLanguage.shared
    private let homepageURL = URL(string: "https://weihxa-io.github.io/Verba")!
    private let starryURL = URL(string: "https://weihxa-io.github.io/starry/")!
    private let issuesURL = URL(string: "https://github.com/weihxa-io/Verba/issues")!

    private var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
    }

    private var build: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
    }

    var body: some View {
        VStack(spacing: 14) {
            Image("Logo")
                .resizable()
                .interpolation(.high)
                .frame(width: 88, height: 88)

            VStack(spacing: 4) {
                Text("Verba")
                    .font(.system(size: 20, weight: .semibold))
                Text(String(format: L("版本 %@（%@）"), version, build))
                    .font(AppTheme.Typography.small)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
            }

            Text(L("原生 macOS 大模型对话客户端，支持多服务商、联网搜索与内置工具。"))
                .font(AppTheme.Typography.body)
                .foregroundStyle(AppTheme.Colors.secondaryText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            Divider()

            VStack(spacing: 8) {
                linkRow("项目主页", systemImage: "house", url: homepageURL)
                linkRow("内置搜索 starry", systemImage: "magnifyingglass", url: starryURL)
                linkRow("问题反馈", systemImage: "exclamationmark.bubble", url: issuesURL)
            }

            Divider()

            Button {
                Task { await UpdateChecker.shared.checkManually() }
            } label: {
                Label(L("检查更新…"), systemImage: "arrow.triangle.2.circlepath")
                    .frame(maxWidth: .infinity)
            }
            .contentShape(Rectangle())

            Text("© 2026 weihxa-io · MIT License")
                .font(AppTheme.Typography.small)
                .foregroundStyle(AppTheme.Colors.secondaryText)
        }
        .padding(24)
        .frame(width: 340)
    }

    private func linkRow(_ title: String, systemImage: String, url: URL) -> some View {
        Button {
            NSWorkspace.shared.open(url)
        } label: {
            HStack {
                Label(L(title), systemImage: systemImage)
                Spacer()
                Image(systemName: "arrow.up.right")
                    .font(AppTheme.Typography.small)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
            }
        }
        .buttonStyle(.plain)
        .contentShape(Rectangle())
    }
}
