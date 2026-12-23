import SwiftUI

/// A theme's colours for one mode, by what they are for (fixtures/themes), as
/// 0xRRGGBB.
struct Palette: Equatable {
    let background: UInt32
    let surface: UInt32
    let raised: UInt32
    let ink: UInt32
    let secondaryInk: UInt32
    let line: UInt32
    let accent: UInt32
    let onAccent: UInt32
    let softAccent: UInt32
    let onSoftAccent: UInt32
    let tint: UInt32
    let onTint: UInt32
}

/// The plan's six palettes. fixtures/themes/palettes.json has the same values;
/// `ThemeTests` compares them.
enum PaletteName: String, CaseIterable, Identifiable {
    case tide, ember, ink, plum, moss, graphite

    var id: Self { self }

    var light: Palette {
        switch self {
        case .tide:
            Palette(
                background: 0xF4F8F6, surface: 0xE6EEEA, raised: 0xD5E1DC, ink: 0x121B18, secondaryInk: 0x51605B,
                line: 0xC5D0CB, accent: 0x0A6A5C, onAccent: 0xFFFFFF, softAccent: 0xBFE9DF, onSoftAccent: 0x04261F,
                tint: 0xB4472A, onTint: 0xFFFFFF)
        case .ember:
            Palette(
                background: 0xF7F5F2, surface: 0xECE8E2, raised: 0xDDD7CE, ink: 0x1E1A16, secondaryInk: 0x655D53,
                line: 0xD0C9BE, accent: 0x974608, onAccent: 0xFFFFFF, softAccent: 0xFBDCB0, onSoftAccent: 0x3B1D02,
                tint: 0xB4472A, onTint: 0xFFFFFF)
        case .ink:
            Palette(
                background: 0xF5F6FA, surface: 0xE7E9F2, raised: 0xD6D9E8, ink: 0x14172A, secondaryInk: 0x535873,
                line: 0xC6CADB, accent: 0x3346C4, onAccent: 0xFFFFFF, softAccent: 0xD6DCFF, onSoftAccent: 0x0A1250,
                tint: 0xB4472A, onTint: 0xFFFFFF)
        case .plum:
            Palette(
                background: 0xF9F5F8, surface: 0xEEE6EC, raised: 0xE0D3DC, ink: 0x20141D, secondaryInk: 0x675566,
                line: 0xD4C6D0, accent: 0x9B2F76, onAccent: 0xFFFFFF, softAccent: 0xF6D3E8, onSoftAccent: 0x3D0A2C,
                tint: 0xB4472A, onTint: 0xFFFFFF)
        case .moss:
            Palette(
                background: 0xF6F7F1, surface: 0xE9ECDF, raised: 0xD9DEC9, ink: 0x1A1D12, secondaryInk: 0x5A604A,
                line: 0xCBD0B9, accent: 0x4B6715, onAccent: 0xFFFFFF, softAccent: 0xD9EBB0, onSoftAccent: 0x172204,
                tint: 0xB4472A, onTint: 0xFFFFFF)
        case .graphite:
            Palette(
                background: 0xF6F7F8, surface: 0xE9EBED, raised: 0xD9DCDF, ink: 0x15181B, secondaryInk: 0x555B62,
                line: 0xC9CDD2, accent: 0x1F2328, onAccent: 0xFFFFFF, softAccent: 0xDFE2E6, onSoftAccent: 0x111417,
                tint: 0xB4472A, onTint: 0xFFFFFF)
        }
    }

    var dark: Palette {
        switch self {
        case .tide:
            Palette(
                background: 0x0D1412, surface: 0x18211E, raised: 0x26332E, ink: 0xE2E9E6, secondaryInk: 0x9FADA8,
                line: 0x34413C, accent: 0x63D3BC, onAccent: 0x00382F, softAccent: 0x0B4D43, onSoftAccent: 0xBFE9DF,
                tint: 0xF2987A, onTint: 0x3D1206)
        case .ember:
            Palette(
                background: 0x141110, surface: 0x201C19, raised: 0x312B26, ink: 0xECE6DF, secondaryInk: 0xB0A698,
                line: 0x40382F, accent: 0xF5A54A, onAccent: 0x3B1D02, softAccent: 0x6A3906, onSoftAccent: 0xFDE3C0,
                tint: 0xF2987A, onTint: 0x3D1206)
        case .ink:
            Palette(
                background: 0x0E101A, surface: 0x181B29, raised: 0x272B3F, ink: 0xE3E5F2, secondaryInk: 0xA1A6C2,
                line: 0x353A52, accent: 0x9DAAFF, onAccent: 0x0B1566, softAccent: 0x25318C, onSoftAccent: 0xDBE0FF,
                tint: 0xF2987A, onTint: 0x3D1206)
        case .plum:
            Palette(
                background: 0x150F14, surface: 0x221921, raised: 0x342634, ink: 0xEEE3EB, secondaryInk: 0xB5A3B2,
                line: 0x43343F, accent: 0xF29AC9, onAccent: 0x4A0F33, softAccent: 0x6D1D51, onSoftAccent: 0xFBD8EC,
                tint: 0xF2987A, onTint: 0x3D1206)
        case .moss:
            Palette(
                background: 0x11130C, surface: 0x1B1E14, raised: 0x2B2F20, ink: 0xE7EAD9, secondaryInk: 0xA9AE96,
                line: 0x3A3F2C, accent: 0xB5D66B, onAccent: 0x213005, softAccent: 0x3A5010, onSoftAccent: 0xDCEFB4,
                tint: 0xF2987A, onTint: 0x3D1206)
        case .graphite:
            Palette(
                background: 0x101214, surface: 0x1A1D20, raised: 0x2A2E33, ink: 0xE6E8EA, secondaryInk: 0xA2A8AF,
                line: 0x373C42, accent: 0xF0F2F4, onAccent: 0x111417, softAccent: 0x33383E, onSoftAccent: 0xF0F2F4,
                tint: 0xF2987A, onTint: 0x3D1206)
        }
    }
}
