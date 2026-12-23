package io.github.digster.sonic.ui.theme

import androidx.compose.ui.graphics.Color

/** A theme's colours for one mode, by what they are for (fixtures/themes). */
internal data class Palette(
    val background: Color,
    val surface: Color,
    val raised: Color,
    val ink: Color,
    val secondaryInk: Color,
    val line: Color,
    val accent: Color,
    val onAccent: Color,
    val softAccent: Color,
    val onSoftAccent: Color,
    val tint: Color,
    val onTint: Color,
)

/** The plan's six palettes. fixtures/themes/palettes.json has the same values; `PalettesTest` compares them. */
internal object Palettes {
    val tideLight =
        Palette(
            background = Color(0xFFF4F8F6),
            surface = Color(0xFFE6EEEA),
            raised = Color(0xFFD5E1DC),
            ink = Color(0xFF121B18),
            secondaryInk = Color(0xFF51605B),
            line = Color(0xFFC5D0CB),
            accent = Color(0xFF0A6A5C),
            onAccent = Color(0xFFFFFFFF),
            softAccent = Color(0xFFBFE9DF),
            onSoftAccent = Color(0xFF04261F),
            tint = Color(0xFFB4472A),
            onTint = Color(0xFFFFFFFF),
        )

    val tideDark =
        Palette(
            background = Color(0xFF0D1412),
            surface = Color(0xFF18211E),
            raised = Color(0xFF26332E),
            ink = Color(0xFFE2E9E6),
            secondaryInk = Color(0xFF9FADA8),
            line = Color(0xFF34413C),
            accent = Color(0xFF63D3BC),
            onAccent = Color(0xFF00382F),
            softAccent = Color(0xFF0B4D43),
            onSoftAccent = Color(0xFFBFE9DF),
            tint = Color(0xFFF2987A),
            onTint = Color(0xFF3D1206),
        )

    val emberLight =
        Palette(
            background = Color(0xFFF7F5F2),
            surface = Color(0xFFECE8E2),
            raised = Color(0xFFDDD7CE),
            ink = Color(0xFF1E1A16),
            secondaryInk = Color(0xFF655D53),
            line = Color(0xFFD0C9BE),
            accent = Color(0xFF974608),
            onAccent = Color(0xFFFFFFFF),
            softAccent = Color(0xFFFBDCB0),
            onSoftAccent = Color(0xFF3B1D02),
            tint = Color(0xFFB4472A),
            onTint = Color(0xFFFFFFFF),
        )

    val emberDark =
        Palette(
            background = Color(0xFF141110),
            surface = Color(0xFF201C19),
            raised = Color(0xFF312B26),
            ink = Color(0xFFECE6DF),
            secondaryInk = Color(0xFFB0A698),
            line = Color(0xFF40382F),
            accent = Color(0xFFF5A54A),
            onAccent = Color(0xFF3B1D02),
            softAccent = Color(0xFF6A3906),
            onSoftAccent = Color(0xFFFDE3C0),
            tint = Color(0xFFF2987A),
            onTint = Color(0xFF3D1206),
        )

    val inkLight =
        Palette(
            background = Color(0xFFF5F6FA),
            surface = Color(0xFFE7E9F2),
            raised = Color(0xFFD6D9E8),
            ink = Color(0xFF14172A),
            secondaryInk = Color(0xFF535873),
            line = Color(0xFFC6CADB),
            accent = Color(0xFF3346C4),
            onAccent = Color(0xFFFFFFFF),
            softAccent = Color(0xFFD6DCFF),
            onSoftAccent = Color(0xFF0A1250),
            tint = Color(0xFFB4472A),
            onTint = Color(0xFFFFFFFF),
        )

