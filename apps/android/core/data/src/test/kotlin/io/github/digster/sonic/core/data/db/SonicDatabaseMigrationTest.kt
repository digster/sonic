package io.github.digster.sonic.core.data.db

import androidx.room.testing.MigrationTestHelper
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/**
 * Each schema step, run against the exported schemas in core/data/schemas (put
 * on the test assets by build.gradle.kts). A phone that installed an older
 * version keeps its library when the app updates.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36])
class SonicDatabaseMigrationTest {
    @get:Rule
    val helper = MigrationTestHelper(InstrumentationRegistry.getInstrumentation(), SonicDatabase::class.java)

    @Test
    fun `version 1 becomes version 2 with its data kept and an empty downloads table`() {
        helper.createDatabase(NAME, 1).apply {
            execSQL(
                "INSERT INTO podcasts (id, feedUrl, title, subscribedAt, changedAt) " +
                    "VALUES ('p', 'https://feeds.example.com/p.xml', 'Show', 0, 0)",
            )
            execSQL("INSERT INTO queue (position, podcastId, episodeGuid) VALUES (0, 'p', 'a')")
            close()
        }
        val db = helper.runMigrationsAndValidate(NAME, 2, true)
        db.query("SELECT title FROM podcasts WHERE id = 'p'").use {
            assertTrue(it.moveToFirst())
            assertEquals("Show", it.getString(0))
        }
        db.query("SELECT COUNT(*) FROM queue").use {
            it.moveToFirst()
            assertEquals(1, it.getInt(0))
        }
        db.query("SELECT COUNT(*) FROM downloads").use {
            it.moveToFirst()
            assertEquals(0, it.getInt(0))
        }
        db.close()
    }

    @Test
    fun `version 2 becomes version 3 with a chapters table`() {
        helper.createDatabase(NAME, 2).apply {
            execSQL(
                "INSERT INTO podcasts (id, feedUrl, title, subscribedAt, changedAt) " +
                    "VALUES ('p', 'https://feeds.example.com/p.xml', 'Show', 0, 0)",
            )
            close()
        }
        val db = helper.runMigrationsAndValidate(NAME, 3, true)
        db.query("SELECT COUNT(*) FROM podcasts").use {
            it.moveToFirst()
            assertEquals(1, it.getInt(0))
        }
        db.query("SELECT COUNT(*) FROM chapters").use {
            it.moveToFirst()
            assertEquals(0, it.getInt(0))
        }
        db.close()
    }

    @Test
    fun `version 3 becomes version 4 with a bookmarks table`() {
        helper.createDatabase(NAME, 3).apply {
            execSQL("INSERT INTO saved (podcastId, episodeGuid, savedAt, changedAt) VALUES ('p', 'a', 0, 0)")
            close()
        }
        val db = helper.runMigrationsAndValidate(NAME, 4, true)
        db.query("SELECT (SELECT COUNT(*) FROM saved), (SELECT COUNT(*) FROM bookmarks)").use {
            it.moveToFirst()
            assertEquals(1 to 0, it.getInt(0) to it.getInt(1))
        }
        db.close()
    }

    @Test
    fun `version 4 becomes version 5, and every feed is read whole once more`() {
        helper.createDatabase(NAME, 4).apply {
            execSQL(
                "INSERT INTO podcasts (id, feedUrl, title, subscribedAt, changedAt, etag, lastModified) " +
                    "VALUES ('p', 'https://feeds.example.com/p.xml', 'Show', 0, 7, '\"1\"', 'Tue, 15 Dec 2026')",
            )
            execSQL(
                "INSERT INTO episodes (podcastId, guid, title, firstSeenAt, inFeed) VALUES ('p', 'a', 'Episode', 0, 1)",
            )
            close()
        }
        val db = helper.runMigrationsAndValidate(NAME, 5, true)
        db.query("SELECT etag, lastModified, changedAt FROM podcasts").use {
            it.moveToFirst()
            assertTrue(it.isNull(0) && it.isNull(1))
            assertEquals(7, it.getInt(2)) // no change for sync
        }
        db.query("SELECT title, transcriptUrl FROM episodes").use {
            it.moveToFirst()
            assertEquals("Episode", it.getString(0))
            assertTrue(it.isNull(1))
        }
        db.close()
    }

    @Test
    fun `version 5 becomes version 6, which keeps credits, and reads every feed whole once more`() {
        helper.createDatabase(NAME, 5).apply {
            execSQL(
                "INSERT INTO podcasts (id, feedUrl, title, subscribedAt, changedAt, etag) " +
                    "VALUES ('p', 'https://feeds.example.com/p.xml', 'Show', 0, 7, '\"1\"')",
            )
            execSQL(
                "INSERT INTO episodes (podcastId, guid, title, firstSeenAt, inFeed) VALUES ('p', 'a', 'Episode', 0, 1)",
            )
            close()
        }
        val db = helper.runMigrationsAndValidate(NAME, 6, true)
        db
            .query(
                "SELECT p.etag, p.creditsJson, e.creditsJson, p.changedAt FROM podcasts p JOIN episodes e",
            ).use {
                it.moveToFirst()
                assertTrue(it.isNull(0) && it.isNull(1) && it.isNull(2))
                assertEquals(7, it.getInt(3)) // no change for sync
            }
        db.close()
    }

    @Test
    fun `version 6 becomes version 7 with a digests table`() {
        helper.createDatabase(NAME, 6).apply {
            execSQL("INSERT INTO saved (podcastId, episodeGuid, savedAt, changedAt) VALUES ('p', 'a', 0, 0)")
            execSQL(
                "INSERT INTO podcasts (id, feedUrl, title, subscribedAt, changedAt, etag) " +
                    "VALUES ('p', 'https://feeds.example.com/p.xml', 'Show', 0, 7, '\"1\"')",
            )
            close()
        }
        val db = helper.runMigrationsAndValidate(NAME, 7, true)
        db
            .query(
                "SELECT (SELECT COUNT(*) FROM saved), (SELECT COUNT(*) FROM digests), (SELECT etag FROM podcasts)",
            ).use {
                it.moveToFirst()
                assertEquals(1 to 0, it.getInt(0) to it.getInt(1))
                // Nothing new is read from feeds, so none is read again.
                assertEquals("\"1\"", it.getString(2))
            }
        db.close()
    }

    private companion object {
        const val NAME = "migration-test"
    }
}
