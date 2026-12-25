package io.github.digster.sonic.ui.components

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.PathParser
import androidx.compose.ui.unit.dp

/**
 * The few icons the core Material icon set lacks, drawn from the Material
 * icon outlines (Apache 2.0). Defining a handful is lighter than the extended set.
 */
object SonicIcons {
    private fun icon(
        name: String,
        path: String,
    ): ImageVector =
        ImageVector
            .Builder(
                name = name,
                defaultWidth = 24.dp,
                defaultHeight = 24.dp,
                viewportWidth = 24f,
                viewportHeight = 24f,
            ).addPath(pathData = PathParser().parsePathString(path).toNodes(), fill = SolidColor(Color.Black))
            .build()

    /** A feed's waves: a pasted feed address in search. */
    val Feed: ImageVector by lazy {
        icon(
            "Feed",
            "M6.18,15.64a2.18,2.18 0,0 1,2.18 2.18C8.36,19 7.38,20 6.18,20" +
                "C5,20 4,19 4,17.82a2.18,2.18 0,0 1,2.18 -2.18" +
                "M4,4.44A15.56,15.56 0,0 1,19.56 20h-2.83A12.73,12.73 0,0 0,4 7.27V4.44" +
                "m0,5.66a9.9,9.9 0,0 1,9.9 9.9h-2.83A7.07,7.07 0,0 0,4 12.93V10.1z",
        )
    }

    /** Sorted down: the latest first, or from Z. */
    val ArrowDown: ImageVector by lazy {
        icon("ArrowDown", "M20,12l-1.41,-1.41L13,16.17V4h-2v12.17l-5.58,-5.59L4,12l8,8 8,-8z")
    }

    /** Sorted up: from A, or the oldest first. */
    val ArrowUp: ImageVector by lazy {
        icon("ArrowUp", "M4,12l1.41,1.41L11,7.83V20h2V7.83l5.58,5.59L20,12l-8,-8 -8,8z")
    }

    /** An arrow into a tray: Downloads. */
    val Download: ImageVector by lazy { icon("Download", "M19,9h-4V3H9v6H5l7,7 7,-7zM5,18v2h14v-2H5z") }

    /** To the previous chapter: a bar and a left-pointing triangle. */
    val SkipPrevious: ImageVector by lazy { icon("SkipPrevious", "M6,6h2v12H6zM9.5,12l8.5,6V6z") }

    /** To the next chapter. */
    val SkipNext: ImageVector by lazy { icon("SkipNext", "M6,18l8.5,-6L6,6v12zM16,6v12h2V6h-2z") }

    /** Three bars: listening stats. */
    val Stats: ImageVector by lazy { icon("Stats", "M5,9.2h3V19H5V9.2zM10.6,5h2.8v14h-2.8V5zM16.2,13H19v6h-2.8v-6z") }

    /** A downloaded episode: a tick over a tray. */
    val DownloadDone: ImageVector by lazy {
        icon("DownloadDone", "M5,18h14v2H5v-2zM9.6,15.3L5,10.7l2,-1.9 2.6,2.6L17,4l2,2 -9.4,9.3z")
    }

    /** A saved episode. */
    val Bookmark: ImageVector by lazy {
        icon("Bookmark", "M17,3H7c-1.1,0 -1.99,0.9 -1.99,2L5,21l7,-3 7,3V5c0,-1.1 -0.9,-2 -2,-2z")
    }

    /** An episode not saved: the outline. */
    val BookmarkBorder: ImageVector by lazy {
        icon(
            "BookmarkBorder",
            "M17,3H7c-1.1,0 -1.99,0.9 -1.99,2L5,21l7,-3 7,3V5c0,-1.1 -0.9,-2 -2,-2zM17,18l-5,-2.18L7,18V5h10v13z",
        )
    }

    /** A list with a plus: put in Up Next. */
    val PlaylistAdd: ImageVector by lazy {
        icon("PlaylistAdd", "M14,10H2v2h12v-2zM14,6H2v2h12V6zM18,14v-4h-2v4h-4v2h4v4h2v-4h4v-2h-4zM2,16h8v-2H2v2z")
    }

