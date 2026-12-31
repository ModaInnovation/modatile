import AppKit
import ModaHotKey
import ModaPermissions
import Testing
@testable import modaTile

struct LayoutTests {
    private let primary = Display(id: 1, frame: CGRect(x: 0, y: 0, width: 2560, height: 1440),
        visible: CGRect(x: 0, y: 63, width: 2560, height: 1347), primaryTop: 1440)
    private let second = Display(id: 2, frame: CGRect(x: -1512, y: 640, width: 1512, height: 982),
        visible: CGRect(x: -1512, y: 640, width: 1512, height: 945), primaryTop: 1440)

    @Test func testComplementaryPositions() throws {
        for display in [primary, second] {
            for gap in [CGFloat(0), 1, 10, 21, 32] {
                let bounds = display.workArea
                let expected = bounds.insetBy(dx: gap, dy: gap)
                for tile in Tile.allCases {
                    let position = tile.frame(in: bounds, gap: gap)
                    #expect(expected.contains(position))
                    #expect(position.integral == position)
                    #expect(position.width > 0 && position.height > 0)
                    if let pair = tile.pair {
                        #expect(pair.pair == tile)
                        let other = pair.frame(in: bounds, gap: gap)
                        #expect(position.union(other) == expected)
                        if tile.stacked {
                            #expect(position.height + other.height + gap == expected.height)
                        } else {
                            #expect(position.width + other.width + gap == expected.width)
                        }
                    }
                }
                #expect(Tile.fill.frame(in: bounds, gap: gap) == expected)
                let centered = Tile.center.frame(in: bounds, gap: gap)
                #expect(abs(centered.midX - expected.midX) <= 1)
                #expect(abs(centered.midY - expected.midY) <= 1)
                #expect(abs(centered.width - (expected.width * 0.70).rounded()) <= 1)
                #expect(abs(centered.height - (expected.height * 0.80).rounded()) <= 1)
                let tl = Tile.topLeft.frame(in: bounds, gap: gap)
                let br = Tile.bottomRight.frame(in: bounds, gap: gap)
                #expect(tl.maxX + gap == br.minX)
                #expect(tl.maxY + gap == br.minY)
                let t1 = Tile.firstThird.frame(in: bounds, gap: gap)
                let t2 = Tile.centerThird.frame(in: bounds, gap: gap)
                let t3 = Tile.lastThird.frame(in: bounds, gap: gap)
                #expect(t1.maxX + gap == t2.minX)
                #expect(t2.maxX + gap == t3.minX)
                #expect(t1.union(t2).union(t3) == expected)
            }
        }
    }

    @Test func testSameCoordinateSystemForPreviewAndPlacement() {
        #expect(second.workArea == CGRect(x: -1512, y: -145, width: 1512, height: 945))
        #expect(primary.workArea == CGRect(x: 0, y: 30, width: 2560, height: 1347))
        for display in [primary, second] {
            for tile in Tile.allCases {
                let ax = tile.frame(in: display.workArea, gap: 9)
                #expect(display.flipped(display.flipped(ax)) == ax)
                #expect(Display.containing(ax, in: [primary, second]) == display)
            }
        }
        let spanning = CGRect(x: -200, y: 200, width: 800, height: 600)
        #expect(Display.containing(spanning, in: [second, primary]) == primary)
    }

    @Test func displayIdentitySurvivesReconnect() {
        let connected = Display(id: 41, frame: primary.frame, visible: primary.visible, primaryTop: primary.primaryTop,
                                key: "display-uuid", model: "external")
        let reconnected = Display(id: 99, frame: primary.frame, visible: primary.visible, primaryTop: primary.primaryTop,
                                  key: "display-uuid", model: "external")
        let replacement = Display(id: 41, frame: primary.frame, visible: primary.visible, primaryTop: primary.primaryTop,
                                  key: "other-uuid", model: "external")
        let resized = Display(id: 99, frame: primary.frame.insetBy(dx: 0, dy: 20),
                              visible: primary.visible.insetBy(dx: 0, dy: 20), primaryTop: primary.primaryTop,
                              key: "display-uuid", model: "external")
        #expect(reconnected.hasSameIdentity(as: connected))
        #expect([reconnected].containsDisplay(connected))
        #expect(!replacement.hasSameIdentity(as: connected))
        #expect(!resized.hasSameGeometry(as: connected))
        #expect(![resized].containsDisplay(connected, sameGeometry: true))
    }

