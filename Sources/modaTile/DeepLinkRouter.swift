import Foundation
import ModaAppCore

enum DeepLinkRoute: Equatable, Sendable {
    case snap(Tile), template(String), profile(String), undo
}

enum DeepLinkError: LocalizedError, Equatable, Sendable {
    case urlTooLong, invalidScheme, unknownHost, pathTraversal, malformedURL, unknownZone

    var errorDescription: String? {
        switch self {
        case .urlTooLong: tr("链接过长，已拒绝执行。", "URL is too long and was rejected.")
        case .invalidScheme: tr("不支持的链接协议。", "Unsupported URL scheme.")
        case .unknownHost: tr("未知的命令类型。", "Unknown URL command.")
        case .pathTraversal: tr("链接包含不安全的路径字符。", "URL contains unsafe path characters.")
        case .malformedURL: tr("链接格式无效。", "Malformed URL.")
        case .unknownZone: tr("未知的分屏区域。", "Unknown snap zone.")
        }
    }
}

enum DeepLinkRouter {
    static let maxURLLength = 256, maxIdentifierLength = 80

    static func slugify(_ text: String) -> String {
        let lowered = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let mapped = lowered.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : "-" }
        return String(mapped).split(separator: "-", omittingEmptySubsequences: true).joined(separator: "-")
    }

    static func parse(_ url: URL) throws -> DeepLinkRoute {
        guard url.absoluteString.utf8.count <= maxURLLength else { throw DeepLinkError.urlTooLong }
        guard let c = URLComponents(url: url, resolvingAgainstBaseURL: false) else { throw DeepLinkError.malformedURL }
        guard c.scheme?.lowercased() == "modatile" else { throw DeepLinkError.invalidScheme }
        guard c.user == nil, c.password == nil, c.port == nil, c.query == nil, c.fragment == nil else {
            throw DeepLinkError.malformedURL
        }
        let rawPath = c.percentEncodedPath, lower = rawPath.lowercased()
        if ["..", "%2e", "%2f", "%5c", "\\", "%00", "\0"].contains(where: lower.contains) || rawPath.contains("//") {
            throw DeepLinkError.pathTraversal
        }
        guard let host = c.host?.lowercased(), !host.isEmpty else { throw DeepLinkError.unknownHost }
        var trimmed = rawPath
        if trimmed.hasPrefix("/") { trimmed.removeFirst() }
        if trimmed.hasSuffix("/") { trimmed.removeLast() }
        let segments = trimmed.isEmpty ? [] : trimmed.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        switch host {
        case "undo":
            guard segments.isEmpty else { throw DeepLinkError.malformedURL }
            return .undo
        case "snap", "template", "profile":
            guard segments.count == 1, let decoded = segments[0].removingPercentEncoding else { throw DeepLinkError.malformedURL }
            let param = decoded.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !param.isEmpty, param.count <= maxIdentifierLength,
                  param.rangeOfCharacter(from: CharacterSet.controlCharacters.union(.newlines)) == nil else {
                throw DeepLinkError.malformedURL
            }
            if param.contains("/") || param.contains("\\") || param.contains("..") { throw DeepLinkError.pathTraversal }
            if host == "snap" {
                let safe = param.unicodeScalars.allSatisfy { ($0.value >= 97 && $0.value <= 122) || ($0.value >= 48 && $0.value <= 57) || $0 == "-" }
                guard safe, let tile = Tile.fromSlug(param) else { throw DeepLinkError.unknownZone }
                return .snap(tile)
            }
            return host == "template" ? .template(param) : .profile(param)
        default:
            throw DeepLinkError.unknownHost
        }
    }
}
