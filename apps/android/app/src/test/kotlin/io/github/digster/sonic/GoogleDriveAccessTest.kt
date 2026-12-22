package io.github.digster.sonic

import android.accounts.Account
import com.google.android.gms.auth.api.identity.AuthorizationRequest
import io.github.digster.sonic.sync.GoogleDriveAccess
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** What Sonic asks Play services for; the answers need a real phone. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36])
class GoogleDriveAccessTest {
    @Test
    fun `a renewal is for the connected account, and only for Sonic's own files`() {
        val request = GoogleDriveAccess.authorizationRequest("owner@example.com", chooseAccount = false)

        assertEquals(Account("owner@example.com", "com.google"), request.account)
        assertEquals(AuthorizationRequest.Prompt.NOT_SET, request.prompt)
        assertEquals(
            listOf("https://www.googleapis.com/auth/drive.file"),
            request.requestedScopes.map { it.scopeUri },
        )
    }

    @Test
    fun `choosing an account overrides the connected one, and none is named before the first connect`() {
        val choosing = GoogleDriveAccess.authorizationRequest("owner@example.com", chooseAccount = true)
        assertNull(choosing.account)
        assertEquals(AuthorizationRequest.Prompt.SELECT_ACCOUNT, choosing.prompt)

        assertNull(GoogleDriveAccess.authorizationRequest(null, chooseAccount = false).account)
    }
}
