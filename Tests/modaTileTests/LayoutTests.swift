import AppKit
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
                        #expect(position.width + other.width + gap == expected.width)
                    }
                }
                #expect(Tile.fill.frame(in: bounds, gap: gap) == expected)
                let tl = Tile.topLeft.frame(in: bounds, gap: gap)
                let br = Tile.bottomRight.frame(in: bounds, gap: gap)
                #expect(tl.maxX + gap == br.minX)
                #expect(tl.maxY + gap == br.minY)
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

    @Test func testPalette() {
        let geometry = PaletteGeometry(width: 494)
        #expect(Tile.groups.flatMap { $0 } == Tile.allCases)
        #expect(Tile.allCases.count == 11)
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
        #expect(reached == Set(Tile.allCases))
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
        #expect(Trigger.shift.held([.shift, .capsLock]))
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

    @Test func testAccessAndDefaults() {
        #expect(WindowAccess.resolve(trusted: true, allApps: false) == .limited)
        #expect(WindowAccess.resolve(trusted: true, allApps: nil) == .full)
        #expect(WindowAccess.resolve(trusted: false, allApps: false) == .basic)
        #expect(Action.layout.standard.display == "⌃⌥T")
        #expect(Action.undo.standard.display == "⌃⌥Z")
    }
}
