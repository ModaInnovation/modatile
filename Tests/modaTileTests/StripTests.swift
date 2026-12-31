import AppKit
import Testing
@testable import modaTile

@MainActor struct StripTests {
    private let display = Display(id: 1, frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                                  visible: CGRect(x: 0, y: 0, width: 1440, height: 860), primaryTop: 900,
                                  key: "built-in", model: "Mac")

    @Test func persistenceAndReset() throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let store = Templates(defaults: defaults)
        func strip() -> StripContents {
            Templates(defaults: defaults).strip(on: display, screens: [display], gap: 10, separateSpaces: true)
        }
        #expect(strip().count == 8)
        store.stripSelection = StripSelection(presets: [.halves, .fill], templates: [store.active.id])
        store.active.name = "Renamed"
        store.add(copy: false)
        let saved = strip()
        #expect(saved.presets == [.halves, .fill])
        #expect(saved.boards.map(\.title) == ["Renamed"])
        #expect(saved.geometry(style: .drag, maxWidth: 1440, portrait: false).width == 336)
        store.stripSelection = StripSelection(presets: [])
        #expect(strip().count == 0)
        #expect(store.boards(on: display, screens: [display], gap: 10, separateSpaces: true).count == 2)
        store.stripSelection = nil
        #expect(strip().count == 8)
        #expect(strip().boards.first?.id == store.active.id)
    }

    @Test func selectedGroupTracksCurrentDisplay() throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let store = Templates(defaults: defaults)
        let external = Display(id: 2, frame: display.frame.offsetBy(dx: 1440, dy: 0),
                           visible: display.visible.offsetBy(dx: 1440, dy: 0), primaryTop: 900, key: "external", model: "Fold")
        let screens = [display, external]
        var group = DisplayGroup(name: "Office", screens: screens)
        group.slots[1].templateID = store.active.id
        store.groups = [group]
        store.stripSelection = StripSelection(presets: [], groups: [group.id])
        let reopened = Templates(defaults: defaults)
        #expect(reopened.strip(on: display, screens: [display], gap: 10, separateSpaces: true).count == 0)
        let laptop = reopened.strip(on: display, screens: screens, gap: 10, separateSpaces: true)
        let fold = reopened.strip(on: external, screens: screens, gap: 10, separateSpaces: true)
        #expect(laptop.boards.first?.zones.count == 1)
        #expect(fold.boards.first?.zones.count == 3)
        #expect(fold.boards.first?.zones.allSatisfy { $0.display == external } == true)
    }

    @Test func paletteTilesAreDrawnAboveBackdrop() throws {
        let contents = StripContents()
        let size = contents.geometry(style: .drag, maxWidth: 1440, portrait: false).size
        let view = PaletteView(frame: CGRect(origin: .zero, size: size))
        view.style = .drag
        view.contents = contents
        let tile = Tile.left.frame(in: view.geometry.group(0), gap: 3)
        func color() throws -> NSColor {
            let image = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: image)
            let scale = CGFloat(image.pixelsWide) / view.bounds.width
            return try #require(image.colorAt(x: Int(tile.midX * scale), y: Int(tile.midY * scale)))
        }
        let idle = try color()
        view.selected = .left
        #expect(try color() != idle)
    }

    @Test func highlightRepaintsWhileTheStripIsAlreadyVisible() {
        let contents = StripContents()
        let size = contents.geometry(style: .drag, maxWidth: 1440, portrait: false).size
        let view = PaletteView(frame: CGRect(origin: .zero, size: size))
        view.style = .drag
        view.contents = contents
        let window = NSPanel(contentRect: CGRect(origin: CGPoint(x: -4000, y: 0), size: size),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        // Reading needsDisplay back is unreliable, so count real repaints.
        var paints = 0
        let paint = view.canvas.paint
        view.canvas.paint = { paints += 1; paint?() }
        func settle() { RunLoop.main.run(until: Date().addingTimeInterval(0.2)) }
        settle()
        for next: Tile? in [.right, .topLeft, nil] {
            let before = paints
            view.selected = next
            settle()
            #expect(paints > before)
        }
    }

    @Test func templateOnlyAndWrappedHitTesting() {
        let second = Template(name: "Stack", cuts: ["": Partition(axis: .rows)])
        let boards = [Template.development, second].map { Board($0, on: display, gap: 10) }
        for presets: [LayoutPreset] in [[], [.fill, .stack], LayoutPreset.allCases] {
            let contents = StripContents(presets: presets, boards: boards)
            let geometry = contents.geometry(style: .drag, maxWidth: 320, portrait: true)
            let view = PaletteView(frame: CGRect(origin: .zero, size: geometry.size))
            view.style = .drag
            view.portrait = true
            view.contents = contents
            for index in boards.indices {
                let projection = view.projection(for: index)
                for (i, zone) in boards[index].zones.enumerated() {
                    let frame = projection.zone(zone.frame)
                    let point = CGPoint(x: frame.midX, y: frame.midY)
                    #expect(view.bounds.contains(frame))
                    #expect(view.zone(at: point) == ZoneIndex(board: index, zone: i))
                    #expect(view.geometry.hit(point) == nil)
                }
            }
            if presets.contains(.stack) { #expect(view.geometry.groups.first == [.top, .bottom]) }
        }
    }
}
