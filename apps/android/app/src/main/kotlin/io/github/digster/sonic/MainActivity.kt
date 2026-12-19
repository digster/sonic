package io.github.digster.sonic

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import io.github.digster.sonic.ui.SonicApp
import io.github.digster.sonic.ui.theme.SonicTheme

/** The single activity; screens are composables inside it. */
class MainActivity : ComponentActivity() {
    private val player get() = (application as SonicApplication).container.player

    // The player connection follows the visible UI: playback itself goes on in the service.
    override fun onStart() {
        super.onStart()
        player.connect()
    }

    override fun onStop() {
        player.release()
        super.onStop()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        setContent {
            SonicTheme {
                SonicApp()
            }
        }
    }
}
