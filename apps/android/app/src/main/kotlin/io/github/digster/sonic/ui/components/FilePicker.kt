package io.github.digster.sonic.ui.components

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.platform.LocalContext
import io.github.digster.sonic.logging.LogCategory
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** The kinds of file Sonic imports, as the system file picker filters them. */
object ImportFileTypes {
    /** OPML comes as text/x-opml, XML or plain text, depending on the app that saved it. */
    val OPML = arrayOf("text/x-opml", "text/xml", "application/xml", "text/plain", "application/octet-stream")

    /** Playlist files are JSON; some apps save them as plain text or untyped. */
    val PLAYLISTS = arrayOf("application/json", "text/plain", "application/octet-stream")
}

/** The kinds of text file Sonic writes, as the system's "save as" screen names them. */
object ExportFileType {
    const val MARKDOWN = "text/markdown"
    const val OPML = "text/x-opml"
}

/**
 * The system's "save as" screen, for writing a text file of a [type] of
 * [ExportFileType] where the listener chooses. The text is asked for once a place
 * is chosen, and written off the main thread; [onDone] says whether that worked.
 * Returns the function that opens the screen, with a name to start from.
 */
@Composable
fun rememberTextSaver(
    type: String,
    text: suspend () -> String,
    onDone: (Boolean) -> Unit,
): (name: String) -> Unit {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val currentText by rememberUpdatedState(text)
    val currentOnDone by rememberUpdatedState(onDone)
    val launcher =
        rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument(type)) { uri ->
            if (uri == null) return@rememberLauncherForActivityResult // the screen was closed
            scope.launch {
                val written =
                    withContext(Dispatchers.IO) {
                        runCatching {
                            val content = currentText()
                            // "wt": over a longer file of that name, what is left of it goes.
                            checkNotNull(context.contentResolver.openOutputStream(uri, "wt")).use {
                                it.write(content.toByteArray())
                            }
                        }.onFailure { LogCategory.APP.log.w(it, "could not write the file") }.isSuccess
                    }
                currentOnDone(written)
            }
        }
    return remember(launcher) { { name -> launcher.launch(name) } }
}

/**
 * The system file picker, for importing a file the listener chooses. The chosen
 * file is read off the main thread and its bytes handed to [onBytes];
 * [onUnreadable] runs when it cannot be read. Returns the function that opens
 * the picker for the given types.
 */
@Composable
fun rememberFilePicker(
    onBytes: (ByteArray) -> Unit,
    onUnreadable: () -> Unit,
): (Array<String>) -> Unit {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val currentOnBytes by rememberUpdatedState(onBytes)
    val currentOnUnreadable by rememberUpdatedState(onUnreadable)
    val launcher =
        rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
            if (uri == null) return@rememberLauncherForActivityResult // the picker was closed
            scope.launch {
                val bytes =
                    withContext(Dispatchers.IO) {
                        runCatching { context.contentResolver.openInputStream(uri)?.use { it.readBytes() } }.getOrNull()
                    }
                if (bytes == null) {
                    LogCategory.APP.log.w("could not read the chosen file")
                    currentOnUnreadable()
                } else {
                    currentOnBytes(bytes)
                }
            }
        }
    return remember(launcher) { { types -> launcher.launch(types) } }
}
