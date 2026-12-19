package io.github.digster.sonic.sync

import android.accounts.Account
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import com.google.android.gms.auth.api.identity.AuthorizationRequest
import com.google.android.gms.auth.api.identity.AuthorizationResult
import com.google.android.gms.auth.api.identity.ClearTokenRequest
import com.google.android.gms.auth.api.identity.Identity
import com.google.android.gms.auth.api.identity.RevokeAccessRequest
import com.google.android.gms.common.api.ApiException
import com.google.android.gms.common.api.CommonStatusCodes
import com.google.android.gms.common.api.Scope
import io.github.digster.sonic.core.drive.AccessTokens
import io.github.digster.sonic.core.drive.DriveException
import io.github.digster.sonic.logging.LogCategory
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.tasks.await

/** Where asking Google for Drive access stands. */
sealed interface AccessRequest {
    data object Granted : AccessRequest

    /** The owner has to choose an account or agree, on the screen [intent] opens. */
    data class NeedsConsent(
        val intent: PendingIntent,
    ) : AccessRequest

    data class Failed(
        val reason: String,
    ) : AccessRequest
}

/**
 * Google's permission for Sonic to use the files it creates in the owner's
 * Drive, and the access tokens that carry it. Behind an interface so sync can
 * be tested without Google Play services.
 */
interface DriveAccess : AccessTokens {
    /** Asks for access without showing anything, unless the owner has to agree first. */
    suspend fun request(): AccessRequest

    /** The answer from the screen of [AccessRequest.NeedsConsent]. */
    fun consentResult(data: Intent?): AccessRequest

    /** Withdraws Sonic's access, on disconnecting. Best effort: a failure is only logged. */
    suspend fun revoke(account: String?)
}

/**
 * [DriveAccess] through Google Play services' authorization client (plan,
 * "Signing in to Google"). It asks for drive.file only: the files Sonic
 * creates, nothing else in the Drive. Play services matches Sonic to the
 * owner's Android OAuth client by package name and signing-key fingerprint,
 * so the app carries no client id or secret.
 *
 * A token is kept in memory until Drive refuses it; Play services renews it.
 */
class GoogleDriveAccess(
    context: Context,
) : DriveAccess {
    private val client = Identity.getAuthorizationClient(context.applicationContext)
    private val log get() = LogCategory.SYNC.log

    @Volatile
    private var token: String? = null

    override suspend fun request(): AccessRequest =
        try {
            result(client.authorize(REQUEST).await())
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (error: ApiException) {
            log.w("Drive access refused: status %d", error.statusCode)
            AccessRequest.Failed(describe(error))
        }

    override fun consentResult(data: Intent?): AccessRequest =
        try {
            result(client.getAuthorizationResultFromIntent(data))
        } catch (error: ApiException) {
            log.w("Drive consent not given: status %d", error.statusCode)
            AccessRequest.Failed(describe(error))
        }

    private fun result(result: AuthorizationResult): AccessRequest {
        if (result.hasResolution()) {
            val intent =
                result.pendingIntent ?: return AccessRequest.Failed("Google asked for a step it did not provide")
            return AccessRequest.NeedsConsent(intent)
        }
        val granted = result.accessToken ?: return AccessRequest.Failed("Google gave no access token")
        token = granted
        return AccessRequest.Granted
    }

    /** For sync: a token, or SignInRequired when only the owner can get one (no screen is shown here). */
    override suspend fun token(): String {
        token?.let { return it }
        try {
            when (val request = client.authorize(REQUEST).await().let(::result)) {
                AccessRequest.Granted -> return token ?: throw DriveException.SignInRequired()
                is AccessRequest.NeedsConsent -> throw DriveException.SignInRequired()
                is AccessRequest.Failed -> throw DriveException.SignInRequired(request.reason)
            }
        } catch (error: ApiException) {
            if (error.statusCode == CommonStatusCodes.NETWORK_ERROR) {
                throw DriveException.Unavailable("Google could not be reached", error)
            }
            throw DriveException.SignInRequired(describe(error), error)
        }
    }

    override suspend fun invalidate(token: String) {
        this.token = null
        try {
            client.clearToken(ClearTokenRequest.builder().setToken(token).build()).await()
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (error: Exception) {
            log.w(error, "could not clear a refused token")
        }
    }

    override suspend fun revoke(account: String?) {
        token = null
        if (account == null) return
        try {
            val request =
                RevokeAccessRequest
                    .builder()
                    .setAccount(Account(account, GOOGLE_ACCOUNT_TYPE))
                    .setScopes(listOf(DRIVE_FILE))
                    .build()
            client.revokeAccess(request).await()
            log.i("Drive access withdrawn")
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (error: Exception) {
            log.w(error, "could not withdraw Drive access")
        }
    }

    /** Play services' status as something the owner can act on. */
    private fun describe(error: ApiException): String =
        when (error.statusCode) {
            CommonStatusCodes.NETWORK_ERROR -> {
                "Google could not be reached."
            }

            CommonStatusCodes.DEVELOPER_ERROR -> {
                "Google does not recognise this build of Sonic. Check that the Android OAuth client " +
                    "has the package name io.github.digster.sonic and this signing key's SHA-1."
            }

            CommonStatusCodes.CANCELED -> {
                "Sign-in was cancelled."
            }

            else -> {
                "Google sign-in failed (status ${error.statusCode})."
            }
        }

    private companion object {
        /** Only the files Sonic creates (plan, decision D9). */
        val DRIVE_FILE = Scope("https://www.googleapis.com/auth/drive.file")
        val REQUEST: AuthorizationRequest =
            AuthorizationRequest
                .builder()
                .setRequestedScopes(
                    listOf(DRIVE_FILE),
                ).build()
        const val GOOGLE_ACCOUNT_TYPE = "com.google"
    }
}
