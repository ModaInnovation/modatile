import AppKit
import ModaAppCore
import ModaPermissions

extension Placement {
    var current: Snapshot { Snapshot(window: before.window, frame: after, desktopID: desktopID) }

    mutating func trackSource(in screens: [Display]) {
        guard let source = Display.containing(before.frame, in: screens),
              !requiredDisplays.contains(where: { $0.hasSameIdentity(as: source) }) else { return }
        requiredDisplays.append(source)
    }

    func extending(_ original: Placement) -> Placement {
        guard before == original.current else { return self }
        let extra = original.requiredDisplays.filter { originalDisplay in
            !requiredDisplays.contains(where: { $0.hasSameIdentity(as: originalDisplay) })
        }
        return Placement(before: original.before, after: after, display: display, tile: tile,
                         desktopID: desktopID, requiredDisplays: requiredDisplays + extra)
    }
}

struct PlacementHistory {
    enum Kind { case placement, layout, comparison }

    private(set) var undo = [Placement]()
    private(set) var group = [Placement]()
    private var kind = Kind.placement
    var comparing: Bool { kind == .comparison }
    var last: Placement? { kind == .placement && undo.count == 1 ? undo.first : nil }
    var needsMain = false
    private(set) var continuation: (board: Board, index: Int)?

    mutating func record(_ placements: [Placement], as kind: Kind, continuing board: Board? = nil, zone: CGRect? = nil) {
        undo = placements
        self.kind = kind
        continuation = nil
        if kind != .placement, placements.count > 1 {
            // 多窗分配按候选顺序提交。原主窗被移除时，只记录实际参与的窗口。
            group = placements
            needsMain = false
        } else {
            self.kind = .placement
        }
        if let last, last.desktopID != nil, let board, board.zones.count > 1,
           let index = board.zones.firstIndex(where: { $0.display == last.display && $0.frame == zone }) {
            continuation = (board, index)
        }
    }

    mutating func finishUndo(failures: [Int: WindowProblem] = [:]) {
        if kind != .placement, failures.isEmpty {
            group.removeAll()
            needsMain = false
        }
        // 只重试暂时缺屏、失去权限或当前不在桌面的窗口。已恢复和手动挪过的窗口都退出撤销记录。
        undo = undo.indices.compactMap { index in
            guard let problem = failures[index],
                  problem == .offSpace || problem == .displayMissing || problem == .permission else { return nil }
            return undo[index]
        }
        if undo.isEmpty { kind = .placement }
        continuation = nil
    }

    mutating func selectMain(_ window: WindowRef) -> Bool {
        guard let index = group.firstIndex(where: { $0.before.window == window }) else { return false }
        let member = group.remove(at: index)
        group.insert(member, at: 0)
        needsMain = false
        return true
    }
}

enum RecallFailure: CaseIterable, Sendable {
    case offSpace, permission, minimized, unavailable, identity, focus

    var reason: String {
        switch self {
        case .offSpace: tr("不在当前桌面", "On another desktop")
        case .permission: tr("需要授权", "Access required")
        case .minimized: tr("已最小化或隐藏", "Minimized or hidden")
        case .unavailable: tr("已关闭或不可用", "Closed or unavailable")
        case .identity: tr("无法确认窗口身份", "Window identity uncertain")
        case .focus: tr("未获得输入焦点", "Could not focus window")
        }
    }
}

struct GroupMemberStatus: Sendable {
    let window: WindowRef
    let name: String
    let issue: RecallFailure?
}

struct RecallResult: Sendable {
    var returned = 0
    var skipped = [RecallFailure]()
    var mainFailure: RecallFailure?

    var message: String {
        var messages = [tr("已带回 \(returned) 扇窗口。", returned == 1 ? "Brought 1 window forward." : "Brought \(returned) windows forward.")]
        for issue in RecallFailure.allCases {
            let count = skipped.filter { $0 == issue }.count
            if count > 0 { messages.append(tr("\(count) 扇\(issue.reason)。", "\(issue.reason): \(count).")) }
        }
        if let mainFailure {
            messages.append(tr("主窗\(mainFailure.reason)。", "Main window: \(mainFailure.reason)."))
            switch mainFailure {
            case .permission: messages.append(tr("请检查辅助功能权限。", "Check Accessibility access."))
            case .focus: messages.append(tr("请点按主窗继续输入。", "Click the main window to type."))
            default: messages.append(tr("可在菜单栏的「组内窗口」中选择新主窗。", "Choose a new main window under Group windows."))
            }
        }
        return messages.joined(separator: " ")
    }
}

