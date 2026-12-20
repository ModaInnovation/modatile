import AppKit
import Foundation

struct TileCycleState {
    enum Side: Equatable, Sendable {
        case left
        case right

        var sequence: [Tile] {
            switch self {
            case .left: [.left, .wideLeft, .narrowLeft]
            case .right: [.right, .wideRight, .narrowRight]
            }
        }
    }

    static let timeout: TimeInterval = 1.5

    private var lastSide: Side?
    private var lastWindowKey: String?
    private var lastTimestamp: Date?
    private var stepIndex = 0

    mutating func next(side: Side, windowKey: String, now: Date = Date()) -> Tile {
        let withinWindow = lastTimestamp.map { now.timeIntervalSince($0) >= 0 && now.timeIntervalSince($0) < Self.timeout } ?? false
        if lastSide == side, lastWindowKey == windowKey, withinWindow {
            stepIndex = (stepIndex + 1) % side.sequence.count
        } else {
            stepIndex = 0
        }
        lastSide = side
        lastWindowKey = windowKey
        lastTimestamp = now
        return side.sequence[stepIndex]
    }

    mutating func reset() {
        lastSide = nil
        lastWindowKey = nil
        lastTimestamp = nil
        stepIndex = 0
    }
}

enum EdgeSnapZone: Equatable {
    case tile(Tile)
    case stripDock
}

enum EdgeSnapDetector {
    static let edgeThreshold: CGFloat = 12
    static let cornerSize: CGFloat = 48
    static let topHotZone: CGFloat = 40

    static func zone(
        for pointer: CGPoint,
        in display: Display,
        stripWidth: CGFloat = 588,
        hasStripContents: Bool = true
    ) -> EdgeSnapZone? {
        guard display.frame.contains(pointer) else { return nil }
        let visible = display.visible

        // Corners take precedence over side and top edges.
        if pointer.x <= visible.minX + cornerSize && pointer.y >= visible.maxY - cornerSize {
            return .tile(.topLeft)
        }
        if pointer.x >= visible.maxX - cornerSize && pointer.y >= visible.maxY - cornerSize {
            return .tile(.topRight)
        }
        if pointer.x <= visible.minX + cornerSize && pointer.y <= visible.minY + cornerSize {
            return .tile(.bottomLeft)
        }
        if pointer.x >= visible.maxX - cornerSize && pointer.y <= visible.minY + cornerSize {
            return .tile(.bottomRight)
        }

        // Top edge (40pt hot zone including menu bar area above visible.maxY).
        if pointer.y >= visible.maxY - topHotZone {
            let maxCenterHalf = max(0, (visible.width - cornerSize * 2) * 0.30)
            let centerHalf = min(max(stripWidth * 0.35, 140), maxCenterHalf)
            if hasStripContents && abs(pointer.x - visible.midX) <= centerHalf {
                return .stripDock
            }
            return .tile(.fill)
        }

        // Left / right edges (12pt).
        if pointer.x <= visible.minX + edgeThreshold {
            return .tile(.left)
        }
        if pointer.x >= visible.maxX - edgeThreshold {
            return .tile(.right)
        }

        return nil
    }
}

enum NativeTilingDetector {
    static let desktopSettingsURL = URL(string: "x-apple.systempreferences:com.apple.Desktop-Settings.extension")!

    static func isEdgeDragTilingEnabled(defaults: UserDefaults? = UserDefaults(suiteName: "com.apple.WindowManager")) -> Bool {
        guard let defaults else { return false }
        // On macOS 15+, EnableTilingByEdgeDrag defaults to true when absent.
        if let edge = defaults.object(forKey: "EnableTilingByEdgeDrag") as? Bool {
            return edge
        }
        if let topEdge = defaults.object(forKey: "EnableTopTilingByEdgeDrag") as? Bool {
            return topEdge
        }
        if #available(macOS 15.0, *) {
            return true
        }
        return false
    }

    @MainActor
    static func openSystemSettings() {
        NSWorkspace.shared.open(desktopSettingsURL)
    }
}
