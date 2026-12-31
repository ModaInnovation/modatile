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
    static let seamTolerance: CGFloat = 2

    private static func hasNeighbor(
        on side: SeamSide,
        of display: Display,
        at coord: CGFloat,
        in screens: [Display]
    ) -> Bool {
        let frame = display.frame
        let tol = seamTolerance
        return screens.contains { other in
            guard !other.hasSameIdentity(as: display) else { return false }
            let o = other.frame
            switch side {
            case .left:
                return abs(o.maxX - frame.minX) <= tol && coord >= o.minY - tol && coord <= o.maxY + tol
            case .right:
                return abs(o.minX - frame.maxX) <= tol && coord >= o.minY - tol && coord <= o.maxY + tol
            case .top:
                return abs(o.minY - frame.maxY) <= tol && coord >= o.minX - tol && coord <= o.maxX + tol
            case .bottom:
                return abs(o.maxY - frame.minY) <= tol && coord >= o.minX - tol && coord <= o.maxX + tol
            }
        }
    }

    private enum SeamSide {
        case left, right, top, bottom
    }

    // 布局条与屏幕边缘同时可用：条的正上方（菜单栏一带）仍归布局条，两侧才算边缘。
    static func edgeTile(_ hit: EdgeSnapZone?, at pointer: CGPoint, besideStrip strip: CGRect) -> Tile? {
        guard case .tile(let tile) = hit else { return nil }
        let aboveStrip = pointer.x >= strip.minX && pointer.x <= strip.maxX && pointer.y >= strip.minY
        return aboveStrip ? nil : tile
    }

    static func zone(
        for pointer: CGPoint,
        in display: Display,
        screens: [Display] = [],
        stripWidth: CGFloat = 588,
        hasStripContents: Bool = true
    ) -> EdgeSnapZone? {
        guard display.holds(pointer) else { return nil }
        let visible = display.visible

        let leftSeam = hasNeighbor(on: .left, of: display, at: pointer.y, in: screens)
        let rightSeam = hasNeighbor(on: .right, of: display, at: pointer.y, in: screens)
        let topSeam = hasNeighbor(on: .top, of: display, at: pointer.x, in: screens)
        let bottomSeam = hasNeighbor(on: .bottom, of: display, at: pointer.x, in: screens)

        // Corners take precedence over side and top edges, unless touching an internal seam.
        if pointer.x <= visible.minX + cornerSize && pointer.y >= visible.maxY - cornerSize {
            return (leftSeam || topSeam) ? nil : .tile(.topLeft)
        }
        if pointer.x >= visible.maxX - cornerSize && pointer.y >= visible.maxY - cornerSize {
            return (rightSeam || topSeam) ? nil : .tile(.topRight)
        }
        if pointer.x <= visible.minX + cornerSize && pointer.y <= visible.minY + cornerSize {
            return (leftSeam || bottomSeam) ? nil : .tile(.bottomLeft)
        }
        if pointer.x >= visible.maxX - cornerSize && pointer.y <= visible.minY + cornerSize {
            return (rightSeam || bottomSeam) ? nil : .tile(.bottomRight)
        }

        // Top edge (40pt hot zone including menu bar area above visible.maxY).
        if pointer.y >= visible.maxY - topHotZone {
            if topSeam { return nil }
            let maxCenterHalf = max(0, (visible.width - cornerSize * 2) * 0.30)
            let centerHalf = min(max(stripWidth * 0.35, 140), maxCenterHalf)
            if hasStripContents && abs(pointer.x - visible.midX) <= centerHalf {
                return .stripDock
            }
            return .tile(.fill)
        }

        // Left / right edges (12pt).
        if pointer.x <= visible.minX + edgeThreshold {
            return leftSeam ? nil : .tile(.left)
        }
        if pointer.x >= visible.maxX - edgeThreshold {
            return rightSeam ? nil : .tile(.right)
        }
        // Bottom edge (12pt, including Dock band below visible.minY) unless touching an internal seam.
        if pointer.y <= visible.minY + edgeThreshold {
            return bottomSeam ? nil : .tile(.bottom)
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
