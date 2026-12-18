import AppKit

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
        // 只重试暂时缺屏或失去权限的窗口。已恢复和手动挪过的窗口都退出撤销记录。
        undo = undo.indices.compactMap { index in
            guard let problem = failures[index], problem == .offSpace || problem == .permission else { return nil }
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

struct RecallResult: Sendable {
    let returned: Int
    let offSpace: Int
    let permission: Int
    let unavailable: Int
    let mainFailure: RecallFailure?
    let focused: Bool
}

enum RecallFailure: Sendable {
    case offSpace, permission, unavailable
}

private enum WindowAvailability {
    case available, offSpace, permission, unavailable
}

extension WindowService {
    // 当前桌面必须仍有当时的窗口编号。位置取本次读取值，允许用户调整大小和移动。
    private func availability(_ member: Placement) -> WindowAvailability {
        let window = member.before.window
        guard let app = NSRunningApplication(processIdentifier: window.pid), !app.isTerminated else { return .unavailable }
        guard WindowAccess.current().permits(app.bundleIdentifier) else { return .permission }
        guard !app.isHidden, (try? check(window.element)) != nil, let frame = window.element.frame else { return .unavailable }
        guard let id = member.desktopID,
              DesktopWindow.current().contains(where: { $0.id == id && $0.matches(window, frame: frame) }) else {
            return .offSpace
        }
        return .available
    }

    func recall(_ group: [Placement]) async throws -> RecallResult {
        guard let main = group.first else { throw WindowProblem.noGroup }
        if let failure = Self.failure(for: availability(main)) {
            return RecallResult(returned: 0, offSpace: 0, permission: 0, unavailable: 0,
                                mainFailure: failure, focused: false)
        }
        try Task.checkCancellation()
        let window = main.before.window
        let app = AXUIElementCreateApplication(window.pid)
        AXUIElementSetMessagingTimeout(app, 0.18)
        // 激活可能同时前置同一 App 的其他文档。先完成激活，再按组内顺序前置。
        if let running = NSRunningApplication(processIdentifier: window.pid), !running.isActive {
            guard focus(window, in: app) else {
                return RecallResult(returned: 0, offSpace: 0, permission: 0, unavailable: 0,
                                    mainFailure: .unavailable, focused: false)
            }
            try Task.checkCancellation()
            AXUIElementSetAttributeValue(app, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
            for _ in 0..<5 {
                if running.isActive { break }
                try await Task.sleep(for: .milliseconds(20))
            }
        }
        var returned = 0
        var offSpace = 0
        var permission = 0
        var unavailable = 0
        for member in group.dropFirst().reversed() {
            try Task.checkCancellation()
            switch availability(member) {
            case .offSpace: offSpace += 1; continue
            case .permission: permission += 1; continue
            case .unavailable: unavailable += 1; continue
            case .available: break
            }
            try Task.checkCancellation()
            if AXUIElementPerformAction(member.before.window.element, kAXRaiseAction as CFString) != .success {
                unavailable += 1
            } else {
                returned += 1
            }
        }
        if let failure = Self.failure(for: availability(main)) {
            return RecallResult(returned: returned, offSpace: offSpace, permission: permission,
                                unavailable: unavailable, mainFailure: failure, focused: false)
        }
        try Task.checkCancellation()
        let raised = focus(window, in: app)
        // 后台 App 也可能报告自己的焦点窗。等系统完成跨应用激活，再核对两端。
        for attempt in 0...5 {
            try Task.checkCancellation()
            if raised, NSWorkspace.shared.frontmostApplication?.processIdentifier == window.pid,
               app.child(kAXFocusedWindowAttribute).map({ CFEqual($0, window.element) }) == true {
                return RecallResult(returned: returned + 1, offSpace: offSpace, permission: permission,
                                    unavailable: unavailable, mainFailure: nil, focused: true)
            }
            if attempt < 5 { try await Task.sleep(for: .milliseconds(25)) }
        }
        return RecallResult(returned: returned, offSpace: offSpace, permission: permission,
                            unavailable: unavailable, mainFailure: nil, focused: false)
    }

    private static func failure(for availability: WindowAvailability) -> RecallFailure? {
        switch availability {
        case .available: nil
        case .offSpace: .offSpace
        case .permission: .permission
        case .unavailable: .unavailable
        }
    }
}
