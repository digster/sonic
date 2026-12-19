package io.github.digster.sonic

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import io.github.digster.sonic.ui.SonicApp
import io.github.digster.sonic.ui.theme.SonicTheme

/** The single activity; screens are composables inside it. */
class MainActivity : ComponentActivity() {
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
