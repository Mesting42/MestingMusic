import '../../shared/widgets/music_activity_indicator.dart';
import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview_platform_interface/flutter_inappwebview_platform_interface.dart'
    as edge;
import 'package:flutter_inappwebview_windows/flutter_inappwebview_windows.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart'
    as web;

/// Supplies WebView2 for the existing Flutter navigation and script contracts
/// on Windows. The app's Android WebView registration remains authoritative.
class WindowsWebViewPlatform extends web.WebViewPlatform {
  static void register() {
    WindowsInAppWebViewPlatform.registerWith();
    web.WebViewPlatform.instance = WindowsWebViewPlatform();
  }

  /// The Windows plugin creates a fresh texture for a mounted WebView. Start
  /// navigation on that controller for rendering surfaces such as lyrics.
  static web.PlatformWebViewController createVisibleController() =>
      _WindowsWebViewController(
        const web.PlatformWebViewControllerCreationParams(),
        visibleOnly: true,
      );

  @override
  web.PlatformWebViewController createPlatformWebViewController(
    web.PlatformWebViewControllerCreationParams params,
  ) => _WindowsWebViewController(params);

  @override
  web.PlatformNavigationDelegate createPlatformNavigationDelegate(
    web.PlatformNavigationDelegateCreationParams params,
  ) => _WindowsNavigationDelegate(params);

  @override
  web.PlatformWebViewWidget createPlatformWebViewWidget(
    web.PlatformWebViewWidgetCreationParams params,
  ) => _WindowsWebViewWidget(params);
}

Future<void> disposeWindowsWebView(
  web.PlatformWebViewController? controller,
) async {
  if (controller is _WindowsWebViewController) await controller.close();
}

/// Reads the frame WebView2 has composited, including CSS backgrounds and
/// embedded preset canvases, before the lyric stage reveals its texture.
Future<Uint8List?> captureWindowsWebViewFrame(
  web.PlatformWebViewController controller,
) async {
  if (controller is! _WindowsWebViewController) return null;
  final native = await controller._ready;
  return native.takeScreenshot(
    screenshotConfiguration: edge.ScreenshotConfiguration(
      compressFormat: edge.CompressFormat.JPEG,
      quality: 84,
    ),
  );
}

class _WindowsNavigationDelegate extends web.PlatformNavigationDelegate {
  _WindowsNavigationDelegate(super.params) : super.implementation();

  web.NavigationRequestCallback? navigation;
  web.PageEventCallback? started;
  web.PageEventCallback? finished;
  web.ProgressCallback? progress;
  web.WebResourceErrorCallback? error;

  @override
  Future<void> setOnNavigationRequest(
    web.NavigationRequestCallback callback,
  ) async => navigation = callback;

  @override
  Future<void> setOnPageStarted(web.PageEventCallback callback) async =>
      started = callback;

  @override
  Future<void> setOnPageFinished(web.PageEventCallback callback) async =>
      finished = callback;

  @override
  Future<void> setOnProgress(web.ProgressCallback callback) async =>
      progress = callback;

  @override
  Future<void> setOnWebResourceError(
    web.WebResourceErrorCallback callback,
  ) async => error = callback;
}

class _WindowsWebViewController extends web.PlatformWebViewController {
  _WindowsWebViewController(super.params, {this.visibleOnly = false})
    : super.implementation();

  final bool visibleOnly;
  final _visibleReady = Completer<void>();

  final _settings = edge.InAppWebViewSettings(
    javaScriptEnabled: false,
    useShouldOverrideUrlLoading: true,
    javaScriptCanOpenWindowsAutomatically: false,
  );
  final _channels = <String, web.JavaScriptChannelParams>{};
  _WindowsNavigationDelegate? _delegate;
  edge.PlatformHeadlessInAppWebView? _headless;
  edge.PlatformInAppWebViewController? _native;
  Future<void>? _starting;
  bool _closed = false;

  Future<void> _ensureStarted() => _starting ??= _start();

