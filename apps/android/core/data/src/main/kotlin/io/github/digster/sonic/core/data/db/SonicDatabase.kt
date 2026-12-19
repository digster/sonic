package io.github.digster.sonic.core.data.db

import android.content.Context
import androidx.room.AutoMigration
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
        DownloadEntity::class,
    ],
    // 2: downloads. Each version's schema is in core/data/schemas; AutoMigration
    // derives the step from the two, and SonicDatabaseMigrationTest runs it.
    version = 2,
    exportSchema = true,
    autoMigrations = [AutoMigration(from = 1, to = 2)],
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

    abstract fun downloads(): DownloadDao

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
