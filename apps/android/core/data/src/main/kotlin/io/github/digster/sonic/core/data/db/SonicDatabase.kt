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
        ChapterSetEntity::class,
        BookmarkEntity::class,
    ],
    // 2: downloads; 3: chapters; 4: bookmarks. Each version's schema is in core/data/schemas;
    // AutoMigration derives each step, and SonicDatabaseMigrationTest runs them.
    version = 4,
    exportSchema = true,
    autoMigrations = [
        AutoMigration(from = 1, to = 2),
        AutoMigration(from = 2, to = 3),
        AutoMigration(from = 3, to = 4),
    ],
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

    abstract fun chapters(): ChapterDao

    abstract fun bookmarks(): BookmarkDao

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