  Future<void> _start() async {
    final created = Completer<void>();
    final headless = edge.PlatformHeadlessInAppWebView(
      edge.PlatformHeadlessInAppWebViewCreationParams(
        initialSettings: _settings,
        initialUserScripts: _scripts,
        // JavaScript can run while the scripted service is still off screen.
        onWebViewCreated: (controller) {
          _attach(controller);
          created.complete();
        },
        shouldOverrideUrlLoading: _navigationPolicy,
        onLoadStart: _started,
        onLoadStop: _finished,
        onProgressChanged: _progress,
        onReceivedError: _error,
      ),
    );
    _headless = headless;
    try {
      await headless.run();
      await created.future.timeout(const Duration(seconds: 20));
    } on Object {
      await headless.dispose();
      rethrow;
    }
  }

  UnmodifiableListView<edge.UserScript> get _scripts => UnmodifiableListView(
    _channels.keys.map(_scriptFor).toList(growable: false),
  );

  edge.UserScript _scriptFor(String name) => edge.UserScript(
    groupName: name,
    injectionTime: edge.UserScriptInjectionTime.AT_DOCUMENT_START,
    forMainFrameOnly: true,
    source:
        '''
(() => {
  if (window !== window.top) return;
  const name = ${jsonEncode(name)};
  window[name] = {
    postMessage(value) {
      const send = () => window.flutter_inappwebview.callHandler(name, String(value));
      if (window.flutter_inappwebview?.callHandler) send();
      else window.addEventListener('flutterInAppWebViewPlatformReady', send, {once: true});
    }
  };
})();
''',
  );

  void _attach(edge.PlatformInAppWebViewController controller) {
    if (_closed) return;
    _native = controller;
    for (final channel in _channels.values) {
      _attachChannel(controller, channel);
    }
    if (visibleOnly && !_visibleReady.isCompleted) _visibleReady.complete();
  }

  void _attachChannel(
    edge.PlatformInAppWebViewController controller,
    web.JavaScriptChannelParams channel,
  ) {
    controller.addJavaScriptHandler(
      handlerName: channel.name,
      callback: (arguments) {
        if (!_closed && arguments.isNotEmpty) {
          _channels[channel.name]?.onMessageReceived(
            web.JavaScriptMessage(message: arguments.first.toString()),
          );
        }
      },
    );
  }

  Future<edge.NavigationActionPolicy> _navigationPolicy(
    Object? _,
    edge.NavigationAction action,
  ) async {
    final url = action.request.url;
    if (url == null || _closed) return edge.NavigationActionPolicy.CANCEL;
    final decision = await _delegate?.navigation?.call(
      web.NavigationRequest(
        url: url.toString(),
        isMainFrame: action.isForMainFrame,
      ),
    );
    return decision == web.NavigationDecision.prevent
        ? edge.NavigationActionPolicy.CANCEL
        : edge.NavigationActionPolicy.ALLOW;
  }

  void _started(Object? _, edge.WebUri? url) {
    if (!_closed && url != null) _delegate?.started?.call(url.toString());
  }

  void _finished(Object? _, edge.WebUri? url) {
    if (!_closed && url != null) _delegate?.finished?.call(url.toString());
  }

  void _progress(Object? _, int value) {
    if (!_closed) _delegate?.progress?.call(value);
  }

  void _error(
    Object? _,
    edge.WebResourceRequest request,
    edge.WebResourceError error,
  ) {
    if (_closed) return;
    _delegate?.error?.call(
      web.WebResourceError(
        errorCode: error.type.toNativeValue() ?? -1,
        description: error.description,
        isForMainFrame: request.isForMainFrame,
        url: request.url.toString(),
      ),
    );
  }

  Future<edge.PlatformInAppWebViewController> get _ready async {
    if (_closed) throw StateError('Windows WebView has been closed');
    if (visibleOnly) {
      await _visibleReady.future;
    } else {
      await _ensureStarted();
    }
    if (_closed) throw StateError('Windows WebView has been closed');
    return _native!;
  }

  @override
  Future<void> setPlatformNavigationDelegate(
    web.PlatformNavigationDelegate handler,
  ) async {
    _delegate = handler as _WindowsNavigationDelegate;
  }

  @override
  Future<void> setJavaScriptMode(web.JavaScriptMode mode) async {
    _settings.javaScriptEnabled = mode == web.JavaScriptMode.unrestricted;
    await _native?.setSettings(settings: _settings);
  }