    @Test func testPalette() {
        let geometry = PaletteGeometry(width: 494)
        #expect(Tile.groups.flatMap { $0 } == Tile.allCases.filter { $0 != .center })
        #expect(Tile.allCases.count == 17)
        let portrait = PaletteGeometry(width: 588, portrait: true)
        #expect(portrait.groups.first == [.top, .bottom])
        #expect(portrait.hit(CGPoint(x: 42, y: 60)) == .bottom)
        #expect(Tile.fill.neighbor(.right, portrait: true) == .top)
        for (index, tiles) in Tile.groups.enumerated() {
            for tile in tiles {
                let shape = tile.frame(in: geometry.group(index), gap: 3)
                #expect(geometry.hit(CGPoint(x: shape.midX, y: shape.midY)) == tile)
            }
        }
        #expect(geometry.hit(CGPoint(x: 24, y: 88)) == nil)
        for point in [CGPoint(x: -1512, y: 1590), CGPoint(x: -8, y: 641), CGPoint(x: -505, y: 910)] {
            let panel = second.panelFrame(near: point, size: geometry.size)
            #expect(second.visible.contains(panel))
            #expect(!panel.contains(point))
        }
    }

    @Test func testArrowNavigation() {
        #expect(Tile.left.neighbor(.right) == .right)
        #expect(Tile.topRight.neighbor(.down) == .bottomRight)
        #expect(Tile.bottomLeft.neighbor(.up) == .topLeft)
        #expect(Tile.fill.neighbor(.right) == .left)
        var reached = Set([Tile.left])
        for _ in Tile.allCases {
            for tile in Array(reached) {
                for direction in [Direction.up, .down, .left, .right] { reached.insert(tile.neighbor(direction)) }
            }
        }
        #expect(reached == Set(Tile.allCases.filter { $0 != .center }))
        #expect(Tile.center.neighbor(.right) == .left)
    }

