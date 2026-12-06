package asia.csnas.ringdownload;

import android.content.Context;
import android.net.ConnectivityManager;
import android.net.Network;
import android.net.NetworkCapabilities;
import android.os.Handler;
import android.os.Looper;
import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.plugin.common.EventChannel;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;

/** Per-engine network adapter. Network events contain no addresses or SSIDs.
 * The optional RTC tuner accepts only this SDK's local host bindings; it returns
 * aggregate status and never persists them. A failed query never authorizes sharing. */
public final class RingDownloadPlugin implements FlutterPlugin,
    MethodChannel.MethodCallHandler, EventChannel.StreamHandler {
  private ConnectivityManager manager;
  private MethodChannel methods;
  private EventChannel events;
  private EventChannel.EventSink sink;
  private ConnectivityManager.NetworkCallback callback;
  private final Handler main = new Handler(Looper.getMainLooper());
  private int generation;
  private RingRtcReceiveBuffer receiveBuffer;
  private RingSharingResources sharingResources;
  private EventChannel resourceEvents;
  private RingFileHashBridge fileHash;

  @Override public void onAttachedToEngine(FlutterPluginBinding binding) {
    fileHash = new RingFileHashBridge(new RingFileHashAndroid(binding.getApplicationContext()), main::post);
    receiveBuffer = new RingRtcReceiveBuffer();
    manager = (ConnectivityManager) binding.getApplicationContext()
        .getSystemService(Context.CONNECTIVITY_SERVICE);
    methods = new MethodChannel(binding.getBinaryMessenger(), "ring_download_sdk/network");
    events = new EventChannel(binding.getBinaryMessenger(), "ring_download_sdk/network_events");
    methods.setMethodCallHandler(this);
    events.setStreamHandler(this);
    sharingResources = new RingSharingResources(binding.getApplicationContext(), main, this::current);
    resourceEvents = new EventChannel(binding.getBinaryMessenger(), "ring_download_sdk/sharing_resources");
    resourceEvents.setStreamHandler(sharingResources);
  }

  @Override public void onMethodCall(MethodCall call, MethodChannel.Result result) {
    if ("hashFile".equals(call.method)) {
      Object id = call.argument("id"), path = call.argument("path");
      final RingFileHashBridge owner = fileHash;
      if (!(id instanceof String) || !(path instanceof String)) {
        result.success(hashResult(RingFileHashWorker.Result.status("error")));
      } else if (owner == null) {
        result.success(hashResult(RingFileHashWorker.Result.status("unavailable")));
      } else owner.hash((String)id, (String)path, value -> {
        // Result captures the ORIGINAL messenger/reply ID. Never substitute
        // this.methods or another engine's result. The old engine may be gone.
        try { result.success(hashResult(value)); }
        catch (RuntimeException ignored) { /* Original engine is already detached. */ }
      });
    } else if ("cancelFileHash".equals(call.method)) {
      Object id = call.argument("id");
      // This marks cancellation. Only the original hashFile completion proves
      // the reader has closed; Dart waits for that instead of racing fallback.
      result.success(fileHash != null && id instanceof String && fileHash.cancel((String)id));
    } else if ("getNetworkType".equals(call.method)) result.success(current());
    else if ("getSharingResources".equals(call.method)) {
      result.success(sharingResources == null ? null : sharingResources.snapshot());
    }
    else if ("beginRtcReceiveBuffer".equals(call.method)) {
      Object owner=call.argument("owner");
      result.success(receiveBuffer!=null && owner instanceof String && receiveBuffer.begin((String)owner));
    } else if ("closeRtcReceiveBuffer".equals(call.method)) {
      Object owner=call.argument("owner");
      result.success(receiveBuffer!=null && owner instanceof String && receiveBuffer.close((String)owner));
    } else if ("tuneRtcReceiveBuffer".equals(call.method) || "readRtcReceiveBuffer".equals(call.method) ||
        "tuneLargeRtcReceiveBuffer".equals(call.method)) {
      Object owner=call.argument("owner"),bindings=call.argument("bindings"),expires=call.argument("expiresAt");
      if(receiveBuffer==null || !(owner instanceof String) || !(bindings instanceof java.util.List) ||
          !(expires instanceof Long || expires instanceof Integer)) {
        result.success(java.util.Collections.singletonMap("code","invalid"));
      } else {
        RingRtcReceiveBuffer.Operation operation = RingRtcReceiveBuffer.Operation.TUNE;
        if ("readRtcReceiveBuffer".equals(call.method)) operation = RingRtcReceiveBuffer.Operation.READ;
        if ("tuneLargeRtcReceiveBuffer".equals(call.method)) operation = RingRtcReceiveBuffer.Operation.TUNE_LARGE;
        result.success(receiveBuffer.observe((String)owner,(java.util.List<?>)bindings,
            ((Number)expires).longValue(),operation));
      }
    }
    else result.notImplemented();
  }

  private static java.util.Map<String, Object> hashResult(RingFileHashWorker.Result value) {
    java.util.Map<String, Object> result = new java.util.HashMap<>();
    result.put("code", value.code);
    if ("ok".equals(value.code)) { result.put("sha256", value.sha256); result.put("bytes", value.bytes); }
    return result;
  }

  private String current() {
    try {
      if (manager == null) return "unknown";
      Network active = manager.getActiveNetwork();
      NetworkCapabilities caps = manager.getNetworkCapabilities(active);
      if (caps == null) return "unknown";
      if (caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)) {
        return caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED)
            ? "wifi_unmetered" : "wifi_metered";
      }
      return caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR)
          ? "cellular" : "unknown";
    } catch (RuntimeException ignored) { return "unknown"; }
  }

  @Override public void onListen(Object arguments, EventChannel.EventSink next) {
    stop();
    sink = next;
    final int owner = generation;
    if (manager != null) {
      callback = new ConnectivityManager.NetworkCallback() {
        @Override public void onAvailable(Network network) { emit(owner, next); }
        @Override public void onLost(Network network) { emit(owner, next); }
        @Override public void onCapabilitiesChanged(Network network, NetworkCapabilities caps) {
          emit(owner, next);
        }
      };
      try { manager.registerDefaultNetworkCallback(callback); }
      catch (RuntimeException ignored) { callback = null; }
    }
    next.success(current());
  }

  private void emit(int owner, EventChannel.EventSink target) {
    main.post(() -> {
      if (generation == owner && sink == target) target.success(current());
    });
  }

  private void stop() {
    generation++;
    sink = null;
    if (manager != null && callback != null) {
      try { manager.unregisterNetworkCallback(callback); }
      catch (RuntimeException ignored) { /* Already released or permission revoked. */ }
    }
    callback = null;
  }

  @Override public void onCancel(Object arguments) { stop(); }

  @Override public void onDetachedFromEngine(FlutterPluginBinding binding) {
    RingFileHashBridge hashOwner = fileHash;
    fileHash = null;
    if (hashOwner != null) hashOwner.close();
    if (sharingResources != null) sharingResources.stop();
    if (resourceEvents != null) resourceEvents.setStreamHandler(null);
    sharingResources = null;
    resourceEvents = null;
    if (receiveBuffer != null) receiveBuffer.detach();
    receiveBuffer = null;
    stop();
    methods.setMethodCallHandler(null);
    events.setStreamHandler(null);
    manager = null;
  }
}
