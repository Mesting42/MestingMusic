import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview_platform_interface/flutter_inappwebview_platform_interface.dart'
    as edge;
import 'package:flutter_inappwebview_windows/flutter_inappwebview_windows.dart';

import 'qishui_api.dart';
import 'qishui_models.dart';
import 'qishui_qr_login.dart';

enum _VerificationResult { verified, cancelled, failed, timedOut }

/// A private WebView2 profile belongs to one QR transaction. The pinned
/// Passport assets and official challenge share this profile and HTTPS origin.
class WindowsQishuiQrGateway implements QishuiQrGateway {
  WindowsQishuiQrGateway(this.navigator);

  final NavigatorState? Function() navigator;
  static const _assetRoot =
      'third_party/qishui_web_auth/android-assets/qishui-web-auth/';
  static const _host = QishuiQrLogin.host;
  static const _origin = 'https://$_host/';
  static const _assetPath = '/__mesting_qr/';
  static const _loginPage = 'security_host.html';
  static const _verifyPage = 'soda_verify.html';
  static const _assets = {
    _loginPage,
    _verifyPage,
    'react.js',
    'react-dom.js',
    'sdk-glue.js',
    'bdms.js',
  };
  static const _sdkHosts = {
    _host,
    'lf-c-flwb.bytetos.com',
    'lf-headquarters-speed.yhgfb-cn-static.com',
  };

  Future<void>? _starting;
  Directory? _directory;
  WindowsWebViewEnvironment? _environment;
  WindowsHeadlessInAppWebView? _headless;
  edge.PlatformInAppWebViewController? _controller;
  DialogRoute<_VerificationResult>? _verificationRoute;
  String? _flow;
  bool _closed = false;

  static edge.InAppWebViewSettings _settings() => edge.InAppWebViewSettings(
    javaScriptEnabled: true,
    javaScriptCanOpenWindowsAutomatically: false,
    useShouldInterceptRequest: true,
    useShouldOverrideUrlLoading: true,
    isInspectable: false,
  );

  static edge.URLRequest _page(String name) =>
      edge.URLRequest(url: edge.WebUri('https://$_host$_assetPath$name'));

  static bool _secure(Uri uri) =>
      uri.scheme == 'https' &&
      uri.userInfo.isEmpty &&
      (!uri.hasPort || uri.port == 443);

  static Future<edge.NavigationActionPolicy> _navigation(
    dynamic _,
    edge.NavigationAction action,
  ) async {
    final uri = action.request.url;
    final allowed =
        uri != null &&
        _secure(uri) &&
        (uri.host == _host && uri.path.startsWith(_assetPath) ||
            QishuiQrLogin.trustedRedirect(uri));
    return allowed
        ? edge.NavigationActionPolicy.ALLOW
        : edge.NavigationActionPolicy.CANCEL;
  }

  static Future<edge.WebResourceResponse?> _intercept(
    dynamic _,
    edge.WebResourceRequest request,
  ) async {
    final uri = request.url;
    if (!_secure(uri)) return null;
    final name = uri.pathSegments.lastOrNull;
    if (name == null || !_assets.contains(name)) return null;
    final local =
        uri.host == _host && uri.path == '$_assetPath$name' ||
        name == 'bdms.js' && _sdkHosts.contains(uri.host);
    if (!local) return null;
    final asset = await rootBundle.load('$_assetRoot$name');
    final mime = name.endsWith('.html')
        ? 'text/html'
        : 'application/javascript';
    return edge.WebResourceResponse(
      data: asset.buffer.asUint8List(asset.offsetInBytes, asset.lengthInBytes),
      contentType: '$mime; charset=utf-8',
      contentEncoding: null,
      statusCode: 200,
      reasonPhrase: 'OK',
      headers: {'Cache-Control': 'no-store'},
    );
  }

  void _check(String id) {
    if (_closed || _flow != id) throw const QishuiException('汽水登录已取消');
  }

  @override
  Future<void> begin(String flowId, String msToken) {
    if (_closed || _starting != null) {
      throw const QishuiException('请重新打开汽水登录页');
    }
    _flow = flowId;
    return _starting = _start(flowId, msToken);
  }

