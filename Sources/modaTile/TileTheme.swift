import AppKit
import ModaDesign
import SwiftUI

enum TileTheme {
    private static func srgb(_ hex: UInt32, alpha: CGFloat = 1) -> NSColor {
        NSColor(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha
        )
    }

    // Unified secondary companion accent for paired/multi-zone layouts (eliminates split teals).
    static let nsCompanion = ModaTheme.dynamicNSColor(
        name: "TileTheme.companion",
        light: srgb(0x0A7D7D),
        dark: srgb(0x36C2C2),
        lightHighContrast: srgb(0x065A5A),
        darkHighContrast: srgb(0x63DBDB)
    )

    static let companion = Color(nsColor: nsCompanion)

    static let nsPreviewFillPrimary = ModaTheme.dynamicNSColor(
        name: "TileTheme.previewFillPrimary",
        light: srgb(0x515ADD, alpha: 0.08),
        dark: srgb(0x6E78FF, alpha: 0.14),
        lightHighContrast: srgb(0x3B44C9, alpha: 0.14),
        darkHighContrast: srgb(0x8E97FF, alpha: 0.22)
    )

    static let nsPreviewBorderPrimary = ModaTheme.dynamicNSColor(
        name: "TileTheme.previewBorderPrimary",
        light: srgb(0x515ADD, alpha: 0.65),
        dark: srgb(0x6E78FF, alpha: 0.65),
        lightHighContrast: srgb(0x3B44C9, alpha: 0.90),
        darkHighContrast: srgb(0x8E97FF, alpha: 0.90)
    )

    static let nsPreviewFillCompanion = ModaTheme.dynamicNSColor(
        name: "TileTheme.previewFillCompanion",
        light: srgb(0x0A7D7D, alpha: 0.08),
        dark: srgb(0x36C2C2, alpha: 0.14),
        lightHighContrast: srgb(0x065A5A, alpha: 0.14),
        darkHighContrast: srgb(0x63DBDB, alpha: 0.22)
    )

    static let nsPreviewBorderCompanion = ModaTheme.dynamicNSColor(
        name: "TileTheme.previewBorderCompanion",
        light: srgb(0x0A7D7D, alpha: 0.65),
        dark: srgb(0x36C2C2, alpha: 0.65),
        lightHighContrast: srgb(0x065A5A, alpha: 0.90),
        darkHighContrast: srgb(0x63DBDB, alpha: 0.90)
    )

    // 每组小格的底板，看起来像一块小屏幕。
    static let nsPalettePlate = ModaTheme.dynamicNSColor(
        name: "TileTheme.palettePlate",
        light: srgb(0xFFFFFF, alpha: 0.62),
        dark: srgb(0xFFFFFF, alpha: 0.06),
        lightHighContrast: srgb(0xFFFFFF, alpha: 0.90),
        darkHighContrast: srgb(0x000000, alpha: 0.40)
    )

    static let nsPalettePlateBorder = ModaTheme.dynamicNSColor(
        name: "TileTheme.palettePlateBorder",
        light: srgb(0x000000, alpha: 0.12),
        dark: srgb(0xFFFFFF, alpha: 0.16),
        lightHighContrast: srgb(0x000000, alpha: 0.45),
        darkHighContrast: srgb(0xFFFFFF, alpha: 0.50)
    )

    static let nsPaletteTileInactive = ModaTheme.dynamicNSColor(
        name: "TileTheme.paletteTileInactive",
        light: srgb(0x000000, alpha: 0.14),
        dark: srgb(0xFFFFFF, alpha: 0.18),
        lightHighContrast: srgb(0x000000, alpha: 0.26),
        darkHighContrast: srgb(0xFFFFFF, alpha: 0.30)
    )
}
