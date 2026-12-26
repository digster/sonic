import AppKit
import Foundation
import SwiftUI
import Testing

@testable import Sonic

/// The palettes are the plan's (fixtures/themes), text can be read in every theme,
/// and the choice is kept.
@MainActor
@Suite("Themes")
struct ThemeTests {
    private struct Fixture: Decodable {
        struct Entry: Decodable {
            let name: String
            let light: [String: String]
            let dark: [String: String]
        }
        let palettes: [Entry]
    }

    @Test("the palettes are the plan's")
    func palettesArePlans() throws {
        let root = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../..")
        let data = try Data(contentsOf: root.appending(path: "fixtures/themes/palettes.json"))
        let entries = try JSONDecoder().decode(Fixture.self, from: data).palettes
        #expect(entries.map(\.name) == PaletteName.allCases.map(\.rawValue))
        for (palette, entry) in zip(PaletteName.allCases, entries) {
            #expect(colors(palette.light) == entry.light, "\(entry.name) light")
            #expect(colors(palette.dark) == entry.dark, "\(entry.name) dark")
        }
    }

    /// Every field of a palette by its name, as the file writes colours.
    private func colors(_ palette: Palette) -> [String: String] {
        var colors: [String: String] = [:]
        for (name, value) in Mirror(reflecting: palette).children {
            if let name, let hex = value as? UInt32 { colors[name] = String(format: "#%06X", hex) }
        }
        return colors
    }

    private func luminance(_ hex: UInt32) -> Double {
        func linear(_ shift: UInt32) -> Double {
            let channel = Double(hex >> shift & 0xFF) / 255
            return channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(16) + 0.7152 * linear(8) + 0.0722 * linear(0)
    }

    private func contrast(_ a: UInt32, _ b: UInt32) -> Double {
        let (x, y) = (luminance(a), luminance(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    @Test("links and buttons can be read in every theme, on black too")
    func contrastIsEnough() {
        for name in PaletteName.allCases {
            for palette in [name.light, name.dark] {
                for surface in [palette.background, palette.surface, palette.raised] {
                    #expect(contrast(palette.accent, surface) >= 4.5, "\(name)")
                }
                #expect(contrast(palette.onAccent, palette.accent) >= 4.5, "\(name)")
            }
            #expect(contrast(name.dark.accent, 0) >= 4.5, "\(name)")
        }
    }

    @Test("the page is solid when asked to be, with true black, and with Reduce Transparency")
    func pageOpacity() throws {
        let suite = "sonic-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let look = Appearance(defaults: defaults)
        func opacity(dark: Bool, reduced: Bool = false) -> Double {
            look.pageOpacity(dark: dark, reducesTransparency: reduced)
        }
        look.transparency = 0
        #expect(opacity(dark: false) == 1 && opacity(dark: true) == 1)
        look.transparency = 1
        #expect(opacity(dark: false) == Appearance.clearestPage && opacity(dark: true) == Appearance.clearestPage)
        #expect(opacity(dark: false, reduced: true) == 1 && opacity(dark: true, reduced: true) == 1)
        look.trueBlack = true
        #expect(opacity(dark: true) == 1)
        #expect(opacity(dark: false) == Appearance.clearestPage)
    }

    /// The greys are what the window's material makes of a black desktop in light mode and of a
    /// white one in dark mode, measured on macOS 27.3.
    @Test("text can be read in the clearest window, whatever is behind it")
    func clearestIsReadable() {
        func mixed(_ page: UInt32, over grey: Double) -> Double {
            let green = Double(page >> 8 & 0xFF)
            return green * Appearance.clearestPage + grey * (1 - Appearance.clearestPage)
        }
        func shade(_ level: Double) -> UInt32 {
            let channel = UInt32(level.rounded())
            return channel << 16 | channel << 8 | channel
        }
        // The system's pages, and every palette's. Its text is 85 % black or white.
        for page in [0xFFFFFF] + PaletteName.allCases.map(\.light.background) {
            let ground = mixed(page, over: 133)
            #expect(contrast(shade(ground * 0.15), shade(ground)) >= 4.5, "light \(String(page, radix: 16))")
        }
        for page in [0x1E1E1E] + PaletteName.allCases.map(\.dark.background) {
            let ground = mixed(page, over: 159)
            let text = shade(ground * 0.15 + 255 * 0.85)
            #expect(contrast(text, shade(ground)) >= 4.5, "dark \(String(page, radix: 16))")
        }
    }

    @Test("the choice is kept, and one this version does not know is the system's")
    func choiceIsKept() throws {
        let suite = "sonic-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = Appearance(defaults: defaults)
        #expect(first.theme == .system && !first.trueBlack && !first.compactLists)
        #expect(first.transparency == 0.5)
        #expect(first.background(dark: true) == nil && first.accent(dark: false) == nil)
        first.theme = .palette(.moss)
        first.trueBlack = true
        first.compactLists = true
        first.transparency = 0
        let second = Appearance(defaults: defaults)
        #expect(second.theme == .palette(.moss) && second.trueBlack && second.compactLists)
        // Solid is a choice, not the lack of one.
        #expect(second.transparency == 0)
        defaults.set(7.0, forKey: "look.transparency")
        #expect(Appearance(defaults: defaults).transparency == 1)
        // Black takes the dark page's place, never the light one's.
        #expect(second.background(dark: true) == .black)
        #expect(second.background(dark: false) == Color(hex: PaletteName.moss.light.background))
        second.theme = .system
        #expect(Appearance(defaults: defaults).theme == .system)
        defaults.set("sepia", forKey: "look.theme")
        #expect(Appearance(defaults: defaults).theme == .system)
    }
}