  @override
  Future<void> setBackgroundColor(Color color) async {
    _settings.transparentBackground = color.a == 0;
    await _native?.setSettings(settings: _settings);
  }

  @override
  Future<void> addJavaScriptChannel(web.JavaScriptChannelParams channel) async {
    _channels[channel.name] = channel;
    final existing = _native;
    if (existing != null) {
      _attachChannel(existing, channel);
      await existing.addUserScript(userScript: _scriptFor(channel.name));
    }
  }

  @override
  Future<void> removeJavaScriptChannel(String channelName) async {
    _channels.remove(channelName);
    _native?.removeJavaScriptHandler(handlerName: channelName);
    await _native?.removeUserScriptsByGroupName(groupName: channelName);
  }

  @override
  Future<void> loadRequest(web.LoadRequestParams params) async {
    final native = await _ready;
    await native.loadUrl(
      urlRequest: edge.URLRequest(
        url: edge.WebUri.uri(params.uri),
        method: params.method.name.toUpperCase(),
        headers: params.headers,
        body: params.body,
      ),
    );
  }

  @override
  Future<void> loadHtmlString(String html, {String? baseUrl}) async {
    final native = await _ready;
    await native.loadData(
      data: html,
      baseUrl: baseUrl == null ? null : edge.WebUri(baseUrl),
    );
  }

  @override
  Future<void> loadFlutterAsset(String key) async =>
      (await _ready).loadFile(assetFilePath: key);

  @override
  Future<void> runJavaScript(String script) async {
    await (await _ready).evaluateJavascript(source: script);
  }

  @override
  Future<void> clearCache() async => (await _ready).clearAllCache();

  @override
  Future<void> clearLocalStorage() => runJavaScript(
    'try { window.localStorage.clear(); window.sessionStorage.clear(); } catch (_) {}',
  );

  Widget visibleView(
    web.PlatformWebViewWidgetCreationParams params,
    BuildContext context,
  ) {
    return edge.PlatformInAppWebViewWidget(
      edge.PlatformInAppWebViewWidgetCreationParams(
        key: params.key,
        headlessWebView: _headless,
        layoutDirection: params.layoutDirection,
        gestureRecognizers: params.gestureRecognizers,
        initialSettings: _settings,
        initialUserScripts: _scripts,
        onWebViewCreated: (controller) =>
            _attach(controller as edge.PlatformInAppWebViewController),
        shouldOverrideUrlLoading: _navigationPolicy,
        onLoadStart: _started,
        onLoadStop: _finished,
        onProgressChanged: _progress,
        onReceivedError: _error,
      ),
    ).build(context);
  }

  // Visible WebView2 belongs to its widget; hidden scripting views belong to
  // their feature and are explicitly closed when that feature is disposed.
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _channels.clear();
    if (visibleOnly && !_visibleReady.isCompleted) _visibleReady.complete();
    await _headless?.dispose();
  }
}

class _WindowsWebViewWidget extends web.PlatformWebViewWidget {
  _WindowsWebViewWidget(super.params) : super.implementation();

  @override
  Widget build(BuildContext context) {
    final controller = params.controller as _WindowsWebViewController;
    return _WindowsWebViewHost(controller: controller, params: params);
  }
}

class _WindowsWebViewHost extends StatefulWidget {
  const _WindowsWebViewHost({required this.controller, required this.params});

  final _WindowsWebViewController controller;
  final web.PlatformWebViewWidgetCreationParams params;

  @override
  State<_WindowsWebViewHost> createState() => _WindowsWebViewHostState();
}

class _WindowsWebViewHostState extends State<_WindowsWebViewHost> {
  @override
  void dispose() {
    unawaited(widget.controller.close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    if (controller.visibleOnly) {
      return controller.visibleView(widget.params, context);
    }
    return FutureBuilder<void>(
      future: controller._ensureStarted(),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const Center(child: Text('网页暂时无法加载'));
        }
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: MusicActivityIndicator.windows());
        }
        return controller.visibleView(widget.params, context);
      },
    );
  }
}
