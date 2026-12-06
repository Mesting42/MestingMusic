package com.mesting.music

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.Bitmap
import android.media.MediaMetadata
import android.media.session.MediaController
import android.media.session.MediaSession
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import androidx.core.content.ContextCompat
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/** Stays with the audio engine when the Activity is backgrounded or recreated. */
class StatusBarLyricsPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    private lateinit var context: Context
    private lateinit var channel: MethodChannel
    private lateinit var notifications: NotificationManager
    private lateinit var hyperOsIsland: HyperOsLyricsIsland
    private lateinit var statusText: StatusTextLyricsWindow
    private var last: Lyric? = null
    private var dismissedMediaId: String? = null
    private var fallbackVisible = false
    private var coverMediaId: String? = null
    private var cover: Bitmap? = null
    private val handler = Handler(Looper.getMainLooper())
    private var coverRetryPending = false
    private var coverRetries = 0
    private val retryCover = Runnable {
        coverRetryPending = false
        val lyric = last ?: return@Runnable
        if (!fallbackVisible || lyric.mediaId == dismissedMediaId) return@Runnable
        if (mediaCover(lyric.mediaId) != null) {
            publish(lyric, refresh = true)
        } else {
            scheduleCoverRetry()
        }
    }

    private val dismissal = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (intent.action != DISMISS) return
            dismissedMediaId = last?.mediaId
            fallbackVisible = false
            cancelCoverRetry()
        }
    }

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        notifications = context.getSystemService(NotificationManager::class.java)
        hyperOsIsland = HyperOsLyricsIsland(context)
        statusText = StatusTextLyricsWindow(context)
        channel = MethodChannel(binding.binaryMessenger, "com.mesting.music/status_bar_lyrics")
        channel.setMethodCallHandler(this)
        ContextCompat.registerReceiver(
            context, dismissal, IntentFilter(DISMISS), ContextCompat.RECEIVER_NOT_EXPORTED,
        )
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
        context.unregisterReceiver(dismissal)
        publish(null, refresh = true)
        statusText.dispose()
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "selectPresentation" -> {
                val next = call.arguments as? String ?: "off"
                presentation = next
                // Retire old surfaces synchronously before acknowledging a new mode.
                if (next != "desktop") LyricsOverlayController.hide()
                if (next != "island") publish(null, refresh = true)
                if (next != "statusText") statusText.publish(null)
                result.success(null)
                return
            }
            "publishStatusText" -> {
                val line = call.argument<String>("line")
                statusText.publish(if (presentation == "statusText" && !line.isNullOrBlank())
                    StatusTextLyricsWindow.Content(
                        line = line,
                        x = (call.argument<Number>("x")?.toDouble() ?: 0.04).coerceIn(0.0, 0.45),
                        y = (call.argument<Number>("y")?.toDouble() ?: 0.5).coerceIn(0.0, 1.0),
                        width = (call.argument<Number>("width")?.toDouble() ?: 0.4).coerceIn(0.1, 0.49),
                        color = call.argument<Number>("color")?.toInt() ?: -1,
                    ) else null)
                result.success(null)
                return
            }
        }
        if (call.method != "publish") {
            result.notImplemented()
            return
        }
        val mediaId = call.argument<String>("mediaId")
        val line = call.argument<String>("line")
        val lyric = if (presentation == "island" && !mediaId.isNullOrEmpty() && !line.isNullOrBlank()) {
            Lyric(
                mediaId = mediaId,
                title = call.argument<String>("title").orEmpty(),
                line = line,
                segment = call.argument<String>("segment").orEmpty(),
                paddedSegment = call.argument<String>("paddedSegment"),
                islandLeft = call.argument<String>("islandLeft").orEmpty(),
                islandRight = call.argument<String>("islandRight").orEmpty(),
            )
        } else null
        publish(lyric, call.argument<Boolean>("refresh") == true)
        result.success(null)
    }

    fun refresh() = publish(last, refresh = true)

    private fun publish(lyric: Lyric?, refresh: Boolean) {
        if (!refresh && lyric == last) return
        val previous = last
        last = lyric
        if (previous?.mediaId != lyric?.mediaId) {
            coverMediaId = null
            cover = null
            cancelCoverRetry()
            coverRetries = if (lyric == null) 0 else 8
            if (lyric != null && dismissedMediaId != lyric.mediaId) dismissedMediaId = null
        }
        try {
            val inStatusBar = if (previous?.line != lyric?.line || refresh || !fallbackVisible)
                updateFlymeTicker(lyric?.line) else false
            if (lyric == null || inStatusBar || lyric.mediaId == dismissedMediaId) {
                if (fallbackVisible || refresh) notifications.cancel(LYRIC_NOTIFICATION)
                fallbackVisible = false
                return
            }
            if (!notifications.areNotificationsEnabled()) return
            val wideIsland = hyperOsIsland.canShowWide {
                if (last != null) refresh()
            } && (lyric.islandLeft.isNotBlank() || lyric.islandRight.isNotBlank())
            // A single notification must pick one status-bar renderer.
            // On HyperOS the promoted Android chip can win and hide the left region.
            val promote = !wideIsland && Build.VERSION.SDK_INT >= 36 &&
                notifications.canPostPromotedNotifications()
            // Only Android's compact chip receives the optional second
            // excerpt. The shade and Xiaomi template update at line boundaries.
            if (refresh || !fallbackVisible ||
                previous == null || previous.mediaId != lyric.mediaId || previous.title != lyric.title ||
                previous.line != lyric.line || (promote && previous.segment != lyric.segment)
            ) {
                postFallback(lyric, wideIsland, promote)
            }
        } catch (_: RuntimeException) {
            // A permission or notification-channel change must never stop playback.
        }
    }

    @Suppress("DEPRECATION")
    private fun updateFlymeTicker(line: String?): Boolean {
        val flags = flymeFlags ?: return false
        return try {
            // Decorate the app's active AudioService notification in place.
            // Flyme ignores ticker lyrics on a separately posted notification.
            val active = notifications.activeNotifications.firstOrNull {
                it.id == PLAYBACK_NOTIFICATION && it.tag == null &&
                    (Build.VERSION.SDK_INT < 26 || it.notification.channelId == PLAYBACK_CHANNEL) &&
                    it.notification.extras.getParcelable<android.os.Parcelable>(
                        Notification.EXTRA_MEDIA_SESSION,
                    ) != null &&
                    !it.notification.extras.getBoolean("com.mesting.music.together.mediaLease")
            } ?: return false
            val notification = active.notification.clone()
            val extras = notification.extras
            if (line == null) {
                if (!extras.containsKey(TICKER_MARKER)) return false
                notification.tickerText = extras.getCharSequence(TICKER_MARKER)
                extras.remove(TICKER_MARKER)
                notification.flags = notification.flags and flags.inv()
            } else {
                if (extras.containsKey(TICKER_MARKER) && notification.tickerText == line) return true
                if (!extras.containsKey(TICKER_MARKER)) {
                    extras.putCharSequence(TICKER_MARKER, notification.tickerText)
                }
                notification.tickerText = line
                notification.flags = notification.flags or flags
            }
            notification.flags = notification.flags or Notification.FLAG_ONLY_ALERT_ONCE
            notifications.notify(PLAYBACK_NOTIFICATION, notification)
            line != null
        } catch (_: RuntimeException) {
            false
        }
    }

    @Suppress("DEPRECATION")
    private fun postFallback(lyric: Lyric, wideIsland: Boolean, promote: Boolean) {
        if (Build.VERSION.SDK_INT >= 26) {
            if (notifications.getNotificationChannel(LYRIC_CHANNEL) == null) {
                notifications.createNotificationChannel(
                    NotificationChannel(LYRIC_CHANNEL, "播放歌词", NotificationManager.IMPORTANCE_LOW).apply {
                        setShowBadge(false)
                    },
                )
            }
        }
        val builder = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(context, LYRIC_CHANNEL)
            else Notification.Builder(context).setPriority(Notification.PRIORITY_LOW)
        val launch = context.packageManager.getLaunchIntentForPackage(context.packageName)
        val pendingFlags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        val dismiss = PendingIntent.getBroadcast(
            context, LYRIC_NOTIFICATION, Intent(DISMISS).setPackage(context.packageName), pendingFlags,
        )
        val title = lyric.title.ifBlank { "播放歌词" }
        // Keep the monochrome notification icon separate from the artwork:
        // SystemUI can tint small icons, while the vendor picture keeps color.
        builder.setSmallIcon(R.drawable.ic_stat_mesting)
            .setContentTitle(title)
            .setContentText(lyric.line)
            .setStyle(Notification.BigTextStyle().bigText(lyric.line))
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .setOnlyAlertOnce(true)
            .setShowWhen(false)
            .setOngoing(true)
            .setDeleteIntent(dismiss)
        if (launch != null) {
            builder.setContentIntent(PendingIntent.getActivity(context, LYRIC_NOTIFICATION, launch, pendingFlags))
        }
        val artwork = if (wideIsland || promote) mediaCover(lyric.mediaId) else null
        artwork?.let { builder.setLargeIcon(it) }
        if (Build.VERSION.SDK_INT >= 36 && promote) {
            // SystemUI may demote this to the same notification in the shade.
            // Only Xiaomi needs blank cells to stabilize its compact island.
            // The platform still decides how much of this text it can render.
            val compactText = if (Build.MANUFACTURER.equals("Xiaomi", ignoreCase = true))
                lyric.paddedSegment ?: lyric.segment else lyric.segment
            builder.setShortCriticalText(compactText)
            builder.addExtras(Bundle().apply {
                // The base Android 36 SDK does not expose this constant.
                putBoolean("android.requestPromotedOngoing", true)
            })
        }
        if (wideIsland) {
            builder.addExtras(hyperOsIsland.extras(
                lyric.islandLeft, lyric.islandRight, title, lyric.line, artwork,
            ))
        }
        notifications.notify(LYRIC_NOTIFICATION, builder.build())
        fallbackVisible = true
        if ((wideIsland || promote) && artwork == null) scheduleCoverRetry()
    }


    // MediaSession artwork can arrive after the lyrics. Refresh the same
    // notification when it does, even when the current lyric has not advanced.
    private fun scheduleCoverRetry() {
        if (coverRetryPending || coverRetries == 0) return
        coverRetryPending = true
        coverRetries--
        handler.postDelayed(retryCover, 400L)
    }

    private fun cancelCoverRetry() {
        handler.removeCallbacks(retryCover)
        coverRetryPending = false
    }

    @Suppress("DEPRECATION")
    private fun mediaCover(mediaId: String): Bitmap? {
        if (mediaId == coverMediaId) return cover
        return runCatching {
            val media = notifications.activeNotifications.firstOrNull {
                it.id == PLAYBACK_NOTIFICATION && it.tag == null &&
                    !it.notification.extras.getBoolean("com.mesting.music.together.mediaLease")
            }?.notification ?: return null
            val token = media.extras.getParcelable<MediaSession.Token>(
                Notification.EXTRA_MEDIA_SESSION,
            ) ?: return null
            val metadata = MediaController(context, token).metadata ?: return null
            if (metadata.getString(MediaMetadata.METADATA_KEY_MEDIA_ID) != mediaId) return null
            val art = metadata.getBitmap(MediaMetadata.METADATA_KEY_DISPLAY_ICON)
                ?: metadata.getBitmap(MediaMetadata.METADATA_KEY_ART)
                ?: metadata.getBitmap(MediaMetadata.METADATA_KEY_ALBUM_ART)
                ?: return null
            Bitmap.createScaledBitmap(art, 96, 96, true).also {
                coverMediaId = mediaId
                cover = it
            }
        }.getOrNull()
    }

    private data class Lyric(
        val mediaId: String,
        val title: String,
        val line: String,
        val segment: String,
        val paddedSegment: String?,
        val islandLeft: String,
        val islandRight: String,
    )

    internal companion object {
        private var presentation = "off"
        fun desktopSelected(): Boolean = presentation == "desktop"
        // Keep this identity in sync with the pinned audio_service 0.18.x player.
        const val PLAYBACK_NOTIFICATION = 1124
        const val PLAYBACK_CHANNEL = "com.mesting.music.playback"
        const val LYRIC_NOTIFICATION = 8673
        const val LYRIC_CHANNEL = "com.mesting.music.playback.lyrics"
        const val DISMISS = "com.mesting.music.DISMISS_PLAYBACK_LYRICS"
        const val TICKER_MARKER = "com.mesting.music.statusLyrics.originalTicker"

        // Flyme extends the framework Notification class. Probe for the actual
        // capability, since brand and Android version alone do not identify it.
        val flymeFlags: Int? by lazy {
            runCatching {
                Notification::class.java.getField("FLAG_ALWAYS_SHOW_TICKER").getInt(null) or
                    Notification::class.java.getField("FLAG_ONLY_UPDATE_TICKER").getInt(null)
            }.getOrNull()
        }
    }
}
