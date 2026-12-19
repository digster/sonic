package io.github.digster.sonic

import android.content.Context
import io.github.digster.sonic.core.data.LibraryRepository
import io.github.digster.sonic.core.data.db.SonicDatabase
import io.github.digster.sonic.core.data.network.FeedFetcher

/**
 * The app's long-lived objects, built once per process. Wiring by hand keeps the
 * graph visible in one place; a dependency-injection framework would add a code
 * generator for a handful of classes.
 */
class AppContainer(
    context: Context,
) {
    val database: SonicDatabase by lazy { SonicDatabase.create(context) }
    val feedFetcher: FeedFetcher by lazy { FeedFetcher() }
    val library: LibraryRepository by lazy { LibraryRepository(database, feedFetcher) }
}
