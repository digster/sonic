package io.github.digster.sonic

import android.app.Application
import io.github.digster.sonic.core.playback.PlaybackEnvironment
import io.github.digster.sonic.download.DownloadEnvironment
import io.github.digster.sonic.logging.LogCategory
import io.github.digster.sonic.logging.Logging

class SonicApplication :
    Application(),
    PlaybackEnvironment.Provider,
    DownloadEnvironment.Provider {
    /** The app's long-lived objects (see [AppContainer]). */
    val container: AppContainer by lazy { AppContainer(this) }

    override val playbackEnvironment: PlaybackEnvironment get() = container.playbackEnvironment

    override val downloadEnvironment: DownloadEnvironment get() = container.downloadEnvironment

    override fun onCreate() {
        super.onCreate()
        Logging.install(debug = BuildConfig.DEBUG)
        LogCategory.APP.log.i("Sonic %s started", BuildConfig.VERSION_NAME)
        container.downloads.start(container.scope)
    }
}
