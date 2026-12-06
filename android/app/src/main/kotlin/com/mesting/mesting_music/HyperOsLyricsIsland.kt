package com.mesting.music

import android.content.Context
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.drawable.Icon
import android.icu.text.BreakIterator
import android.net.Uri
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.provider.Settings
import org.json.JSONObject

/** Adds the two text regions from Xiaomi's documented wide-island template.
 * This extends the existing lyric notification and needs no extra window. */
internal class HyperOsLyricsIsland(private val context: Context) {
    @Suppress("DEPRECATION")
    private val registeredApp: Boolean by lazy {
        runCatching {
            val supportsIslands = Settings.System.getInt(
                context.contentResolver, "notification_focus_protocol", 0,
            ) >= 3
            supportsIslands && !context.packageManager.getApplicationInfo(
                context.packageName, PackageManager.GET_META_DATA,
            ).metaData?.getString("com.xiaomi.xms.APP_ID").isNullOrBlank()
        }.getOrDefault(false)
    }
    private val mainHandler = Handler(Looper.getMainLooper())
    private var focusAllowed = false
    private var queryPending = false
    private var nextFocusCheck = 0L

    /** Xiaomi documents this as a potentially expensive call. Query off the
     * lyric thread and refresh the same notification when eligibility changes. */
    fun canShowWide(onChanged: () -> Unit): Boolean {
        if (!registeredApp) return false
        if (!queryPending && SystemClock.elapsedRealtime() >= nextFocusCheck) {
            queryPending = true
            Thread({
                val allowed = runCatching {
                    context.contentResolver.call(
                        Uri.parse("content://miui.statusbar.notification.public"),
                        "canShowFocus", null,
                        Bundle().apply { putString("package", context.packageName) },
                    )?.getBoolean("canShowFocus", false) == true
                }.getOrDefault(false)
                mainHandler.post {
                    queryPending = false
                    nextFocusCheck = SystemClock.elapsedRealtime() + 30_000L
                    if (focusAllowed != allowed) {
                        focusAllowed = allowed
                        onChanged()
                    }
                }
            }, "Mesting-HyperOS-Focus").start()
        }
        return focusAllowed
    }

    fun extras(left: String, right: String, title: String, line: String, art: Bitmap?): Bundle {
        val wide = JSONObject()
            .put("imageTextInfoLeft", JSONObject()
                .put("type", 1)
                .put("picInfo", coverPicture())
                .put("textInfo", smallText(left)))
            .put("textInfo", smallText(right))
        val small = JSONObject().put("picInfo", coverPicture())
        val island = JSONObject()
            .put("islandProperty", 1)
            .put("bigIslandArea", wide)
            .put("smallIslandArea", small)
        val content = JSONObject()
            .put("type", 1)
            .put("title", line)
            .put("content", title)
        val parameters = JSONObject().put("param_v2", JSONObject()
            .put("protocol", 1)
            .put("business", "music_lyrics")
            .put("updatable", true)
            .put("islandFirstFloat", false)
            .put("enableFloat", false)
            .put("filterWhenNoPermission", false)
            .put("ticker", right.trim().ifEmpty { left.trim() })
            .put("tickerPic", COVER)
            .put("tickerPicDark", COVER)
            .put("param_island", island)
            .put("baseInfo", content))
        return Bundle().apply {
            putString("miui.focus.param", parameters.toString())
            putBundle("miui.focus.pics", Bundle().apply {
                putParcelable(
                    COVER,
                    art?.let { Icon.createWithBitmap(it) }
                        ?: Icon.createWithResource(context, R.mipmap.ic_launcher),
                )
            })
        }
    }

    /** Request a stable text budget. SystemUI owns the actual measured width. */
    private fun fixedSlot(value: String): String {
        val text = value.trim()
        val result = StringBuilder()
        var used = 0
        val boundaries = BreakIterator.getCharacterInstance().apply { setText(text) }
        var start = boundaries.first()
        var end = boundaries.next()
        while (end != BreakIterator.DONE) {
            val width = if (text.codePointAt(start) < 0x80) 1 else 2
            if (used + width > SLOT_COLUMNS) break
            result.append(text, start, end)
            used += width
            start = end
            end = boundaries.next()
        }
        while (used < SLOT_COLUMNS) {
            result.append(FIGURE_SPACE)
            used++
        }
        return result.toString()
    }

    private fun coverPicture() = JSONObject().put("type", 1).put("pic", COVER)

    // HyperOS exposes the small trailing text style, but no font size or
    // maximum-width override. The right template requires a title field;
    // keep that slot zero-width so all visible text uses the small style.
    private fun smallText(text: String) = JSONObject()
        .put("title", "\u200B")
        .put("content", fixedSlot(text))
        .put("narrowFont", true)

    companion object {
        private const val SLOT_COLUMNS = 8
        private const val FIGURE_SPACE = '\u2007'
        const val COVER = "miui.focus.pic_mesting_lyrics_cover"
    }
}
