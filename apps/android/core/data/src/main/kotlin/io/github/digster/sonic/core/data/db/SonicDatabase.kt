package io.github.digster.sonic.core.data.db

import android.content.Context
import androidx.room.AutoMigration
import androidx.room.Database
import androidx.room.Room
import androidx.room.RoomDatabase
import androidx.room.migration.AutoMigrationSpec
import androidx.sqlite.db.SupportSQLiteDatabase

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
        TranscriptEntity::class,
        DigestEntity::class,
    ],
    // 2: downloads; 3: chapters; 4: bookmarks; 5: transcripts; 6: credits; 7: digests. Each version's schema is in core/data/schemas;
    // AutoMigration derives each step, and SonicDatabaseMigrationTest runs them.
    version = 7,
    exportSchema = true,
    autoMigrations = [
        AutoMigration(from = 1, to = 2),
        AutoMigration(from = 2, to = 3),
        AutoMigration(from = 3, to = 4),
        AutoMigration(from = 4, to = 5, spec = SonicDatabase.ReadFeedsAgain::class),
        AutoMigration(from = 5, to = 6, spec = SonicDatabase.ReadFeedsAgain::class),
        AutoMigration(from = 6, to = 7),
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

    abstract fun transcripts(): TranscriptDao

    abstract fun digests(): DigestDao

    /**
     * For a version that keeps something more of a feed. A server that says "not
     * modified" gives nothing to read it from, so what it is asked with is
     * forgotten, and the next check reads every feed whole, once.
     */
    class ReadFeedsAgain : AutoMigrationSpec {
        override fun onPostMigrate(db: SupportSQLiteDatabase) =
            db.execSQL("UPDATE podcasts SET etag = NULL, lastModified = NULL")
    }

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