    @Test func testDragStrip() {
        for display in [primary, second] {
            for hasTemplate in [false, true] {
                let strip = PaletteGeometry(width: hasTemplate ? 682 : 588, style: .drag, boardCount: hasTemplate ? 1 : 0)
                let frame = display.dragPanelFrame(size: strip.size)
                #expect(display.visible.contains(frame))
                #expect(frame.midX == display.visible.midX)
                #expect(frame.maxY == display.visible.maxY)
                for (index, tiles) in strip.groups.enumerated() {
                    let group = strip.group(index)
                    if hasTemplate { #expect(!group.intersects(strip.templateFrame(0))) }
                    for tile in tiles {
                        let rect = tile.frame(in: group, gap: 3)
                        #expect(strip.hit(CGPoint(x: rect.midX, y: rect.midY)) == tile)
                    }
                    #expect(strip.hit(CGPoint(x: group.midX, y: 80)) == nil)
                }
            }
        }
        // Groups must read as units: the gap between them is several times the gap inside one.
        for style in [PaletteGeometry.Style.drag, .demo] {
            let full = StripContents().geometry(style: style, maxWidth: 1440, portrait: false)
            #expect(full.rows == 1)
            #expect(full.group(1).minX - full.group(0).maxX >= 12)
        }
        let demo = PaletteGeometry(width: 354, style: .demo)
        for (index, tiles) in demo.groups.enumerated() {
            for tile in tiles {
                let rect = tile.frame(in: demo.group(index), gap: 3)
                #expect(demo.hit(CGPoint(x: rect.midX, y: rect.midY)) == tile)
            }
        }
    }

    @Test func testResizeConstraints() {
        let area = primary.workArea
        let target = Tile.bottomRight.frame(in: area, gap: 10)
        let constrained = CGSize(width: 1348, height: 781)
        let origin = WindowService.alignedOrigin(size: constrained, target: target, tile: .bottomRight, area: area)
        #expect(origin.x + constrained.width == area.maxX - 10)
        #expect(origin.y + constrained.height == area.maxY - 10)
        #expect(WindowService.alignedOrigin(size: CGSize(width: 4000, height: 2000), target: target,
                                           tile: .bottomRight, area: area) == area.origin)
    }

    @Test func testDragMustMoveWindow() {
        let frame = CGRect(x: 80, y: 70, width: 620, height: 400)
        let origin = DragOrigin(frame: frame, point: CGPoint(x: 210, y: 92))
        let pointer = CGPoint(x: 260, y: 122)
        #expect(!origin.moved(to: frame, pointer: pointer))
        #expect(!origin.moved(to: frame.insetBy(dx: 2, dy: 1), pointer: pointer))
        #expect(!origin.moved(to: frame.offsetBy(dx: -30, dy: 0), pointer: pointer))
        #expect(origin.moved(to: frame.offsetBy(dx: 49, dy: 29), pointer: pointer))
        #expect(!DragOrigin(frame: frame, point: CGPoint(x: 140, y: 290)).onTitleBar)
        #expect(DragOrigin(frame: frame, point: CGPoint(x: 120, y: 290)).inLeftSidebar)
        #expect(!DragOrigin(frame: frame, point: CGPoint(x: 220, y: 290)).inLeftSidebar)
        #expect(Trigger.shift.held([.shift, .capsLock]))
        #expect(Trigger.automatic.held([]))
        #expect(Trigger.automatic.held(.shift))
        #expect(!Trigger.automatic.held(.option))
        #expect(!Trigger.shift.held([]))
        #expect(!Trigger.off.held([]))
        #expect(!Trigger.shift.held([.option, .shift]))
        #expect(!Trigger.off.held([]))
    }

    @Test func testMinimumSizeCanBlockPairing() {
        let area = second.workArea
        let placed = Tile.wideLeft.frame(in: area, gap: 10)
        #expect(Tile.narrowRight.fits(beside: placed, in: area, gap: 10))
        let clamped = CGRect(x: placed.minX, y: placed.minY, width: placed.width + 40, height: placed.height)
        #expect(!Tile.narrowRight.fits(beside: clamped, in: area, gap: 10))
        let left = Tile.left.frame(in: area, gap: 0)
        #expect(Tile.right.fits(beside: left, in: area, gap: 0))
    }

    @Test func measuredWindowLimits() throws {
        let first = CGSize(width: 720, height: 180), second = CGSize(width: 500, height: 180)
        for (width, leading) in [(1530, 1000), (1512, 982), (1440, 910), (1280, 750), (1200, 1180)] {
            let area = CGRect(x: -960, y: -145, width: width, height: 760)
            for tile in [Tile.wideLeft, .wideRight] {
                let split = try #require(Split.plan(tile: tile, area: area, gap: 10, first: first, second: second))
                #expect(split.tile.stacked == (width == 1200))
                #expect(split.first.width == CGFloat(leading))
                #expect(split.second.width == (width == 1200 ? 1180 : 500))
                #expect(split.first.height == (width == 1200 ? 365 : 740))
                #expect(split.accepts(split.first, split.second, in: area, gap: 10))
                let shifted = split.second.offsetBy(dx: tile.rightAligned ? 6 : -6, dy: 0)
                #expect(!split.accepts(split.first, shifted, in: area, gap: 10))
            }
        }
        let small = CGRect(x: 0, y: 0, width: 1200, height: 360)
        #expect(Split.plan(tile: .left, area: small, gap: 10, first: first, second: second) == nil)
    }

    @Test func testAccessAndDefaults() {
        #expect(AccessibilityAccess.resolve(trusted: true, allApps: false) == .limited)
        #expect(AccessibilityAccess.resolve(trusted: true, allApps: nil) == .full)
        #expect(AccessibilityAccess.resolve(trusted: false, allApps: false) == .basic)
        #expect(Action.layout.standard.display == "⌃⌥T")
        #expect(Action.undo.standard.display == "⌃⌥Z")
        #expect(Action.recall.standard.display == "⌃⌥R")
        #expect(Action.leftHalf.standard.display == "⌃⌥←")
        #expect(Action.rightHalf.standard.display == "⌃⌥→")
        #expect(Action.topHalf.standard.display == "⌃⌥↑")
        #expect(Action.bottomHalf.standard.display == "⌃⌥↓")
        #expect(Action.fill.standard.display == "⌃⌥↩")
        #expect(Action.center.standard.display == "⌃⌥C")
        #expect(Action.topLeft.standard.display == "⌃⌥U")
        #expect(Action.topRight.standard.display == "⌃⌥I")
        #expect(Action.bottomLeft.standard.display == "⌃⌥J")
        #expect(Action.bottomRight.standard.display == "⌃⌥K")
        #expect(Action.previousDisplay.standard.display == "⌃⌥⌘←")
        #expect(Action.nextDisplay.standard.display == "⌃⌥⌘→")
        #expect(Action.restore.standard.display == "⌃⌥⌫")
        let grouped = ShortcutGroup.allCases.flatMap(\.actions)
        #expect(grouped.count == Action.allCases.count)
        #expect(Set(grouped) == Set(Action.allCases))
        #expect(Set(Action.allCases.map(\.standard.id)).count == Action.allCases.count)
    }
}
