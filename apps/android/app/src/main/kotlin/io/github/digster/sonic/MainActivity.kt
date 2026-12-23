package io.github.digster.sonic

import android.content.Intent
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import io.github.digster.sonic.sync.SyncCoordinator
import io.github.digster.sonic.ui.SonicApp
import io.github.digster.sonic.ui.theme.SonicTheme
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.receiveAsFlow
import kotlinx.coroutines.launch

/** The single activity; screens are composables inside it. */
class MainActivity : ComponentActivity() {
    private val container get() = (application as SonicApplication).container

    /** Shows to open, from tapped notifications; each is consumed once. */
    private val showRequests = Channel<String>(Channel.BUFFERED)

    // The player connection follows the visible UI: playback itself goes on in the service.
    override fun onStart() {
        super.onStart()
        container.player.connect()
        // Opening the app syncs with Drive, then looks for new episodes unless a check is recent.
        container.scope.launch {
            container.sync.sync(SyncCoordinator.Trigger.APP_OPEN)
            container.refresher.refreshIfStale()
        }
    }

    override fun onStop() {
        container.player.release()
        super.onStop()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        // After a configuration change the intent is the same old one: open its show only once.
        if (savedInstanceState == null) handle(intent)
        setContent {
            // Nothing shows for the moment it takes to read the theme, or another one would flash.
            val look by remember { container.settings.settings.map { it.look } }
                .collectAsStateWithLifecycle(initialValue = null)
            look?.let {
                SonicTheme(it) { SonicApp(openShow = showRequests.receiveAsFlow()) }
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handle(intent)
    }

    private fun handle(intent: Intent) {
        intent.getStringExtra(EXTRA_PODCAST_ID)?.let { showRequests.trySend(it) }
    }

    companion object {
        /** A show to open, put on the intent by a new-episode notification. */
        const val EXTRA_PODCAST_ID = "io.github.digster.sonic.PODCAST_ID"
    }
}
