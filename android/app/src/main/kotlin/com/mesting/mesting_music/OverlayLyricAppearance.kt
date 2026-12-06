package com.mesting.music

import android.content.Context
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.ClipDrawable
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.InsetDrawable
import android.graphics.drawable.LayerDrawable
import android.graphics.drawable.StateListDrawable
import android.view.Gravity
import android.widget.SeekBar
import kotlin.math.roundToInt

/** Font selection is shared by the floating lyric and its live preview. */
internal enum class OverlayLyricFont(val key: String, val label: String) {
    SYSTEM("system", "系统"),
    LIGHT("light", "细黑"),
    SERIF("serif", "宋体"),
    KAI("kai", "楷体");

    private var bundled: Typeface? = null

    fun typeface(context: Context, emphasized: Boolean): Typeface = when (this) {
        SYSTEM -> if (emphasized) Typeface.DEFAULT_BOLD else Typeface.DEFAULT
        LIGHT -> Typeface.create("sans-serif-light", Typeface.NORMAL)
        SERIF -> load(context, "NotoSerifSC.ttf", Typeface.SERIF)
        KAI -> load(context, "LXGWWenKaiLite.ttf", Typeface.SERIF)
    }

    private fun load(context: Context, filename: String, fallback: Typeface): Typeface {
        bundled?.let { return it }
        return runCatching { Typeface.createFromAsset(context.assets, "flutter_assets/assets/lyric_stage/$filename") }
            .getOrDefault(fallback).also { bundled = it }
    }

    companion object {
        fun fromKey(key: String?) = entries.firstOrNull { it.key == key } ?: SYSTEM
    }
}

/** Native slider interaction with the player's thin rail and capsule geometry. */
internal object OverlayLyricSlider {
    fun apply(view: SeekBar, activeColor: Int) {
        val density = view.resources.displayMetrics.density
        fun dp(value: Float) = (value * density).roundToInt()
        fun pill(color: Int, width: Float, height: Float) = GradientDrawable().apply {
            setColor(color)
            cornerRadius = dp(height).toFloat() / 2
            setSize(dp(width), dp(height))
        }
        view.progressTintList = null
        view.progressBackgroundTintList = null
        view.thumbTintList = null
        val rail = LayerDrawable(arrayOf(
            pill(0x38263956, 4f, 4f),
            ClipDrawable(pill(activeColor, 4f, 4f), Gravity.START, ClipDrawable.HORIZONTAL),
        )).apply {
            setId(0, android.R.id.background)
            setId(1, android.R.id.progress)
            for (index in 0..1) {
                setLayerHeight(index, dp(4f))
                setLayerGravity(index, Gravity.FILL_HORIZONTAL or Gravity.CENTER_VERTICAL)
            }
        }
        view.progressDrawable = rail
        view.thumb = StateListDrawable().apply {
            addState(intArrayOf(android.R.attr.state_pressed), pill(0xE8FFFFFF.toInt(), 22f, 14f))
            addState(intArrayOf(), InsetDrawable(pill(Color.WHITE, 14f, 10f), dp(4f), dp(2f), dp(4f), dp(2f)))
        }
        view.thumbOffset = dp(11f)
        view.splitTrack = false
    }
}
