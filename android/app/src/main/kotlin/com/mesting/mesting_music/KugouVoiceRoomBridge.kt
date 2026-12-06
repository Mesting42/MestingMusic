package com.mesting.music

import android.Manifest
import android.app.Activity
import android.app.Application
import android.content.pm.PackageManager
import android.os.Handler
import android.os.Looper
import com.zego.zegoliveroom.ZegoLiveRoom
import com.zego.zegoliveroom.callback.IZegoLivePublisherCallback
import com.zego.zegoliveroom.callback.IZegoRoomCallback
import com.zego.zegoliveroom.constants.ZegoConstants
import com.zego.zegoliveroom.entity.ZegoPublishStreamQuality
import com.zego.zegoliveroom.entity.ZegoRoomInfo
import com.zego.zegoliveroom.entity.ZegoStreamInfo
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/** One explicitly opened pair room owns the SDK. All SDK callbacks return to
 * the main thread and check the session generation before publishing state. */
class KugouVoiceRoomBridge(
    private val activity: Activity,
    messenger: BinaryMessenger,
) {
    private val channel = MethodChannel(messenger, "com.mesting.music/kugou_voice_room")
    private val main = Handler(Looper.getMainLooper())
    private var engine: ZegoLiveRoom? = null
    private var generation = 0
    private var pending: MethodChannel.Result? = null
    private var joined = false
    private var foreground = true
    private var published = false
    private var publishFlag = 0
    private var stream = ""
    private var peer = ""
    private val playing = mutableSetOf<String>()

    init {
        channel.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "connect" -> connect(call, result)
                    "speak" -> {
                        check(joined && engine != null) { "Voice room disconnected" }
                        val enabled = call.argument<Boolean>("enabled") == true && foreground
                        if (enabled && !published) {
                            check(engine!!.startPublishing(stream, stream, publishFlag)) { "Publish rejected" }
                            published = true
                        }
                        engine!!.setCaptureVolume(if (enabled) 100 else 0)
                        engine!!.enableMic(enabled)
                        result.success(null)
                    }
                    "disconnect" -> { disconnect(); result.success(null) }
                    else -> result.notImplemented()
                }
            } catch (_: Throwable) {
                if (pending === result) pending = null
                if (call.method == "connect") disconnect() else mute()
                result.error("voice_unavailable", "语音连接未完成，请重试", null)
            }
        }
    }

    private fun state(connected: Boolean, error: String = "") {
        channel.invokeMethod("state", mapOf("connected" to connected, "error" to error))
    }

    private fun connect(call: MethodCall, result: MethodChannel.Result) {
        disconnect()
        check(activity.checkSelfPermission(Manifest.permission.RECORD_AUDIO) ==
            PackageManager.PERMISSION_GRANTED)
        val room = call.argument<String>("room").orEmpty()
        val user = call.argument<String>("user").orEmpty()
        peer = call.argument<String>("peer").orEmpty()
        val name = call.argument<String>("name").orEmpty().take(80)
        val appId = call.argument<Number>("appid")?.toLong() ?: 0
        val signature = call.argument<String>("signature").orEmpty()
        val digits = Regex("^[1-9][0-9]{0,19}$")
        check(digits.matches(room) && digits.matches(user) && digits.matches(peer) && user != peer)
        check(appId > 0 && signature.length <= 256)
        val sign = signature.split(',').map { it.removePrefix("0x").toInt(16).toByte() }.toByteArray()
        check(sign.size == 32)
        val host = call.argument<Boolean>("host") == true
        publishFlag = if (host) 2 else 0
        // ZegoKuqunUtil.generateStreamID uses this public stream naming format.
        stream = (if (host) "m_" else "") + "s_" + user +
            "_t_" + System.currentTimeMillis() + "_v_1"
        val session = ++generation
        ZegoLiveRoom.setSDKContext(object : ZegoLiveRoom.SDKContext {
            override fun getSoFullPath(): String? = null
            override fun getLogPath(): String = activity.cacheDir.resolve("kugou-voice-log").path
            override fun getAppContext(): Application = activity.application
        })
        ZegoLiveRoom.setTestEnv(false)
        ZegoLiveRoom.setAudioDeviceMode(2)
        ZegoLiveRoom.setVerbose(false)
        ZegoLiveRoom.setUser(user, if (name.isEmpty()) user else name)
        val sdk = ZegoLiveRoom()
        engine = sdk
        pending = result
        sdk.setZegoRoomCallback(object : IZegoRoomCallback {
            override fun onKickOut(code: Int, room: String?, reason: String?) = failed(session)
            override fun onDisconnect(code: Int, room: String?) = failed(session)
            override fun onTempBroken(code: Int, room: String?) = main.post {
                if (session == generation) {
                    mute()
                    state(false, "语音暂时断开，正在重连")
                }
            }.let { Unit }
            override fun onReconnect(code: Int, room: String?) = main.post {
                if (session == generation) {
                    joined = true
                    state(true)
                }
            }.let { Unit }
            override fun onStreamUpdated(type: Int, streams: Array<out ZegoStreamInfo>?, room: String?) {
                main.post {
                    if (session != generation) return@post
                    streams.orEmpty().filter { it.userID == peer }.forEach {
                        if (type == ZegoConstants.StreamUpdateType.Deleted) {
                            sdk.stopPlayingStream(it.streamID)
                            playing.remove(it.streamID)
                        } else if (type == ZegoConstants.StreamUpdateType.Added && playing.add(it.streamID)) {
                            sdk.startPlayingStream(it.streamID, null)
                        }
                    }
                }
            }
            override fun onFatalError(code: Int) = failed(session)
            override fun onTokenWillExpired(room: String?, remaining: Int) = failed(session)
            override fun onRoomInfoUpdated(info: ZegoRoomInfo?, room: String?) {}
            override fun onStreamExtraInfoUpdated(streams: Array<out ZegoStreamInfo>?, room: String?) {}
            override fun onRecvCustomCommand(user: String?, name: String?, command: String?, room: String?) {}
            override fun onNetworkQuality(user: String?, up: Int, down: Int) {}
        })
        sdk.setZegoLivePublisherCallback(object : IZegoLivePublisherCallback {
            override fun onPublishStateUpdate(code: Int, id: String?, info: java.util.HashMap<String, Any>?) {
                if (code != 0) failed(session)
            }
            override fun onJoinLiveRequest(seq: Int, user: String?, name: String?, room: String?) {}
            override fun onPublishQualityUpdate(id: String?, quality: ZegoPublishStreamQuality?) {}
            override fun onCaptureVideoSizeChangedTo(width: Int, height: Int) {}
            override fun onCaptureVideoFirstFrame() {}
            override fun onCaptureAudioFirstFrame() {}
        })
        // No camera or microphone capture starts when the user only listens.
        check(sdk.initSDK(appId, sign, activity.applicationContext))
        sdk.enableCamera(false)
        sdk.enableMic(false)
        sdk.setCaptureVolume(0)
        sdk.enableAGC(true)
        sdk.enableAECWhenHeadsetDetected(true)
        sdk.setLatencyMode(4)
        check(sdk.loginRoom(room, "followListen_$room", if (host) 1 else 2) { code, streams ->
            main.post {
                if (session != generation) return@post
                if (code != 0) { failed(session); return@post }
                joined = true
                streams.orEmpty().filter { it.userID == peer }.forEach {
                    if (playing.add(it.streamID)) sdk.startPlayingStream(it.streamID, null)
                }
                pending?.success(true)
                pending = null
                state(true)
            }
        })
        main.postDelayed({
            if (session == generation && pending != null) failed(session)
        }, 18_000)
    }

    private fun failed(session: Int) {
        main.post {
            if (session != generation) return@post
            disconnect()
            state(false, "语音连接未完成，请重新连接")
        }
    }

    private fun mute() {
        engine?.setCaptureVolume(0)
        engine?.enableMic(false)
    }

    fun foreground(value: Boolean) {
        foreground = value
        if (!value) mute()
    }

    private fun disconnect() {
        ++generation
        pending?.success(false)
        pending = null
        joined = false
        mute()
        val sdk = engine
        engine = null
        playing.forEach { sdk?.stopPlayingStream(it) }
        playing.clear()
        if (published) sdk?.stopPublishing()
        published = false
        sdk?.logoutRoom()
        sdk?.unInitSDK()
    }

    fun dispose() {
        disconnect()
        channel.setMethodCallHandler(null)
    }
}
