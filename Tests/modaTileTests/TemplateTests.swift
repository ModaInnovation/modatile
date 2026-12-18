import AppKit
import Testing
@testable import modaTile

struct TemplateTests {
    let area = CGRect(x: -1440, y: -360, width: 1430, height: 1030)

    @Test func nestedProportions() {
        let geometry = Template.development.geometry(in: area, gap: 10)
        #expect(geometry.fits)
        #expect(geometry.cells.map(\.frame) == [
            CGRect(x: -1430, y: -350, width: 980, height: 1010),
            CGRect(x: -440, y: -350, width: 420, height: 400),
            CGRect(x: -440, y: 60, width: 420, height: 600),
        ])
        for gap: CGFloat in [0, 1, 10, 32] {
            let frames = Template.development.geometry(in: area, gap: gap).cells.map(\.frame)
            #expect(frames[0].maxX + gap == frames[1].minX)
            #expect(frames[1].maxY + gap == frames[2].minY)
            #expect(frames[2].maxY == area.maxY - gap)
        }
    }

    @Test func fixedTrailingAndSwap() {
        var layout = Template.development
        layout.cuts[""] = Partition(axis: .columns, unit: .second, value: 480)
        for width in [800, 1280, 2560] {
            let area = CGRect(x: 0, y: 0, width: width, height: 780)
            #expect(layout.geometry(in: area, gap: 10).cells[1].frame.width == 480)
        }
        let original = layout
        layout.swap("")
        #expect(layout.cuts["0"]?.value == 40)
        #expect(layout.geometry(in: area, gap: 10).cells[0].frame.width == 480)
        layout.swap("")
        #expect(layout == original)
        layout.merge("1")
        #expect(layout.cuts.count == 1)
        #expect(!layout.geometry(in: CGRect(x: 0, y: 0, width: 510, height: 600), gap: 10).fits)
        layout.merge("")
        #expect(layout.cuts.isEmpty)
    }

    @Test @MainActor func localTemplates() throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let templates = Templates(defaults: defaults)
        templates.add(copy: true)
        templates.active.name = "My layout"
        templates.active.swap("")
        let reopened = Templates(defaults: defaults)
        #expect(reopened.saved == templates.saved)
        #expect(reopened.active == templates.active)
        reopened.delete()
        #expect(reopened.active == .development)
    }
}
