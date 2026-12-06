package com.mesting.music

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** Starts the public free-listening task in NetEase's installed Android app. */
internal class NeteaseOfficialFreeListenBridge(
    private val activity: Activity,
    messenger: BinaryMessenger,
) {
    private val channel = MethodChannel(messenger, "com.mesting.music/netease_free_listen")

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "open" -> result.success(open(call.arguments as? String))
                else -> result.notImplemented()
            }
        }
    }

    fun dispose() = channel.setMethodCallHandler(null)

    private fun open(rawEntry: String?): String {
        if (rawEntry == null || rawEntry.length > 65536 || activity.isFinishing || activity.isDestroyed) {
            return "unavailable"
        }
        val uri = Uri.parse(rawEntry)
        if (uri.scheme != "orpheus" || uri.encodedAuthority !in officialAuthorities ||
            uri.encodedPath != "/motivationAd/show" || uri.encodedFragment != null
        ) return "unavailable"

        // Repeat the route and field checks at the Android boundary. The task
        // URI is the only data sent to NetEase; no login or callback extras.
        if (uri.queryParameterNames.any { it !in taskFields || uri.getQueryParameters(it).size != 1 }) {
            return "unavailable"
        }
        val position = uri.getQueryParameter("adPosition")?.toIntOrNull()
        val resource = uri.getQueryParameter("resourceId")
        if (position == null || position <= 0 || resource.isNullOrBlank() ||
            resource.length > 256 || resource.any { it.isISOControl() }
        ) return "unavailable"

        val intent = Intent(Intent.ACTION_VIEW, uri)
            .addCategory(Intent.CATEGORY_BROWSABLE)
            .setPackage(officialPackage)
        return try {
            activity.startActivity(intent)
            "opened"
        } catch (_: ActivityNotFoundException) {
            if (isInstalled()) "unavailable" else "notInstalled"
        } catch (_: SecurityException) {
            "unavailable"
        }
    }

    @Suppress("DEPRECATION")
    private fun isInstalled(): Boolean = try {
        activity.packageManager.getApplicationInfo(officialPackage, 0)
        true
    } catch (_: PackageManager.NameNotFoundException) {
        false
    }

    private companion object {
        const val officialPackage = "com.netease.cloudmusic"
        val officialAuthorities = setOf("nm", "ne")
        val taskFields = setOf(
            "adPosition", "resourceId", "source", "ext", "backupUrl",
            "isNeedGetRights", "isShowEndToast", "showRightsEndDialog", "isNeedResume", "isNeedMute",
        )
    }
}
