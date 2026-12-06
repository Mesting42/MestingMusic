package com.ryanheise.just_audio;

import android.content.Context;
import android.net.Uri;
import android.os.Handler;
import android.os.Looper;
import androidx.annotation.NonNull;
import androidx.media3.datasource.cache.CacheWriter;
import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel.MethodCallHandler;
import io.flutter.plugin.common.MethodChannel.Result;
import java.util.HashMap;
import java.util.List;
import java.util.ArrayList;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

public class MainMethodCallHandler implements MethodCallHandler {

    private final Context applicationContext;
    private final BinaryMessenger messenger;

    private final Map<String, AudioPlayer> players = new HashMap<>();
    private final ExecutorService prefixWorker = Executors.newSingleThreadExecutor();
    private final Handler main = new Handler(Looper.getMainLooper());
    private volatile PrefixRequest prefixRequest;

    private static final class PrefixRequest {
        volatile boolean cancelled;
        volatile CacheWriter writer;
        void cancel() {
            cancelled = true;
            if (writer != null) writer.cancel();
        }
    }

    private void cancelPrefix() {
        PrefixRequest previous = prefixRequest;
        if (previous != null) previous.cancel();
        prefixRequest = null;
    }

    public MainMethodCallHandler(Context applicationContext,
            BinaryMessenger messenger) {
        this.applicationContext = applicationContext;
        this.messenger = messenger;
    }

    @Override
    public void onMethodCall(MethodCall call, @NonNull Result result) {
        switch (call.method) {
        case "mestingKugouPlusAvailable":
            result.success(KugouPlusResources.supportsRuntime());
            break;
        case "mestCancelAudioPrefix":
            cancelPrefix();
            result.success(null);
            break;
        case "mestWarmAudioPrefix": {
            cancelPrefix();
            String key = call.argument("key");
            String url = call.argument("uri");
            Integer bytes = call.argument("bytes");
            if (!PlaybackPrefixCache.validKey(key) || url == null || bytes == null) {
                result.error("invalid-prefix", null, null);
                break;
            }
            Uri uri = Uri.parse(url);
            if (!("http".equals(uri.getScheme()) || "https".equals(uri.getScheme()))) {
                result.error("invalid-prefix", null, null);
                break;
            }
            Map<String, String> headers = AudioPlayer.castToStringMap(call.argument("headers"));
            PrefixRequest request = new PrefixRequest();
            prefixRequest = request;
            prefixWorker.execute(() -> {
                boolean ready = false;
                try {
                    if (!request.cancelled) {
                        request.writer = PlaybackPrefixCache.writer(applicationContext,
                                AudioPlayer.upstream(applicationContext, headers, true),
                                key, uri, bytes);
                        if (!request.cancelled) {
                            request.writer.cache();
                            ready = !request.cancelled;
                        }
                    }
                } catch (Exception ignored) {
                    // The real player owns playback errors and retries.
                }
                boolean success = ready;
                main.post(() -> {
                    if (prefixRequest == request) prefixRequest = null;
                    if (success) result.success(null);
                    else result.error("prefix-unavailable", null, null);
                });
            });
            break;
        }
        case "init": {
            String id = call.argument("id");
            if (players.containsKey(id)) {
                result.error("Platform player " + id + " already exists", null, null);
                break;
            }
            List<Object> rawAudioEffects = call.argument("androidAudioEffects");
            players.put(
                id,
                new AudioPlayer(
                    applicationContext,
                    messenger,
                    id,
                    call.argument("audioLoadConfiguration"),
                    rawAudioEffects,
                    call.argument("androidAudioOffloadPreferences"),
                    call.argument("androidOffloadSchedulingEnabled"),
		    call.argument("useLazyPreparation")
                )
            );
            result.success(null);
            break;
        }
        case "disposePlayer": {
            String id = call.argument("id");
            AudioPlayer player = players.get(id);
            if (player != null) {
                player.dispose();
                players.remove(id);
            }
            result.success(new HashMap<String, Object>());
            break;
        }
        case "disposeAllPlayers": {
            dispose();
            result.success(new HashMap<String, Object>());
            break;
        }
        default:
            result.notImplemented();
            break;
        }
    }

    void dispose() {
        cancelPrefix();
        for (AudioPlayer player : new ArrayList<AudioPlayer>(players.values())) {
            player.dispose();
        }
        players.clear();
    }

    void close() {
        dispose();
        prefixWorker.shutdown();
    }
}
