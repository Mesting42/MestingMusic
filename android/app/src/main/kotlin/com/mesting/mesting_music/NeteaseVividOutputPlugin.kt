package com.mesting.music

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioTrack
import android.os.Build
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodChannel
import java.io.File

/** Gives the playback owner the installed decoder and the current media route's channel layout. */
class NeteaseVividOutputPlugin : FlutterPlugin {
    private var channel: MethodChannel? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel = MethodChannel(binding.binaryMessenger, "com.mesting.music/netease_vivid")
        channel?.setMethodCallHandler { call, result ->
            if (call.method != "output") {
                result.notImplemented()
            } else {
                result.success(runCatching { output(binding.applicationContext) }.getOrNull())
            }
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setMethodCallHandler(null)
        channel = null
    }

    private fun output(context: Context): Map<String, Any>? {
        val directory = context.applicationInfo.nativeLibraryDir
        val decoder = File(directory, "libmesting_av3a.so")
        val probe = File(directory, "libmesting_av3a_probe.so")
        if (!decoder.canExecute() || !probe.canExecute()) {
            return mapOf("reason" to "decoderUnavailable")
        }
        val manager = context.getSystemService(AudioManager::class.java) ?: return null
        val attributes = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_MEDIA)
            .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
            .build()

        val layouts = listOf(
            8 to AudioFormat.CHANNEL_OUT_7POINT1_SURROUND,
            6 to AudioFormat.CHANNEL_OUT_5POINT1,
            4 to AudioFormat.CHANNEL_OUT_QUAD,
        )
        var spatialDisabled = false
        val supported = layouts.filter { (_, mask) ->
            val format = AudioFormat.Builder()
                .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                .setSampleRate(48000)
                .setChannelMask(mask)
                .build()
            // Feed discrete PCM to Android. Headphones can use the system
            // spatializer and a supported direct route can carry each channel.
            val spatial = Build.VERSION.SDK_INT >= 32 && manager.spatializer.run {
                val capable = isAvailable && canBeSpatialized(attributes, format)
                if (capable && !isEnabled) spatialDisabled = true
                capable && isEnabled
            }
            val direct = when {
                Build.VERSION.SDK_INT >= 33 -> AudioManager.getDirectPlaybackSupport(format, attributes) !=
                    AudioManager.DIRECT_PLAYBACK_NOT_SUPPORTED
                Build.VERSION.SDK_INT >= 29 -> AudioTrack.isDirectPlaybackSupported(format, attributes)
                else -> false
            }
            spatial || direct
        }.map { it.first }
        if (supported.isEmpty()) {
            return mapOf("reason" to if (spatialDisabled) "spatialDisabled" else "routeUnsupported")
        }
        return mapOf("decoder" to decoder.path, "probe" to probe.path, "channels" to supported)
    }
}