    /** A minus, to go with Material's plus. */
    val Remove: ImageVector by lazy { icon("Remove", "M19,13H5v-2h14v2z") }

    /** Two bars: the handle a row is dragged by. */
    val DragHandle: ImageVector by lazy { icon("DragHandle", "M20,9H4v2h16V9zM4,15h16v-2H4v2z") }

    /** A list with a note: Up Next. */
    val QueueMusic: ImageVector by lazy {
        icon(
            "QueueMusic",
            "M15,6H3v2h12V6zM15,10H3v2h12v-2zM3,16h8v-2H3v2zM17,6v8.18C16.69,14.07 16.35,14 16,14" +
                "c-1.66,0 -3,1.34 -3,3s1.34,3 3,3 3,-1.34 3,-3V8h3V6h-5z",
        )
    }

    val Pause: ImageVector by lazy { icon("Pause", "M6,19h4L10,5L6,5v14zM14,5v14h4L18,5h-4z") }

    /** A circular arrow turning back; the player draws the seconds inside. */
    val SkipBack: ImageVector by lazy {
        icon(
            "SkipBack",
            "M12,5V1L7,6l5,5V7c3.31,0 6,2.69 6,6s-2.69,6 -6,6 -6,-2.69 -6,-6H4" +
                "c0,4.42 3.58,8 8,8s8,-3.58 8,-8 -3.58,-8 -8,-8z",
        )
    }

    val SkipForward: ImageVector by lazy {
        icon(
            "SkipForward",
            "M12,5V1l5,5 -5,5V7c-3.31,0 -6,2.69 -6,6s2.69,6 6,6 6,-2.69 6,-6h2" +
                "c0,4.42 -3.58,8 -8,8s-8,-3.58 -8,-8 3.58,-8 8,-8z",
        )
    }

    /** Lines of text: a transcript. */
    val Transcript: ImageVector by lazy {
        icon("Transcript", "M14,17H4v2h10v-2zM20,9H4v2h16V9zM4,15h16v-2H4v2zM4,5v2h16V5H4z")
    }

    /** A pushpin: a moment that was marked (a bookmark; the bookmark's own shape says Saved). */
    val Pin: ImageVector by lazy {
        icon(
            "Pin",
            "M14,4v5c0,1.12 0.37,2.16 1,3H9c0.65,-0.86 1,-1.9 1,-3V4H14M17,2H7C6.45,2 6,2.45 6,3" +
                "c0,0.55 0.45,1 1,1h1v5c0,1.66 -1.34,3 -3,3v2h5.97v7l1,1 1,-1v-7H19v-2" +
                "c-1.66,0 -3,-1.34 -3,-3V4h1c0.55,0 1,-0.45 1,-1C18,2.45 17.55,2 17,2z",
        )
    }

    /** A screen with waves in its corner: play somewhere else (Google Cast's own mark). */
    val Cast: ImageVector by lazy {
        icon(
            "Cast",
            "M21,3H3c-1.1,0 -2,0.9 -2,2v3h2V5h18v14h-7v2h7c1.1,0 2,-0.9 2,-2V5c0,-1.1 -0.9,-2 -2,-2z" +
                "M1,18v3h3c0,-1.66 -1.34,-3 -3,-3zM1,14v2c2.76,0 5,2.24 5,5h2c0,-3.87 -3.13,-7 -7,-7z" +
                "M1,10v2c4.97,0 9,4.03 9,9h2c0,-6.08 -4.93,-11 -11,-11z",
        )
    }

    /** The same with a filled screen: playing there. */
    val CastConnected: ImageVector by lazy {
        icon(
            "CastConnected",
            "M1,18v3h3c0,-1.66 -1.34,-3 -3,-3zM1,14v2c2.76,0 5,2.24 5,5h2c0,-3.87 -3.13,-7 -7,-7z" +
                "M19,7H5v1.63c3.96,1.28 7.09,4.41 8.37,8.37H19V7z" +
                "M1,10v2c4.97,0 9,4.03 9,9h2c0,-6.08 -4.93,-11 -11,-11z" +
                "M21,3H3c-1.1,0 -2,0.9 -2,2v3h2V5h18v14h-7v2h7c1.1,0 2,-0.9 2,-2V5c0,-1.1 -0.9,-2 -2,-2z",
        )
    }

