package io.github.digster.sonic.battery

import android.annotation.SuppressLint
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import androidx.core.net.toUri
import io.github.digster.sonic.logging.LogCategory

/**
 * Whether Android and Samsung let Sonic's background checks run on time, and
 * the screens that change it. Two separate switches matter on the owner's
 * Galaxy phone:
 *
 * - Android's battery optimisation. Exempting Sonic ("Unrestricted") is one
 *   system dialog, and the app can read the result back.
 * - Samsung's sleeping apps, which put an app unused for a few days to sleep
 *   and then hold back its jobs. An app cannot add itself to "Never sleeping
 *   apps" or read the list; it can only open it, through the deep link Samsung
 *   documents (developer.samsung.com/mobile/app-management.html).
 */
class BackgroundAccess(
    private val context: Context,
) {
    private val power: PowerManager = context.getSystemService(PowerManager::class.java)

    /** True when Android does not hold Sonic back to save battery. */
    fun isUnrestricted(): Boolean = power.isIgnoringBatteryOptimizations(context.packageName)

    /** True on a phone with Samsung's sleeping-apps lists. */
    fun hasSamsungSleepingApps(): Boolean = context.packageManager.resolveActivity(samsungNeverSleeping(), 0) != null

    /**
     * Android's own dialog asking to let Sonic run in the background. Play
     * policy limits this to some kinds of apps; Sonic is installed by hand, and
     * a podcast app's scheduled refresh is the case it exists for.
     */
    @SuppressLint("BatteryLife")
    fun askUnrestricted(): Intent = Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, packageUri())

    /** The system list where the exemption can be taken back (an app cannot revoke it itself). */
    fun batterySettings(): Intent = Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)

    /** Samsung's "Never sleeping apps" list; the listener adds Sonic there with +. */
    fun samsungNeverSleeping(): Intent =
        Intent(SAMSUNG_ACTION).setPackage(SAMSUNG_PACKAGE).putExtra(SAMSUNG_LIST_EXTRA, SAMSUNG_NEVER_SLEEPING)

    /** Starts [intent] from [from], falling back to Sonic's own app settings if the phone has no such screen. */
    fun open(
        from: Context,
        intent: Intent,
    ) {
        try {
            from.startActivity(intent)
        } catch (missing: ActivityNotFoundException) {
            LogCategory.APP.log.w(missing, "no screen for %s on %s", intent.action, Build.MODEL)
            from.startActivity(
                Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, packageUri()),
            )
        }
    }

    private fun packageUri() = "package:${context.packageName}".toUri()

    companion object {
        const val SAMSUNG_ACTION = "com.samsung.android.sm.ACTION_OPEN_CHECKABLE_LISTACTIVITY"
        const val SAMSUNG_PACKAGE = "com.samsung.android.lool"
        const val SAMSUNG_LIST_EXTRA = "activity_type"

        /** 0 sleeping, 1 deep sleeping, 2 never sleeping. */
        const val SAMSUNG_NEVER_SLEEPING = 2
    }
}