  Future<void> _start(String id, String nonce) async {
    if (await WindowsWebViewEnvironment.static().getAvailableVersion() ==
        null) {
      throw const QishuiException('汽水扫码登录需要 Microsoft Edge WebView2 运行时');
    }
    _check(id);
    final directory = _directory = await Directory.systemTemp.createTemp(
      'mesting-qishui-qr-',
    );
    _check(id);
    final environment = _environment = await WindowsWebViewEnvironment.static()
        .create(
          settings: edge.WebViewEnvironmentSettings(
            userDataFolder: directory.path,
          ),
        );
    _check(id);
    final created = Completer<edge.PlatformInAppWebViewController>();
    final loaded = Completer<void>();
    final web = _headless = WindowsHeadlessInAppWebView(
      WindowsHeadlessInAppWebViewCreationParams(
        webViewEnvironment: environment,
        initialSettings: _settings(),
        initialUrlRequest: _page(_loginPage),
        shouldOverrideUrlLoading: _navigation,
        shouldInterceptRequest: _intercept,
        onWebViewCreated: (controller) {
          if (!created.isCompleted) created.complete(controller);
        },
        onLoadStop: (_, uri) {
          if (uri?.path == '$_assetPath$_loginPage' && !loaded.isCompleted) {
            loaded.complete();
          }
        },
      ),
    );
    await web.run();
    try {
      final controller = _controller = await created.future.timeout(
        const Duration(seconds: 15),
      );
      await loaded.future.timeout(const Duration(seconds: 20));
      await _waitForSdk(controller, id, 'window.__qishuiRequest');
      final seeded = await controller
          .callAsyncJavaScript(
            functionBody: """
          localStorage.setItem('xmst', nonce);
          localStorage.setItem('xmsty', nonce);
          return true;
        """,
            arguments: {'nonce': nonce},
          )
          .timeout(const Duration(seconds: 5));
      _check(id);
      if (seeded?.value != true) {
        throw const QishuiException('汽水扫码会话初始化失败，请重新生成二维码');
      }
    } on TimeoutException {
      throw const QishuiException('汽水安全组件加载超时，请重新生成二维码');
    }
  }

  Future<void> _waitForSdk(
    edge.PlatformInAppWebViewController controller,
    String id,
    String entry,
  ) async {
    final limit = Stopwatch()..start();
    while (limit.elapsed < const Duration(seconds: 12)) {
      _check(id);
      final ready = await controller
          .evaluateJavascript(source: 'Boolean(window.bdms && $entry)')
          .timeout(const Duration(seconds: 3));
      if (ready == true) return;
      await Future<void>.delayed(const Duration(milliseconds: 180));
    }
    throw const QishuiException('汽水安全组件加载超时，请重新生成二维码');
  }

  @override
  Future<bool> openScanner(String flowId) async => false;

  @override
  Future<Map<String, dynamic>> request(
    String flowId,
    String method,
    Uri uri,
    Map<String, String> headers,
    String? body,
  ) async {
    _check(flowId);
    final redirect = method == 'GET' && QishuiQrLogin.trustedRedirect(uri);
    final scoped =
        _secure(uri) &&
        uri.host == _host &&
        switch ((method, uri.path)) {
          ('GET', '/passport/web/get_qrcode/') ||
          ('POST', '/passport/web/check_qrconnect/') ||
          ('GET', '/luna/pc/me') => true,
          _ => false,
        };
    if (!scoped && !redirect) throw const QishuiException('汽水登录请求地址无效');
    final controller = _controller!;
    final result = await controller
        .callAsyncJavaScript(
          functionBody: """
        const reply = await window.__qishuiRequest(request);
        return {status: reply.status, responseURL: reply.responseURL,
                body: reply.body?.length < 1048576 ? reply.body : null};
      """,
          arguments: {
            'request': {
              'method': method,
              'url': uri.toString(),
              'headers': headers,
              'body': body,
              'timeout': 15000,
            },
          },
        )
        .timeout(const Duration(seconds: 18));
    _check(flowId);
    final envelope = sodaMap(result?.value);
    if (envelope['status'] != 200) {
      throw const QishuiException('汽水扫码请求未完成，请稍后重试');
    }
    if (redirect) return const {};
    if (uri.path.startsWith('/passport/web/')) {
      final url = envelope['responseURL'];
      final actual = url is String ? Uri.tryParse(url) : null;
      if ((actual?.queryParameters['a_bogus']?.length ?? 0) < 40) {
        throw const QishuiException('汽水安全组件尚未完成签名，请重新生成二维码');
      }
    }
    try {
      final raw = envelope['body'];
      final decoded = raw is String ? jsonDecode(raw) : null;
      if (decoded is Map<String, dynamic>) return decoded;
    } on FormatException {
      // Do not surface the server response or transaction values on failure.
    }
    throw const QishuiException('汽水扫码响应无效');
  }

