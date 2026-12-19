package io.github.digster.sonic.core.playback

import android.os.Looper
import android.util.Log
import com.google.common.util.concurrent.SettableFuture
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import timber.log.Timber

/**
 * The phone's first run: locking the phone right after opening Sonic stops the
 * activity before its player connection is made; [PlayerConnection.release]
 * cancels it on purpose, and that was logged as "could not connect to the
 * player", an error. It is not one.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36])
class PlayerConnectionTest {
    private val logged = mutableListOf<Pair<Int, String>>()
    private val tree =
        object : Timber.Tree() {
            override fun log(
                priority: Int,
                tag: String?,
                message: String,
                t: Throwable?,
            ) {
                logged += priority to message
            }
        }

    @Before
    fun plant() = Timber.plant(tree)

    @After
    fun uproot() = Timber.uproot(tree)

    private fun idle() = shadowOf(Looper.getMainLooper()).idle()

    @Test
    fun `releasing before the connection is made is not an error`() {
        val pending = SettableFuture.create<androidx.media3.session.MediaController>()
        val connection = PlayerConnection(RuntimeEnvironment.getApplication()) { pending }

        connection.connect()
        connection.release()
        idle()

        assertTrue(pending.isCancelled)
        assertEquals(emptyList<Pair<Int, String>>(), logged.filter { it.first >= Log.WARN })
    }

    @Test
    fun `a connection that fails is tried again by the next command`() {
        val attempts = mutableListOf<SettableFuture<androidx.media3.session.MediaController>>()
        val connection =
            PlayerConnection(RuntimeEnvironment.getApplication()) {
                SettableFuture.create<androidx.media3.session.MediaController>().also { attempts += it }
            }

        connection.connect()
        attempts.single().setException(IllegalStateException("the service is not there"))
        idle()
        connection.togglePlayPause()

        assertEquals(2, attempts.size)
        assertEquals(1, logged.count { it.first == Log.ERROR })
    }
}
