package com.mesting.music

import android.content.Context
import android.webkit.WebView
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewStartUpConfig
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugins.webviewflutter.WebViewFlutterAndroidExternalApi
import java.util.concurrent.Executors

/** Prepares Chromium after the Flutter lyric stage is visible. The stage can
 * keep drawing its fallback while startup work runs on the WebKit executor.
 */
internal object LyricsWebViewStartup {
    /** Confirm that the local scene is ready for the platform view's next draw. */
    fun awaitFrame(engine: FlutterEngine, identifier: Long?, result: MethodChannel.Result) {
        val view = identifier?.let { WebViewFlutterAndroidExternalApi.getWebView(engine, it) }
        if (identifier == null || view == null) {
            result.error("lyrics_webview_missing", null, null)
            return
        }
        view.postVisualStateCallback(identifier, object : WebView.VisualStateCallback() {
            override fun onComplete(requestId: Long) = result.success(null)
        })
    }

    @androidx.annotation.OptIn(WebViewCompat.ExperimentalAsyncStartUp::class)
    fun prepare(context: Context, result: MethodChannel.Result) {
        val worker = Executors.newSingleThreadExecutor()
        try {
            val config = WebViewStartUpConfig.Builder(worker).build()
            WebViewCompat.startUpWebView(context, config) {
                worker.shutdown()
                result.success(null)
            }
        } catch (_: RuntimeException) {
            worker.shutdown()
            result.error("lyrics_webview_startup", null, null)
        }
    }
}