    val Phone: ImageVector by lazy {
        icon(
            "Phone",
            "M17,1.01L7,1c-1.1,0 -2,0.9 -2,2v18c0,1.1 0.9,2 2,2h10c1.1,0 2,-0.9 2,-2V3c0,-1.1 -0.9,-1.99 -2,-1.99z" +
                "M17,19H7V5h10v14z",
        )
    }

    val Speaker: ImageVector by lazy {
        icon(
            "Speaker",
            "M17,2H7c-1.1,0 -2,0.9 -2,2v16c0,1.1 0.9,1.99 2,1.99L17,22c1.1,0 2,-0.9 2,-2V4c0,-1.1 -0.9,-2 -2,-2z" +
                "M12,4c1.1,0 2,0.9 2,2s-0.9,2 -2,2c-1.11,0 -2,-0.9 -2,-2s0.89,-2 2,-2z" +
                "M12,20c-2.76,0 -5,-2.24 -5,-5s2.24,-5 5,-5 5,2.24 5,5 -2.24,5 -5,5z" +
                "M12,12c-1.66,0 -3,1.34 -3,3s1.34,3 3,3 3,-1.34 3,-3 -1.34,-3 -3,-3z",
        )
    }

    /** Several speakers that play together. */
    val SpeakerGroup: ImageVector by lazy {
        icon(
            "SpeakerGroup",
            "M18.2,1H9.8C8.81,1 8,1.81 8,2.8v14.4c0,0.99 0.81,1.79 1.8,1.79l8.4,0.01c0.99,0 1.8,-0.81 1.8,-1.8V2.8" +
                "C20,1.81 19.19,1 18.2,1zM14,3c1.1,0 2,0.89 2,2s-0.9,2 -2,2 -2,-0.89 -2,-2 0.9,-2 2,-2z" +
                "M14,16.5c-2.21,0 -4,-1.79 -4,-4s1.79,-4 4,-4 4,1.79 4,4 -1.79,4 -4,4z" +
                "M14,10c-1.38,0 -2.5,1.12 -2.5,2.5S12.62,15 14,15s2.5,-1.12 2.5,-2.5S15.38,10 14,10z" +
                "M6,5H4v16c0,1.1 0.89,2 2,2h10v-2H6V5z",
        )
    }

    val Tv: ImageVector by lazy {
        icon(
            "Tv",
            "M21,3H3c-1.1,0 -2,0.9 -2,2v12c0,1.1 0.9,2 2,2h5v2h8v-2h5c1.1,0 1.99,-0.9 1.99,-2L23,5" +
                "c0,-1.1 -0.9,-2 -2,-2zM21,17H3V5h18v12z",
        )
    }

    /** A clock running backwards: listening history. */
    val History: ImageVector by lazy {
        icon(
            "History",
            "M13,3c-4.97,0 -9,4.03 -9,9L1,12l3.89,3.89 0.07,0.14L9,12L6,12c0,-3.87 3.13,-7 7,-7s7,3.13 7,7" +
                "-3.13,7 -7,7c-1.93,0 -3.68,-0.79 -4.94,-2.06l-1.42,1.42C8.27,19.99 10.51,21 13,21" +
                "c4.97,0 9,-4.03 9,-9s-4.03,-9 -9,-9zM12,8v5l4.28,2.54 0.72,-1.21 -3.5,-2.08L13.5,8L12,8z",
        )
    }

    val Timer: ImageVector by lazy {
        icon(
            "Timer",
            "M15,1H9v2h6V1zM11,14h2V8h-2v6zM19.03,7.39l1.42,-1.42c-0.43,-0.51 -0.9,-0.99 -1.41,-1.41l-1.42,1.42" +
                "C16.07,4.74 14.12,4 12,4c-4.97,0 -9,4.03 -9,9s4.02,9 9,9 9,-4.03 9,-9" +
                "c0,-2.12 -0.74,-4.07 -1.97,-5.61z" +
                "M12,20c-3.87,0 -7,-3.13 -7,-7s3.13,-7 7,-7 7,3.13 7,7 -3.13,7 -7,7z",
        )
    }
}