  @override
  Future<List<Map<String, String>>> cookies(String flowId) async {
    _check(flowId);
    final manager = WindowsCookieManager.instance(
      webViewEnvironment: _environment,
    );
    final rows = await manager.getCookies(url: edge.WebUri(_origin));
    _check(flowId);
    return [
      for (final cookie in rows)
        if ({_host, '.$_host', '.qishui.com'}.contains(cookie.domain))
          {
            'name': cookie.name,
            'value': cookie.value.toString(),
            'domain': cookie.domain!.replaceFirst(RegExp(r'^\.'), ''),
            'path': cookie.path ?? '/',
            'hostOnly': (!cookie.domain!.startsWith('.')).toString(),
            'secure': (cookie.isSecure ?? true).toString(),
            // The Windows plugin currently passes CDP's seconds through
            // an interface documented in milliseconds.
            if (cookie.expiresDate case final expiry?)
              if (expiry > 0 && cookie.isSessionOnly != true)
                'expires': DateTime.fromMillisecondsSinceEpoch(
                  expiry < 100000000000 ? expiry * 1000 : expiry,
                ).toUtc().toIso8601String(),
          },
    ];
  }

  @override
  Future<bool> verify(
    String flowId,
    Map<String, dynamic> decision,
    Map<String, String> params,
  ) async {
    _check(flowId);
    final owner = navigator();
    if (owner == null || !owner.mounted) return false;
    var started = false;
    late final DialogRoute<_VerificationResult> route;
    Timer? deadline;
    void finish(_VerificationResult result) {
      if (_closed || !owner.mounted || !route.isActive) return;
      if (route.isCurrent) {
        owner.pop(result);
      } else {
        owner.removeRoute(route, result);
      }
    }

    route = _verificationRoute = DialogRoute<_VerificationResult>(
      context: owner.context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: const Text('汽水安全验证'),
        content: SizedBox(
          width: 540,
          height: 430,
          child: WindowsInAppWebViewWidget(
            WindowsInAppWebViewWidgetCreationParams(
              webViewEnvironment: _environment,
              initialSettings: _settings(),
              initialUrlRequest: _page(_verifyPage),
              shouldOverrideUrlLoading: _navigation,
              shouldInterceptRequest: _intercept,
              onLoadStop: (controller, url) async {
                if (started ||
                    url == null ||
                    !_secure(url) ||
                    url.host != _host ||
                    url.path != '$_assetPath$_verifyPage') {
                  return;
                }
                started = true;
                try {
                  await _waitForSdk(
                    controller,
                    flowId,
                    'window.__runSecondVerify',
                  );
                  if (!route.isActive || _closed) return;
                  deadline?.cancel();
                  // Match Android's time budget for completing the challenge.
                  deadline = Timer(
                    const Duration(minutes: 5),
                    () => finish(_VerificationResult.timedOut),
                  );
                  // WebView2 can await the page's async result directly. Keep
                  // the shared page's completion contract without a second
                  // fire-and-forget JavaScript-to-Flutter message.
                  final result = await controller.callAsyncJavaScript(
                    functionBody: """
                      let completed = null;
                      window.__qishuiAndroidVerify = {
                        complete: ok => { completed ??= ok === true; }
                      };
                      await window.__runSecondVerify(decision, {generalParams: params});
                      return completed;
                    """,
                    arguments: {'decision': decision, 'params': params},
                  );
                  finish(
                    result?.error == null && result?.value == true
                        ? _VerificationResult.verified
                        : _VerificationResult.failed,
                  );
                } on Object {
                  finish(_VerificationResult.failed);
                }
              },
            ),
          ).build(context),
        ),
        actions: [
          TextButton(
            onPressed: () => finish(_VerificationResult.cancelled),
            child: const Text('取消'),
          ),
        ],
      ),
    );
    try {
      final pending = owner.push(route);
      deadline = Timer(
        const Duration(seconds: 30),
        () => finish(_VerificationResult.timedOut),
      );
      final result = await pending;
      await route.completed;
      return switch (result) {
        _VerificationResult.verified => true,
        _VerificationResult.cancelled || null => false,
        _VerificationResult.failed => throw const QishuiException(
          '汽水安全验证结果未能提交，请重试',
        ),
        _VerificationResult.timedOut => throw const QishuiException(
          '汽水安全验证超时，请重试',
        ),
      };
    } finally {
      deadline?.cancel();
      if (identical(_verificationRoute, route)) _verificationRoute = null;
    }
  }

  @override
  Future<void> close(String flowId) async {
    if (_closed || _flow != flowId) return;
    _closed = true;
    final route = _verificationRoute;
    if (route != null && route.isActive) {
      route.navigator?.removeRoute(route, _VerificationResult.cancelled);
      await route.completed;
    }
    try {
      await _starting;
    } on Object {
      // A cancelled bootstrap still owns native resources.
    }
    try {
      await _headless?.dispose();
    } finally {
      try {
        await _environment?.dispose();
      } finally {
        final directory = _directory;
        if (directory != null) {
          // WebView2 may retain file handles briefly while its process exits.
          for (var attempt = 0; attempt < 5; attempt++) {
            try {
              await directory.delete(recursive: true);
              break;
            } on FileSystemException {
              await Future<void>.delayed(const Duration(milliseconds: 150));
            }
          }
        }
      }
    }
  }
}