    val inkDark =
        Palette(
            background = Color(0xFF0E101A),
            surface = Color(0xFF181B29),
            raised = Color(0xFF272B3F),
            ink = Color(0xFFE3E5F2),
            secondaryInk = Color(0xFFA1A6C2),
            line = Color(0xFF353A52),
            accent = Color(0xFF9DAAFF),
            onAccent = Color(0xFF0B1566),
            softAccent = Color(0xFF25318C),
            onSoftAccent = Color(0xFFDBE0FF),
            tint = Color(0xFFF2987A),
            onTint = Color(0xFF3D1206),
        )

    val plumLight =
        Palette(
            background = Color(0xFFF9F5F8),
            surface = Color(0xFFEEE6EC),
            raised = Color(0xFFE0D3DC),
            ink = Color(0xFF20141D),
            secondaryInk = Color(0xFF675566),
            line = Color(0xFFD4C6D0),
            accent = Color(0xFF9B2F76),
            onAccent = Color(0xFFFFFFFF),
            softAccent = Color(0xFFF6D3E8),
            onSoftAccent = Color(0xFF3D0A2C),
            tint = Color(0xFFB4472A),
            onTint = Color(0xFFFFFFFF),
        )

    val plumDark =
        Palette(
            background = Color(0xFF150F14),
            surface = Color(0xFF221921),
            raised = Color(0xFF342634),
            ink = Color(0xFFEEE3EB),
            secondaryInk = Color(0xFFB5A3B2),
            line = Color(0xFF43343F),
            accent = Color(0xFFF29AC9),
            onAccent = Color(0xFF4A0F33),
            softAccent = Color(0xFF6D1D51),
            onSoftAccent = Color(0xFFFBD8EC),
            tint = Color(0xFFF2987A),
            onTint = Color(0xFF3D1206),
        )

    val mossLight =
        Palette(
            background = Color(0xFFF6F7F1),
            surface = Color(0xFFE9ECDF),
            raised = Color(0xFFD9DEC9),
            ink = Color(0xFF1A1D12),
            secondaryInk = Color(0xFF5A604A),
            line = Color(0xFFCBD0B9),
            accent = Color(0xFF4B6715),
            onAccent = Color(0xFFFFFFFF),
            softAccent = Color(0xFFD9EBB0),
            onSoftAccent = Color(0xFF172204),
            tint = Color(0xFFB4472A),
            onTint = Color(0xFFFFFFFF),
        )

    val mossDark =
        Palette(
            background = Color(0xFF11130C),
            surface = Color(0xFF1B1E14),
            raised = Color(0xFF2B2F20),
            ink = Color(0xFFE7EAD9),
            secondaryInk = Color(0xFFA9AE96),
            line = Color(0xFF3A3F2C),
            accent = Color(0xFFB5D66B),
            onAccent = Color(0xFF213005),
            softAccent = Color(0xFF3A5010),
            onSoftAccent = Color(0xFFDCEFB4),
            tint = Color(0xFFF2987A),
            onTint = Color(0xFF3D1206),
        )

    val graphiteLight =
        Palette(
            background = Color(0xFFF6F7F8),
            surface = Color(0xFFE9EBED),
            raised = Color(0xFFD9DCDF),
            ink = Color(0xFF15181B),
            secondaryInk = Color(0xFF555B62),
            line = Color(0xFFC9CDD2),
            accent = Color(0xFF1F2328),
            onAccent = Color(0xFFFFFFFF),
            softAccent = Color(0xFFDFE2E6),
            onSoftAccent = Color(0xFF111417),
            tint = Color(0xFFB4472A),
            onTint = Color(0xFFFFFFFF),
        )

    val graphiteDark =
        Palette(
            background = Color(0xFF101214),
            surface = Color(0xFF1A1D20),
            raised = Color(0xFF2A2E33),
            ink = Color(0xFFE6E8EA),
            secondaryInk = Color(0xFFA2A8AF),
            line = Color(0xFF373C42),
            accent = Color(0xFFF0F2F4),
            onAccent = Color(0xFF111417),
            softAccent = Color(0xFF33383E),
            onSoftAccent = Color(0xFFF0F2F4),
            tint = Color(0xFFF2987A),
            onTint = Color(0xFF3D1206),
        )
}
