package io.github.digster.sonic.core.playback

import android.content.Context
import android.os.Build
import androidx.mediarouter.app.SystemOutputSwitcherDialogController

/**
 * The system's own list of speakers and headphones. From Android 17 an app that
 * looks for speakers itself has to ask for the local network, and Google sends
 * casting apps here instead. Before that, Sonic's own list is the surer one: what
 * the system's shows of Google Cast differs between phones.
 */
object SystemOutputs {
    /** Opens it; false where Sonic should show its own. */
    fun show(context: Context): Boolean =
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.CINNAMON_BUN &&
            SystemOutputSwitcherDialogController.showDialog(context)
}
