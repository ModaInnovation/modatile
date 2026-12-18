import AppKit

enum WindowAccess {
    case basic, limited, full

    var title: String {
        switch self {
        case .basic: tr("需要授权", "Access needed")
        case .limited: tr("仅部分 App", "Selected apps")
        case .full: tr("已完整授权", "All apps")
        }
    }

    // 27.3 起，旧接口返回 true 也可能只获准访问一个 App。
    static func resolve(trusted: Bool, allApps: Bool?) -> WindowAccess {
        if allApps ?? trusted { return .full }
        return trusted ? .limited : .basic
    }

    static func current() -> WindowAccess {
        let trusted = AXIsProcessTrusted()
        guard #available(macOS 27.3, *) else { return resolve(trusted: trusted, allApps: nil) }
        return resolve(trusted: trusted, allApps: check(target: allApplications))
    }

    func permits(_ bundleID: String?) -> Bool {
        switch self {
        case .basic: false
        case .limited: Self.check(target: bundleID)
        case .full: true
        }
    }

    @MainActor static func openSettings(for bundleID: String?) -> Bool {
        let access = current()
        if access != .full {
            if #available(macOS 27.3, *) {
                if let bundleID, !bundleID.isEmpty, !access.permits(bundleID) {
                    _ = check(target: bundleID, prompt: true)
                }
            } else {
                let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
                _ = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
            }
        }
        // 授权提示异步出现，系统可能抑制重复请求。始终给用户提供可操作的权限页。
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else {
            return false
        }
        return NSWorkspace.shared.open(url)
    }

    // 发布流程仍用 Xcode 26。按名称加载 27.3 的公开常量，避免把通配符写死。
    private static let targetKey = constant("kAXTrustedCheckOptionTargetBundleIdentifier")
    private static let allApplications = constant("kAXTrustedCheckTargetAllApplications")

    private static func constant(_ name: String) -> String? {
        guard let handle = dlopen(nil, RTLD_LAZY) else { return nil }
        defer { dlclose(handle) }
        guard let symbol = dlsym(handle, name) else { return nil }
        return symbol.assumingMemoryBound(to: Unmanaged<CFString>.self).pointee.takeUnretainedValue() as String
    }

    private static func check(target: String?, prompt: Bool = false) -> Bool {
        guard let target, let targetKey else { return false }
        let options: [String: Any] = [targetKey: target, kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt]
        return AXIsProcessTrustedWithOptions(options as CFDictionary)
    }
}

enum AccessPane: String {
    case accessibility = "辅助功能"
    case deviceControl = "设备控制和数据访问"
    case protection = "系统与 App 保护覆盖"

    static var current: AccessPane {
        if #available(macOS 27.3, *) { return .protection }
        if #available(macOS 27, *) { return .deviceControl }
        return .accessibility
    }

    var name: String {
        switch self {
        case .accessibility: tr(rawValue, "Accessibility")
        case .deviceControl: tr(rawValue, "Device Control & Data Access")
        case .protection: tr(rawValue, "System & App Protection Overrides")
        }
    }
}
