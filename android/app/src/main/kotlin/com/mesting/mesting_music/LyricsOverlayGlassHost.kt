package com.mesting.music

import android.app.Dialog
import android.content.Context
import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.view.View
import android.view.Window
import android.view.WindowManager
import java.util.function.Consumer
import kotlin.math.roundToInt

/** Native glass for the desktop overlay. A real overlay WINDOW is necessary:
 * blurring a lyric View with RenderEffect would blur its text, not wallpaper.
 * Android 12+ supplies bounded background blur; older/disabled systems receive
 * a legible translucent tint without screen capture or private system APIs. */
internal class LyricsOverlayGlassHost(private val context: Context) {
    enum class Surface { LYRICS, CONTROLS, SETTINGS }

    private val manager = context.getSystemService(Context.WINDOW_SERVICE) as WindowManager
    private val dialog = Dialog(context, R.style.MestingLyricsOverlay)
    private var surface = Surface.LYRICS
    private val blurListener = Consumer<Boolean> { renderAppearance() }
    private var listening = false

    fun show(content: View, params: WindowManager.LayoutParams) {
        dialog.requestWindowFeature(Window.FEATURE_NO_TITLE)
        dialog.setCancelable(false)
        dialog.setContentView(content)
        dialog.window?.apply {
            setType(params.type)
            attributes = params
            decorView.setPadding(0, 0, 0, 0)
        }
        dialog.show()
        update(params)
        if (Build.VERSION.SDK_INT >= 31) {
            manager.addCrossWindowBlurEnabledListener(context.mainExecutor, blurListener)
            listening = true
        }
        renderAppearance()
    }

    fun update(params: WindowManager.LayoutParams) {
        dialog.window?.attributes = params
    }

    fun appearance(next: Surface) {
        if (next == surface) return
        surface = next
        renderAppearance()
    }

    private fun renderAppearance() {
        if (surface == Surface.LYRICS) {
            // The lyric layer and its touch-through window have no tinted surface.
            dialog.window?.apply {
                setBackgroundDrawable(android.graphics.drawable.ColorDrawable(Color.TRANSPARENT))
                if (Build.VERSION.SDK_INT >= 31) setBackgroundBlurRadius(0)
                decorView.elevation = 0f
            }
            return
        }
        val blur = Build.VERSION.SDK_INT >= 31 && manager.isCrossWindowBlurEnabled
        val settings = surface == Surface.SETTINGS
        // Both panels use the same optics. The controls keep a darker tint
        // for their white lyrics and icons; settings use the light material.
        val colors = if (settings) {
            if (blur) intArrayOf(Color.parseColor("#90FFFFFF"), Color.parseColor("#80F2F2F7"))
            else intArrayOf(Color.parseColor("#E8FFFFFF"), Color.parseColor("#DDF2F2F7"))
        } else {
            if (blur) intArrayOf(Color.parseColor("#8829364D"), Color.parseColor("#77202739"))
            else intArrayOf(Color.parseColor("#CF29364D"), Color.parseColor("#C0202739"))
        }
        val glass = GradientDrawable(
            GradientDrawable.Orientation.TL_BR,
            colors,
        ).apply {
            cornerRadius = dp(29).toFloat()
            setStroke(dp(1), Color.parseColor(if (settings) "#CCFFFFFF" else "#70FFFFFF"))
        }
        dialog.window?.apply {
            setBackgroundDrawable(glass)
            if (Build.VERSION.SDK_INT >= 31) setBackgroundBlurRadius(if (blur) dp(12) else 0)
            decorView.elevation = dp(8).toFloat()
        }
    }

    fun dismiss() {
        if (Build.VERSION.SDK_INT >= 31 && listening) {
            manager.removeCrossWindowBlurEnabledListener(blurListener)
        }
        listening = false
        dialog.dismiss()
    }
    private fun dp(value: Int) = (value * context.resources.displayMetrics.density).roundToInt()
}
