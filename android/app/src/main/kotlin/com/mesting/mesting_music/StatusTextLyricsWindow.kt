package com.mesting.music

import android.app.KeyguardManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.Color
import android.graphics.PixelFormat
import android.hardware.display.DisplayManager
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import android.text.TextUtils
import android.view.Display
import android.view.Gravity
import android.view.WindowInsets
import android.view.WindowManager
import android.widget.TextView
import androidx.core.content.ContextCompat
import kotlin.math.roundToInt

/** A text-only, touch-through overlay that belongs to the background audio engine. */
internal class StatusTextLyricsWindow(private val app: Context) {
    data class Content(
        val line: String,
        val x: Double,
        val y: Double,
        val width: Double,
        val color: Int,
    )

    private val type = if (Build.VERSION.SDK_INT >= 26)
        WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
    else @Suppress("DEPRECATION") WindowManager.LayoutParams.TYPE_PHONE
    private val context: Context by lazy {
        if (Build.VERSION.SDK_INT < 30) app else {
            val display = app.getSystemService(DisplayManager::class.java)
                .getDisplay(Display.DEFAULT_DISPLAY)
            display?.let { app.createDisplayContext(it).createWindowContext(type, null) } ?: app
        }
    }
    private val manager by lazy { context.getSystemService(WindowManager::class.java) }
    private val keyguard = app.getSystemService(KeyguardManager::class.java)
    private val power = app.getSystemService(PowerManager::class.java)
    private var content: Content? = null
    private var view: TextView? = null
    private var geometry: List<Int>? = null
    private val screenEvents = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (intent.action == Intent.ACTION_SCREEN_OFF) remove()
            else render()
        }
    }

    init {
        val filter = IntentFilter(Intent.ACTION_SCREEN_OFF).apply {
            addAction(Intent.ACTION_USER_PRESENT)
            addAction(Intent.ACTION_CONFIGURATION_CHANGED)
        }
        ContextCompat.registerReceiver(app, screenEvents, filter, ContextCompat.RECEIVER_NOT_EXPORTED)
    }

    fun publish(next: Content?) {
        content = next
        render()
    }

    fun dispose() {
        publish(null)
        app.unregisterReceiver(screenEvents)
    }

    private fun render() {
        val lyric = content
        if (lyric == null || !Settings.canDrawOverlays(app) ||
            !power.isInteractive || keyguard.isKeyguardLocked
        ) {
            remove()
            return
        }
        try {
            val params = layout(lyric)
            val nextGeometry = listOf(params.x, params.y, params.width, params.height)
            val existing = view
            if (existing == null) {
                val created = TextView(context).apply {
                    setSingleLine(true)
                    ellipsize = TextUtils.TruncateAt.MARQUEE
                    marqueeRepeatLimit = 1
                    isSelected = true
                    includeFontPadding = false
                    gravity = Gravity.CENTER_VERTICAL or Gravity.START
                    textSize = 13f
                    importantForAccessibility = TextView.IMPORTANT_FOR_ACCESSIBILITY_NO
                    setShadowLayer(1.5f, 0f, 1f, Color.BLACK)
                    text = lyric.line
                    setTextColor(lyric.color)
                }
                manager.addView(created, params)
                view = created
            } else {
                if (existing.text.toString() != lyric.line) existing.text = lyric.line
                if (existing.currentTextColor != lyric.color) existing.setTextColor(lyric.color)
                if (geometry != nextGeometry) manager.updateViewLayout(existing, params)
            }
            geometry = nextGeometry
        } catch (_: RuntimeException) {
            // Window policy and permission changes can happen while playing.
            remove()
        }
    }

    @Suppress("DEPRECATION")
    private fun layout(lyric: Content): WindowManager.LayoutParams {
        val density = context.resources.displayMetrics.density
        val metrics = if (Build.VERSION.SDK_INT >= 30) manager.currentWindowMetrics else null
        val screenWidth = metrics?.bounds?.width() ?: context.resources.displayMetrics.widthPixels
        val cutout = if (Build.VERSION.SDK_INT >= 30) metrics?.windowInsets?.displayCutout else null
        val statusInset = if (Build.VERSION.SDK_INT >= 30) {
            metrics?.windowInsets?.getInsetsIgnoringVisibility(WindowInsets.Type.statusBars())?.top
        } else null
        val statusHeight = (statusInset ?: 0).coerceAtLeast((26 * density).roundToInt())
        val leftEdge = maxOf(0, cutout?.safeInsetLeft ?: 0)
        // On a centered camera cutout, keep the complete text area to its left.
        val cutoutStart = cutout?.boundingRects?.filter { it.top < statusHeight && it.left > leftEdge }
            ?.minOfOrNull { it.left } ?: screenWidth
        val rightEdge = minOf(screenWidth / 2, cutoutStart).coerceAtLeast(leftEdge + 1)
        val width = (screenWidth * lyric.width).roundToInt().coerceIn(1, rightEdge - leftEdge)
        val lineHeight = (20 * density).roundToInt().coerceAtMost(statusHeight)
        return WindowManager.LayoutParams(
            width, lineHeight, type,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE or
                WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.TOP or Gravity.LEFT
            x = (screenWidth * lyric.x).roundToInt().coerceIn(leftEdge, rightEdge - width)
            y = ((statusHeight - lineHeight) * lyric.y).roundToInt()
            // Stay below Android's touch-obscuring limit for non-interactive overlays.
            alpha = 0.76f
            if (Build.VERSION.SDK_INT >= 28) {
                layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
            }
            if (Build.VERSION.SDK_INT >= 30) {
                fitInsetsTypes = 0
            } else {
                // Older window managers need this flag to lay out behind the status bar.
                flags = flags or WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS
            }
            title = "Mesting status lyrics"
        }
    }

    private fun remove() {
        view?.let { runCatching { manager.removeViewImmediate(it) } }
        view = null
        geometry = null
    }
}