extension WindowService {
    // 按原编号和当前边界核对，允许用户移动和缩放，拒绝同位置的其他窗口。
    private func issue(for member: Placement, desktop: [DesktopWindow]) -> RecallFailure? {
        let window = member.before.window
        guard let app = NSRunningApplication(processIdentifier: window.pid), !app.isTerminated else { return .unavailable }
        guard AccessibilityAccess.current().permits(app.bundleIdentifier) else { return .permission }
        if app.isHidden || window.element.attribute(kAXMinimizedAttribute) as? Bool == true { return .minimized }
        guard (try? check(window.element)) != nil, let frame = window.element.frame else { return .unavailable }
        guard let id = member.desktopID else { return .identity }
        guard let entry = desktop.first(where: { $0.id == id }) else { return .offSpace }
        return entry.matches(window, frame: frame) ? nil : .identity
    }

    func groupStatus(_ group: [Placement]) throws -> [GroupMemberStatus] {
        let desktop = DesktopWindow.current()
        return try group.map { member in
            try Task.checkCancellation()
            let window = member.before.window
            let failure = issue(for: member, desktop: desktop)
            let app = NSRunningApplication(processIdentifier: window.pid)?.localizedName ?? tr("窗口", "Window")
            let title = failure == nil ? window.element.attribute(kAXTitleAttribute) as? String : nil
            let trimmed = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let name = trimmed.isEmpty || trimmed == app ? app : app + " · " + trimmed
            return GroupMemberStatus(window: window, name: name, issue: failure)
        }
    }

    func recall(_ group: [Placement]) async throws -> RecallResult {
        guard let main = group.first else { throw WindowProblem.noGroup }
        var result = RecallResult()
        let window = main.before.window
        func mainIssue() -> RecallFailure? { issue(for: main, desktop: DesktopWindow.current()) }
        try Task.checkCancellation()
        if let failure = mainIssue() { return RecallResult(mainFailure: failure) }
        let app = AXUIElementCreateApplication(window.pid)
        AXUIElementSetMessagingTimeout(app, 0.18)
        // NSWorkspace 的前台应用缓存可能晚于辅助功能服务更新。
        func isFrontmost() -> Bool {
            if let active = app.attribute(kAXFrontmostAttribute) as? Bool { return active }
            return NSWorkspace.shared.frontmostApplication?.processIdentifier == window.pid
        }
        // 先确认要激活的文档，再将同组窗口提到该 App 其他文档上方。
        if !isFrontmost() {
            try Task.checkCancellation()
            guard focus(window, in: app) else { return RecallResult(mainFailure: mainIssue() ?? .focus) }
            if let failure = mainIssue() { return RecallResult(mainFailure: failure) }
            try Task.checkCancellation()
            AXUIElementSetAttributeValue(app, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
            for _ in 0..<10 {
                if isFrontmost() { break }
                try await Task.sleep(for: .milliseconds(20))
            }
            guard isFrontmost() else {
                return RecallResult(mainFailure: mainIssue() ?? .focus)
            }
        }
        for member in group.dropFirst().reversed() {
            try Task.checkCancellation()
            if let failure = issue(for: member, desktop: DesktopWindow.current()) {
                result.skipped.append(failure)
                continue
            }
            try Task.checkCancellation()
            if AXUIElementPerformAction(member.before.window.element, kAXRaiseAction as CFString) == .success {
                result.returned += 1
            } else {
                result.skipped.append(issue(for: member, desktop: DesktopWindow.current()) ?? .unavailable)
            }
        }
        if let failure = mainIssue() {
            result.mainFailure = failure
            return result
        }
        try Task.checkCancellation()
        _ = focus(window, in: app)
        for attempt in 0...5 {
            try Task.checkCancellation()
            if isFrontmost(),
               app.child(kAXFocusedWindowAttribute).map({ CFEqual($0, window.element) }) == true {
                result.returned += 1
                return result
            }
            if attempt < 5 { try await Task.sleep(for: .milliseconds(25)) }
        }
        result.mainFailure = mainIssue() ?? .focus
        return result
    }
}
