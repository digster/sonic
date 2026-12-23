package io.github.digster.sonic.core.playback

import android.content.Context
import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.okhttp.OkHttpDataSource
import io.github.digster.sonic.core.data.download.EpisodeDownloader
import io.github.digster.sonic.core.data.network.AudioClient

/**
 * How the player, and what cuts clips, read an episode: files as they are, and
 * streams over https at every step ([AudioClient]), which the default client does not.
 */
@OptIn(UnstableApi::class)
internal fun episodeAudio(context: Context): DataSource.Factory =
    DefaultDataSource.Factory(
        context,
        OkHttpDataSource
            .Factory(AudioClient.create(connectTimeoutSec = 8, readTimeoutSec = 8))
            .setUserAgent(EpisodeDownloader.USER_AGENT),
    )
