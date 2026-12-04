import Foundation

/// GitHub Release 信息（仅取版本检测所需字段）
struct ReleaseInfo: Codable, Equatable, Identifiable {
    let tagName: String
    let name: String?
    let htmlURL: URL
    let body: String?
    let prerelease: Bool

    var id: String { tagName }

    /// 去掉前缀 v 后的版本展示串，如 v0.1.1 → 0.1.1
    var displayVersion: String {
        tagName.hasPrefix("v") ? String(tagName.dropFirst()) : tagName
    }

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case name
        case htmlURL = "html_url"
        case body
        case prerelease
    }
}
