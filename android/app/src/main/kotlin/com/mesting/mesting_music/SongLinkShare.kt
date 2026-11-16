package com.mesting.music

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.Intent
import android.net.Uri
import androidx.core.content.FileProvider
import java.io.File
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/** Native launch only. WeChat owns recipient selection and final confirmation.
 * Keep this independent from diagnostics, image saving and audio resolution. */
internal object SongLinkShare {
    fun openPng(activity: Activity, call: MethodCall, result: MethodChannel.Result) {
        val bytes = call.argument<ByteArray>("bytes")
        val signature = byteArrayOf(-119, 80, 78, 71, 13, 10, 26, 10)
        if (bytes == null || bytes.size !in 9..4_194_304 ||
            !signature.indices.all { bytes[it] == signature[it] }) {
            result.error("invalid_png", "听歌报告图片不可用", null)
            return
        }
        try {
            val directory = File(activity.cacheDir, "share_reports")
            if (!directory.exists() && !directory.mkdirs()) error("Cache unavailable")
            // Keep a few reports available to the recipient app and bound this cache.
            directory.listFiles()?.filter { it.name.matches(Regex("listen-report-[0-9]+[.]png")) }
                ?.sortedByDescending { it.lastModified() }?.drop(8)?.forEach { it.delete() }
            val file = File(directory, "listen-report-${System.nanoTime()}.png")
            file.writeBytes(bytes)
            val uri = FileProvider.getUriForFile(
                activity, "${activity.packageName}.update_files", file,
            )
            val title = call.argument<String>("title")?.take(80) ?: "分享听歌报告"
            val intent = Intent(Intent.ACTION_SEND).apply {
                type = "image/png"
                putExtra(Intent.EXTRA_STREAM, uri)
                clipData = ClipData.newRawUri(title, uri)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            activity.startActivity(Intent.createChooser(intent, title))
            result.success(null)
        } catch (_: Exception) {
            result.error("share_failed", "暂时无法分享听歌报告", null)
        }
    }

    fun openWeChat(activity: Activity, call: MethodCall, result: MethodChannel.Result) {
        openTextTarget(activity, call, result, "com.tencent.mm", "请先安装微信，再分享给好友")
    }

    fun openWeChatTimeline(activity: Activity, call: MethodCall, result: MethodChannel.Result) {
        openTextTarget(activity, call, result, "com.tencent.mm", "请先安装微信，再分享至朋友圈")
    }

    fun openQQ(activity: Activity, call: MethodCall, result: MethodChannel.Result) {
        openTextTarget(activity, call, result, "com.tencent.mobileqq", "请先安装QQ，再分享给好友")
    }

    private fun openTextTarget(
        activity: Activity,
        call: MethodCall,
        result: MethodChannel.Result,
        packageName: String,
        unavailableMessage: String,
    ) {
        val url = call.argument<String>("url")?.trim().orEmpty()
        val uri = Uri.parse(url)
        if (url.length > 2048 || uri.scheme !in listOf("https", "http") ||
            uri.host.isNullOrBlank() || !uri.userInfo.isNullOrEmpty()) {
            result.error("invalid_url", "歌曲链接不可用", null)
            return
        }
        val intent = Intent(Intent.ACTION_SEND).apply {
            type = "text/plain"
            putExtra(Intent.EXTRA_TEXT, url)
            setPackage(packageName)
        }
        try {
            activity.startActivity(intent)
            result.success(null)
        } catch (_: ActivityNotFoundException) {
            result.error("share_target_unavailable", unavailableMessage, null)
        } catch (_: Exception) {
            result.error("share_failed", "暂时无法打开微信，请稍后重试", null)
        }
    }
}
