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

    /** A flag: a moment that was marked (a bookmark; the bookmark's own shape says Saved). */
    val Flag: ImageVector by lazy { icon("Flag", "M14.4,6L14,4H5v17h2v-7h5.6l0.4,2h7V6z") }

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
