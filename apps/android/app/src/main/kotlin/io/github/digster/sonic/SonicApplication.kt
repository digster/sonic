package io.github.digster.sonic

import android.app.Application
import io.github.digster.sonic.core.playback.PlaybackEnvironment
import io.github.digster.sonic.download.DownloadEnvironment
import io.github.digster.sonic.logging.LogCategory
import io.github.digster.sonic.logging.Logging
import io.github.digster.sonic.refresh.Refresher
import io.github.digster.sonic.sync.SyncCoordinator

class SonicApplication :
    Application(),
    PlaybackEnvironment.Provider,
    DownloadEnvironment.Provider,
    Refresher.Provider,
    SyncCoordinator.Provider {
    /** The app's long-lived objects (see [AppContainer]). */
    val container: AppContainer by lazy { AppContainer(this) }

    override val playbackEnvironment: PlaybackEnvironment get() = container.playbackEnvironment

    override val downloadEnvironment: DownloadEnvironment get() = container.downloadEnvironment

    override val refresher: Refresher get() = container.refresher

    override val sync: SyncCoordinator get() = container.sync

    override fun onCreate() {
        super.onCreate()
        Logging.install(debug = BuildConfig.DEBUG)
        LogCategory.APP.log.i("Sonic %s started", BuildConfig.VERSION_NAME)
        container.notifier.createChannel()
        container.downloads.start(container.scope)
        container.refreshScheduler.start(container.scope)
        container.sync.start()
    }
}
