package io.github.digster.sonic.core.data.db

import android.content.Context
import androidx.room.Database
import androidx.room.Room
import androidx.room.RoomDatabase

/** The app's single database. Schemas are exported to core/data/schemas for review. */
@Database(
    entities = [
        PodcastEntity::class,
        EpisodeEntity::class,
        ProgressEntity::class,
        SavedEntity::class,
        PlaylistEntity::class,
        PlaylistItemEntity::class,
        HistoryEntity::class,
        RemovalEntity::class,
        QueueEntity::class,
    ],
    version = 1,
    exportSchema = true,
)
abstract class SonicDatabase : RoomDatabase() {
    abstract fun podcasts(): PodcastDao

    abstract fun episodes(): EpisodeDao

    abstract fun progress(): ProgressDao

    abstract fun saved(): SavedDao

    abstract fun playlists(): PlaylistDao

    abstract fun history(): HistoryDao

    abstract fun removals(): RemovalDao

    abstract fun queue(): QueueDao

    companion object {
        fun create(context: Context): SonicDatabase =
            Room.databaseBuilder(context, SonicDatabase::class.java, "sonic.db").build()

        /** For tests: a database that lives in memory only. */
        fun inMemory(context: Context): SonicDatabase =
            Room
                .inMemoryDatabaseBuilder(context, SonicDatabase::class.java)
                .allowMainThreadQueries()
                .build()
    }
}
