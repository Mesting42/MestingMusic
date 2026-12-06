import '../../../shared/widgets/apple_settings.dart';
import '../../../core/platform/distribution_channel.dart';
import '../../../core/network/music_http_client.dart';
import '../netease/netease_api.dart';
import '../qishui/qishui_providers.dart';
import '../qishui/qishui_account_page.dart';
import '../qishui/qishui_login_page.dart';
import '../../../core/errors/user_facing_error.dart';
import '../../../core/security/credential_failure.dart';
import '../../settings/presentation/music_network_diagnostics_page.dart';
import 'package:qr_flutter/qr_flutter.dart';
import '../domain/platform_session.dart';
import '../netease/netease_login.dart';
import '../netease/netease_providers.dart';
import '../../../shared/widgets/beta_text_editing.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import '../../../shared/widgets/beta_control_material.dart';
import '../../../shared/widgets/beta_entry_transition_cache.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/widgets/liquid_glass_sheet.dart';
import '../../../shared/widgets/beta_glass_controls.dart';
import '../../../shared/widgets/beta_glass_scroll_body.dart';
import '../../../shared/widgets/beta_page_motion.dart';
import '../../../shared/widgets/beta_music_chrome_scope.dart';
import '../../../shared/widgets/music_notice.dart';
import '../data/music_platform_api.dart';
import '../music_platform_providers.dart';
import '../platform_profile_provider.dart';
import 'platform_avatar.dart';
import 'current_platform_account_page.dart';
import 'platform_sign_out.dart';
import '../../themes/music_typography.dart';
import '../../auth/presentation/entry_glass.dart';

/// Uses Mesting's inherited theme, with account state owned entirely outside
/// CloudBase. Closing this route cancels scans without affecting either login.
class PlatformAccountPage extends ConsumerStatefulWidget {
  const PlatformAccountPage({
    this.initialMethod = PlatformLoginMethod.phone,
    this.platform = MusicPlatform.kugou,
    this.neteaseMethod = NeteaseLoginMethod.qr,
    this.loginOnly = false,
    this.retainCurrentPlatform = false,
    super.key,
  });
  final PlatformLoginMethod initialMethod;
  final MusicPlatform platform;
  final NeteaseLoginMethod neteaseMethod;

  /// Adding the other platform must not turn its form into the active account's
  /// management screen. Its credential is committed only on successful login.
  final bool loginOnly;

  /// A supplementary-source login saves its own credential without switching UI.
  final bool retainCurrentPlatform;

  @override
  ConsumerState<PlatformAccountPage> createState() =>
      _PlatformAccountPageState();
}

class _PlatformAccountPageState extends ConsumerState<PlatformAccountPage> {
  final _phone = TextEditingController();
  final _code = TextEditingController();
  final _password = TextEditingController();
  NeteaseLoginService? _neteaseLogin;
  NeteaseQrChallenge? _neteaseChallenge;
  bool get _isNetease => widget.platform == MusicPlatform.netease;
  MusicHttpClient? _sourceClient;
  MusicPlatformApi? _sourceKugou;
  NeteaseApi? _sourceNetease;
  MusicHttpClient get _privateClient => _sourceClient ??= MusicHttpClient();
  NeteaseLoginService get _netLogin => _neteaseLogin ??= NeteaseLoginService(
    widget.retainCurrentPlatform
        ? (_sourceNetease ??= NeteaseApi(_privateClient))
        : ref.read(neteaseApiProvider),
  );
  PlatformLoginMethod _method = PlatformLoginMethod.phone;
  PlatformQrChallenge? _challenge;
  String? _message;
  bool _busy = false;
  String? _busyAction;
  bool _polling = false;
  int _generation = 0;
  int _countdown = 0;
  Timer? _countdownTimer;

  PlatformLoginService get _login => PlatformLoginService(
    widget.retainCurrentPlatform
        ? (_sourceKugou ??= MusicPlatformApi(
            server: ref.read(musicServerProvider),
            client: _privateClient,
            sessionCurrent: () => mounted,
          ))
        : ref.read(musicPlatformApiProvider),
  );

  @override
  void initState() {
    super.initState();
    _method = _isNetease
        ? (widget.neteaseMethod == NeteaseLoginMethod.qr
              ? PlatformLoginMethod.kugouQr
              : PlatformLoginMethod.phone)
        : widget.initialMethod;
    if (_method != PlatformLoginMethod.phone) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _select(_method);
      });
    }
  }

  @override
  void dispose() {
    ++_generation;
    _sourceClient?.close();
    _countdownTimer?.cancel();
    _phone.dispose();
    _code.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _select(PlatformLoginMethod method) async {
    final generation = ++_generation;
    setState(() {
      _method = method;
      _polling = false;
      _busyAction = 'qr';
      _challenge = null;
      _neteaseChallenge = null;
      _message = null;
      _busy = method != PlatformLoginMethod.phone;
    });
    if (method == PlatformLoginMethod.phone) return;
    try {
      await ref
          .read(platformAccountProvider.notifier)
          .readyForInteractiveLogin();
      if (_isNetease) {
        final challenge = await _netLogin.createQr();
        if (!mounted || generation != _generation) return;
        setState(() {
          _neteaseChallenge = challenge;
          _busy = false;
          _polling = true;
          _message = '请使用网易云音乐扫描二维码并确认';
        });
        unawaited(_pollNetease(challenge, generation));
        return;
      }
      final challenge = await _login.createQr(method);
      if (!mounted || generation != _generation) return;
      setState(() {
        _challenge = challenge;
        _polling = true;
        _busy = false;
        _message = '请使用${_label(method)}完成扫码并确认';
      });
      unawaited(_poll(challenge, generation));
    } on Object catch (error) {
      if (mounted && generation == _generation) {
        setState(() {
          _busy = false;
          _message = _error(error);
        });
      }
    }
  }

  Future<void> _poll(PlatformQrChallenge challenge, int generation) async {
    // Sequential bounded polling prevents overlapping requests; every await
    // is followed by a generation guard before a credential can be persisted.
    final expires = DateTime.now().add(const Duration(minutes: 3));
    while (mounted &&
        generation == _generation &&
        DateTime.now().isBefore(expires)) {
      await Future<void>.delayed(const Duration(seconds: 2));
      if (!mounted || generation != _generation) return;
      try {
        final result = await _login.poll(challenge);
        if (!mounted || generation != _generation) return;
        if (result != null) {
          await ref
              .read(platformAccountProvider.notifier)
              .accept(
                result,
                loginMethod: _method.name,
                retainCurrentPlatform: widget.retainCurrentPlatform,
              );
          if (!mounted || generation != _generation) return;
          Navigator.of(context).pop(true);
          return;
        }
      } on Object catch (error) {
        if (mounted && generation == _generation) {
          setState(() {
            _message = _error(error);
            _polling = false;
          });
        }
        return;
      }
    }
    if (mounted && generation == _generation) {
      setState(() {
        _message = '二维码已过期，请刷新';
        _polling = false;
      });
    }
  }

  Future<void> _sendCode() async {
    if (_busy || _countdown > 0) return;
    _busyAction = 'code';
    if (!RegExp(r'^1\d{10}$').hasMatch(_phone.text.trim())) {
      setState(() => _message = '请输入正确的 11 位手机号');
      return;
    }
    final generation = _generation;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await ref
          .read(platformAccountProvider.notifier)
          .readyForInteractiveLogin();
      if (_isNetease) {
        await _netLogin.sendCode(_phone.text.trim(), '86');
      } else {
        await _login.sendCode(_phone.text.trim());
      }
      if (!mounted || generation != _generation) return;
      setState(() {
        _countdown = 60;
        _message = null;
      });
      showMusicNotice(
        context,
        icon: Icons.check_rounded,
        title: '验证码已发送',
        message: '',
      );
      _countdownTimer?.cancel();
      _countdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
        if (!mounted || _countdown <= 1) {
          timer.cancel();
          if (mounted) setState(() => _countdown = 0);
        } else {
          setState(() => --_countdown);
        }
      });
    } on Object catch (error) {
      if (mounted && generation == _generation) {
        setState(() => _message = _error(error));
      }
    } finally {
      if (mounted && generation == _generation) setState(() => _busy = false);
    }
  }

  Future<void> _phoneLogin() async {
    if (_busy) return;
    if (_isNetease) return _loginNetease();
    _busyAction = 'login';
    final phone = _phone.text.trim();
    final code = _code.text.trim();
    if (!RegExp(r'^1\d{10}$').hasMatch(phone) ||
        !RegExp(r'^\d{6}$').hasMatch(code)) {
      setState(() => _message = '请填写正确的手机号和 6 位验证码');
      return;
    }
    final generation = _generation;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await ref
          .read(platformAccountProvider.notifier)
          .readyForInteractiveLogin();
      var result = await _login.phoneLogin(phone, code);
      if (!mounted || generation != _generation) return;
      var data = MusicPlatformApi.objectMap(result['data']);
      if ('${result['error_code']}' == '34175') {
        final rows = data['info_list'];
        if (rows is! List || rows.isEmpty) {
          throw const MusicPlatformException('此手机号的账号列表暂时不可用');
        }
        final selected = await showLiquidGlassBottomSheet<String>(
          context: context,
          showDragHandle: true,
          builder: (context) => SafeArea(
            child: ListView(
              shrinkWrap: true,
              children: [
                const ListTile(title: Text('选择音乐平台账号')),
                for (final row in rows.whereType<Map>())
                  ListTile(
                    title: Text(
                      '${row['nickname'] ?? row['userid'] ?? '酷狗账号'}',
                    ),
                    onTap: () =>
                        Navigator.pop(context, '${row['userid'] ?? ''}'),
                  ),
              ],
            ),
          ),
        );
        if (!mounted ||
            generation != _generation ||
            selected == null ||
            selected.isEmpty) {
          return;
        }
        result = await _login.phoneLogin(phone, code, userId: selected);
        data = MusicPlatformApi.objectMap(result['data']);
      }
      if (!mounted || generation != _generation) return;
      if ('${result['status']}' != '1') {
        throw const MusicPlatformException('登录未成功，请核对验证码或稍后重试');
      }
      await ref
          .read(platformAccountProvider.notifier)
          .accept(
            data,
            loginMethod: _method.name,
            retainCurrentPlatform: widget.retainCurrentPlatform,
          );
      if (mounted && generation == _generation) Navigator.of(context).pop(true);
    } on Object catch (error) {
      if (mounted && generation == _generation) {
        setState(() => _message = _error(error));
      }
    } finally {
      if (mounted && generation == _generation) setState(() => _busy = false);
    }
  }

  Future<void> _loginNetease() async {
    final generation = _generation;
    setState(() {
      _busy = true;
      _busyAction = 'login';
      _message = null;
    });
    try {
      final result = await _netLogin.login(
        widget.neteaseMethod,
        _phone.text.trim(),
        widget.neteaseMethod == NeteaseLoginMethod.sms
            ? _code.text.trim()
            : _password.text,
      );
      if (!mounted || generation != _generation) return;
      await ref
          .read(platformAccountProvider.notifier)
          .acceptNetease(
            result,
            retainCurrentPlatform: widget.retainCurrentPlatform,
          );
      if (mounted && generation == _generation) Navigator.of(context).pop(true);
    } on Object catch (error) {
      if (mounted && generation == _generation) {
        setState(() => _message = _error(error));
      }
    } finally {
      if (mounted && generation == _generation) setState(() => _busy = false);
    }
  }

  Future<void> _pollNetease(
    NeteaseQrChallenge challenge,
    int generation,
  ) async {
    final expiry = DateTime.now().add(const Duration(minutes: 3));
    while (mounted &&
        generation == _generation &&
        DateTime.now().isBefore(expiry)) {
      await Future<void>.delayed(const Duration(seconds: 2));
      if (!mounted || generation != _generation) return;
      try {
        final result = await _netLogin.poll(challenge);
        if (!mounted || generation != _generation) return;
        if (result == null) continue;
        await ref
            .read(platformAccountProvider.notifier)
            .acceptNetease(
              result,
              retainCurrentPlatform: widget.retainCurrentPlatform,
            );
        if (mounted && generation == _generation) {
          Navigator.of(context).pop(true);
        }
        return;
      } on Object catch (error) {
        if (mounted && generation == _generation) {
          setState(() {
            _message = _error(error);
            _polling = false;
          });
        }
        return;
      }
    }
    if (mounted && generation == _generation) {
      setState(() {
        _message = '二维码已过期，请刷新';
        _polling = false;
      });
    }
  }

  Widget _neteasePasswordFields({required bool grouped}) {
    final email = widget.neteaseMethod == NeteaseLoginMethod.email;
    final fields = [
      TextField(
        key: const ValueKey('netease-login-account'),
        controller: _phone,
        contextMenuBuilder: buildBetaEditingMenu,
        selectionControls: mestingTextSelectionControls,
        keyboardType: email ? TextInputType.emailAddress : TextInputType.phone,
        enabled: !_busy,
        autofillHints: const [AutofillHints.username],
        style: const TextStyle(fontSize: MusicTypography.bodySize),
        decoration: InputDecoration(labelText: email ? '网易邮箱' : '手机号'),
      ),
      TextField(
        key: const ValueKey('netease-login-password'),
        controller: _password,
        contextMenuBuilder: buildBetaEditingMenu,
        selectionControls: mestingTextSelectionControls,
        obscureText: true,
        enableSuggestions: false,
        autocorrect: false,
        enabled: !_busy,
        autofillHints: const [AutofillHints.password],
        style: const TextStyle(fontSize: MusicTypography.bodySize),
        decoration: const InputDecoration(labelText: '密码'),
        onSubmitted: (_) => _phoneLogin(),
      ),
    ];
    return _loginFields(
      grouped: grouped,
      first: fields.first,
      second: grouped
          ? EntryLoginField(child: fields.last)
          : BetaGlassField(child: fields.last),
    );
  }

  String _error(Object error) {
    if (error is CredentialStoreException) return error.message;
    if (error is MusicPlatformException) return error.message;
    if (error is FormatException) {
      return '音乐平台返回的登录资料不完整，请重试或查看连接诊断';
    }
    return userFacingErrorMessage(error, fallback: '登录未能完成，请重试或查看连接诊断');
  }

  String _label(PlatformLoginMethod method) => _isNetease
      ? '网易云扫码'
      : switch (method) {
          PlatformLoginMethod.phone => '手机验证码',
          PlatformLoginMethod.kugouQr => '酷狗扫码',
          PlatformLoginMethod.wechatQr => '微信扫码',
          PlatformLoginMethod.qqQr => 'QQ 扫码',
        };

  String get _qrScanner => _isNetease
      ? '网易云音乐'
      : switch (_method) {
          PlatformLoginMethod.phone || PlatformLoginMethod.kugouQr => '酷狗音乐',
          PlatformLoginMethod.wechatQr => '微信',
          PlatformLoginMethod.qqQr => 'QQ',
        };

  bool _accountActionFailed = false;

  Future<void> _refreshNetease() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _busyAction = 'refresh';
      _message = null;
      _accountActionFailed = false;
    });
    try {
      await ref.read(platformAccountProvider.notifier).refreshNetease();
      if (mounted) setState(() => _message = '网易云登录状态已刷新');
    } on Object {
      if (mounted) {
        setState(() {
          _message = '刷新未完成，已保留原登录状态';
          _accountActionFailed = true;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _logout() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _busyAction = 'logout';
      _message = null;
      _accountActionFailed = false;
    });
    try {
      final active = ref.read(platformAccountProvider).value;
      if (active == null) return;
      final controller = ref.read(platformAccountProvider.notifier);
      if (DistributionChannel.isBeta) {
        final complete = await signOutWithLastLogin(
          context,
          controller,
          active,
        );
        if (!complete && mounted) {
          setState(() {
            _message = '本机未能保存「上次登录账号」';
            _accountActionFailed = true;
          });
        }
      } else {
        await controller.signOut();
      }
    } on Object catch (error) {
      if (mounted) {
        setState(() {
          _message = platformLogoutMessage(error);
          _accountActionFailed = true;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// A dedicated method page: identity/form/waiting are separate from the
  /// welcome's choice of account. Each field/button retains its own glass layer.
  @override
  Widget build(BuildContext context) {
    if (widget.platform == MusicPlatform.qishui && widget.loginOnly) {
      return const QishuiLoginPage();
    }
    if (!widget.loginOnly && ref.watch(usesQishuiProvider)) {
      return const QishuiAccountPage();
    }
    final account = ref.watch(platformAccountProvider);
    final session = account.value;
    final profile = session == null
        ? null
        : ref.watch(platformProfileProvider).value;
    final signedIn = !widget.loginOnly && session != null;
    if (signedIn && DistributionChannel.isBeta) {
      final showRefresh = session.platform == MusicPlatform.netease;
      return CurrentPlatformAccountSurface(
        owner: session,
        name: profile?.nickname ?? session.nickname,
        avatarUrl: profile?.avatarUrl ?? session.avatarUrl,
        working: _busy,
        loggingOut: _busy && _busyAction == 'logout',
        onLogout: _logout,
        onRefresh: showRefresh ? _refreshNetease : null,
        refreshLabel: showRefresh ? '刷新网易云登录状态' : null,
        status: _message,
        hasError: _accountActionFailed,
        errorTitle: _busyAction == 'refresh' ? '刷新未完成' : '退出未完成',
      );
    }
    final scheme = Theme.of(context).colorScheme;
    final glassEntry = DistributionChannel.isBeta && widget.loginOnly;
    final qr = _method != PlatformLoginMethod.phone;
    final showMessage = _message != null && !(glassEntry && qr && _polling);
    final title = signedIn
        ? '当前账号'
        : _method == PlatformLoginMethod.phone
        ? (_isNetease ? widget.neteaseMethod.label : '手机号登录')
        : '${_label(_method)}登录';
    final codeLabel = _countdown > 0 ? '${_countdown}s 后重试' : '获取验证码';
    final content = SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (glassEntry)
                const EntryLoginBack()
              else
                Padding(
                  padding: const EdgeInsets.fromLTRB(22, 14, 22, 8),
                  child: Row(
                    children: [
                      const BetaGlassBackButton(),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Text(
                          title,
                          style: TextStyle(
                            fontSize: MusicTypography.titleSize,
                            fontWeight: MusicTypography.titleWeight,
                            color: scheme.onSurface,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              Expanded(
                child: BetaGlassScrollBody(
                  paintBackground: !glassEntry,
                  padding: EdgeInsets.fromLTRB(
                    24,
                    glassEntry ? (qr ? 18 : 42) : 30,
                    24,
                    32,
                  ),
                  children: [
                    if (glassEntry) ...[
                      if (qr) const Center(child: EntryGlassMark(size: 100)),
                      if (qr) const SizedBox(height: 12),
                      EntryLoginHeading(
                        title: title,
                        centered: qr,
                        subtitle: qr
                            ? '使用$_qrScanner扫码并确认登录'
                            : _isNetease
                            ? '使用网易云音乐账号登录'
                            : '使用酷狗账号手机号登录',
                      ),
                      const SizedBox(height: 26),
                    ],
                    if (account.isLoading)
                      const Center(child: BetaActivityIndicator())
                    else if (signedIn) ...[
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: PlatformAvatar(
                          url: profile?.avatarUrl ?? session.avatarUrl,
                        ),
                        title: Text(profile?.nickname ?? session.nickname),
                        subtitle: Text('${session.platformLabel}账号 · 已登录'),
                      ),
                      const SizedBox(height: 24),
                      if (session.platform == MusicPlatform.netease)
                        BetaGlassButton(
                          onPressed: _busy ? null : _refreshNetease,
                          child: const Text('刷新网易云登录状态'),
                        ),
                      if (session.platform == MusicPlatform.netease)
                        const SizedBox(height: 16),
                      BetaGlassButton(
                        loading: _busy && _busyAction == 'logout',
                        onPressed: _busy ? null : _logout,
                        child: const Text('退出登录'),
                      ),
                    ] else if (_method == PlatformLoginMethod.phone) ...[
                      if (!glassEntry)
                        Text(
                          _isNetease
                              ? '使用网易云音乐账号，继续你的音乐。'
                              : '使用酷狗账号手机号，继续你的音乐。',
                          style: TextStyle(
                            fontSize: MusicTypography.subheadlineSize,
                            height: 1.6,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      if (!glassEntry) const SizedBox(height: 28),
                      if (_isNetease &&
                          widget.neteaseMethod != NeteaseLoginMethod.sms)
                        _neteasePasswordFields(grouped: glassEntry)
                      else
                        _loginFields(
                          grouped: glassEntry,
                          first: TextField(
                            contextMenuBuilder: buildBetaEditingMenu,
                            selectionControls: mestingTextSelectionControls,
                            cursorRadius: const Radius.circular(1),
                            key: const ValueKey('beta11-phone-field'),
                            controller: _phone,
                            keyboardType: TextInputType.phone,
                            enabled: !_busy,
                            inputFormatters: [
                              FilteringTextInputFormatter.digitsOnly,
                              LengthLimitingTextInputFormatter(11),
                            ],
                            autofillHints: const [
                              AutofillHints.telephoneNumberNational,
                            ],
                            style: const TextStyle(
                              fontSize: MusicTypography.bodySize,
                            ),
                            decoration: const InputDecoration(
                              hintText: '手机号码',
                              prefixIcon: Padding(
                                padding: EdgeInsets.only(left: 18, right: 12),
                                child: Text(
                                  '+86',
                                  style: TextStyle(
                                    fontSize: MusicTypography.bodySize,
                                  ),
                                ),
                              ),
                              prefixIconConstraints: BoxConstraints(
                                minWidth: 66,
                              ),
                            ),
                          ),
                          second: _InlineCodeField(
                            controller: _code,
                            enabled: !_busy,
                            label: codeLabel,
                            loading: _busy && _busyAction == 'code',
                            onSend: _busy || _countdown > 0 ? null : _sendCode,
                            onSubmitted: (_) => _phoneLogin(),
                            grouped: glassEntry,
                          ),
                        ),
                      const SizedBox(height: 18),
                      BetaGlassButton(
                        key: const ValueKey('beta11-phone-submit'),
                        blue: true,
                        loading: _busy && _busyAction == 'login',
                        interactionEnabled: !_busy,
                        onPressed: _phoneLogin,
                        child: const Text('登录'),
                      ),
                    ] else ...[
                      if (!glassEntry)
                        Text(
                          '使用${_label(_method).replaceAll('扫码', '')}扫描二维码并确认登录。',
                          style: TextStyle(
                            fontSize: MusicTypography.subheadlineSize,
                            height: 1.6,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      if (!glassEntry) const SizedBox(height: 32),
                      if (_busy)
                        const Center(
                          child: BetaActivityIndicator(label: '正在获取二维码'),
                        ),
                      if (_neteaseChallenge != null)
                        Center(
                          child: EntryQrBacking(
                            rounded: glassEntry,
                            child: QrImageView(
                              data: _neteaseChallenge!.url,
                              size: 220,
                              backgroundColor: Colors.white,
                              semanticsLabel: '网易云扫码登录二维码',
                            ),
                          ),
                        ),
                      if (_challenge != null)
                        Center(
                          child: EntryQrBacking(
                            rounded: glassEntry,
                            child: Image.memory(
                              base64Decode(_challenge!.imageBase64),
                              width: 220,
                              height: 220,
                              filterQuality: FilterQuality.none,
                              semanticLabel: '${_label(_method)}登录二维码',
                              errorBuilder: (_, _, _) =>
                                  const Text('二维码无法显示，请刷新'),
                            ),
                          ),
                        ),
                      if (glassEntry) ...[
                        if (_polling)
                          const Padding(
                            padding: EdgeInsets.only(top: 18),
                            child: _QrWaiting(),
                          ),
                        const SizedBox(height: 20),
                        Center(
                          child: BetaGlassButton(
                            width: 214,
                            accent: true,
                            onPressed: _busy ? null : () => _select(_method),
                            child: const Text('刷新二维码'),
                          ),
                        ),
                      ] else ...[
                        const SizedBox(height: 24),
                        BetaGlassButton(
                          onPressed: _busy ? null : () => _select(_method),
                          child: const Text('刷新二维码'),
                        ),
                      ],
                      if (_polling && !glassEntry)
                        const Padding(
                          padding: EdgeInsets.only(top: 20),
                          child: Center(
                            child: BetaActivityIndicator(label: '等待扫码确认'),
                          ),
                        ),
                    ],
                    if (showMessage)
                      TextButton(
                        onPressed: () => Navigator.of(context).push(
                          betaContentRoute<void>(
                            const MusicNetworkDiagnosticsPage(),
                          ),
                        ),
                        child: const Text('查看连接诊断'),
                      ),
                    if (showMessage)
                      Padding(
                        padding: const EdgeInsets.only(top: 20),
                        child: Semantics(
                          liveRegion: true,
                          child: Text(
                            _message!,
                            style: TextStyle(
                              color: scheme.onSurfaceVariant,
                              height: 1.6,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    final page = BetaMusicChromeCover(
      child: Scaffold(
        key: const ValueKey('platform-account-opaque-page'),
        backgroundColor: scheme.surface,
        body: glassEntry ? EntryGlassBackdrop(child: content) : content,
      ),
    );
    // Authentication forms have a uniform backing, including their header.
    // Account-management pages may include live artwork and keep their original
    // material/painting path. No credential or form state lives in this wrapper.
    return glassEntry
        ? BetaEntryTransitionCache(child: page)
        : widget.loginOnly
        ? BetaControlMaterial.uniform(
            child: BetaEntryTransitionCache(child: page),
          )
        : AppleSettingsScope(child: page);
  }

  Widget _loginFields({
    required bool grouped,
    required Widget first,
    required Widget second,
  }) {
    final fields = Column(
      children: [
        if (grouped)
          EntryLoginField(child: first)
        else
          BetaGlassField(child: first),
        if (grouped)
          const Divider(height: 1, indent: 18, endIndent: 18)
        else
          const SizedBox(height: 16),
        second,
      ],
    );
    return AutofillGroup(
      child: grouped
          ? EntryGlassPanel(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: fields,
            )
          : fields,
    );
  }
}

class _QrWaiting extends StatelessWidget {
  const _QrWaiting();

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        SizedBox.square(
          dimension: 7,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.primary,
              shape: BoxShape.circle,
            ),
          ),
        ),
        const SizedBox(width: 9),
        const Flexible(child: Text('等待扫码确认')),
      ],
    ),
  );
}

/// Only layout lives here; sending, countdown and credentials remain owned by
/// the method page. Narrow/large-text layouts keep the identifier above the
/// field and wrap the suffix, reserving room for a complete six-digit code.
class _InlineCodeField extends StatelessWidget {
  const _InlineCodeField({
    required this.controller,
    required this.enabled,
    required this.label,
    required this.loading,
    required this.onSend,
    required this.onSubmitted,
    this.grouped = false,
  });

  final TextEditingController controller;
  final bool enabled, loading;
  final bool grouped;
  final String label;
  final VoidCallback? onSend;
  final ValueChanged<String> onSubmitted;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final scaler = MediaQuery.textScalerOf(context);
      final textStyle = DefaultTextStyle.of(context).style;
      double measure(String text, double fontSize, {bool bold = false}) {
        final painter = TextPainter(
          text: TextSpan(
            text: text,
            style: textStyle.copyWith(
              fontSize: fontSize,
              fontWeight: bold
                  ? MusicTypography.titleWeight
                  : MusicTypography.bodyWeight,
            ),
          ),
          textDirection: Directionality.of(context),
          textScaler: scaler,
        )..layout();
        final width = painter.width;
        painter.dispose();
        return width;
      }

      // Stable width across pending/countdown/retry avoids moving the caret.
      final fullAction =
          math.max(
            measure('获取验证码', 13, bold: true),
            measure('60s 后重试', 13, bold: true),
          ) +
          36;
      final compact =
          constraints.maxWidth < fullAction + measure('000000', 18) + 54;
      final actionWidth = compact
          ? math.max(
                  measure('验证码', 13, bold: true),
                  measure('60s', 13, bold: true),
                ) +
                24
          : fullAction;
      final actionHeight = compact
          ? math.max(44.0, scaler.scale(13) * 2.6 + 14)
          : 44.0;
      final actionLabel = compact
          ? label == '获取验证码'
                ? '获取\n验证码'
                : label.replaceFirst(' ', '\n')
          : label;
      final fieldSize = compact ? 16.0 : 18.0;
      final fieldHeight = math.max(
        actionHeight + 12,
        scaler.scale(fieldSize) * 1.4 + 34,
      );
      Widget fieldSurface(Widget child) => grouped
          ? EntryLoginField(child: child)
          : BetaGlassField(child: child);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (compact) ...[
            Padding(
              padding: const EdgeInsets.only(left: 16, bottom: 8),
              child: Text(
                '验证码',
                key: const ValueKey('beta11-code-label'),
                style: TextStyle(
                  fontSize: MusicTypography.subheadlineSize,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
          // Independent sibling glass layers retain premium refraction even
          // though the action is visually placed inside the field's outline.
          Stack(
            alignment: Alignment.centerRight,
            children: [
              fieldSurface(
                SizedBox(
                  height: fieldHeight,
                  child: Center(
                    child: Semantics(
                      label: compact ? '验证码' : null,
                      child: TextField(
                        contextMenuBuilder: buildBetaEditingMenu,
                        selectionControls: mestingTextSelectionControls,
                        cursorRadius: const Radius.circular(1),
                        key: const ValueKey('beta11-code-field'),
                        controller: controller,
                        keyboardType: TextInputType.number,
                        enabled: enabled,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                          LengthLimitingTextInputFormatter(6),
                        ],
                        autofillHints: const [AutofillHints.oneTimeCode],
                        style: TextStyle(fontSize: fieldSize),
                        onSubmitted: onSubmitted,
                        decoration: InputDecoration(
                          contentPadding: EdgeInsets.fromLTRB(
                            compact ? 8 : 20,
                            17,
                            actionWidth + (compact ? 10 : 14),
                            17,
                          ),
                          hintText: compact ? null : '验证码',
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                right: 7,
                top: 0,
                bottom: 0,
                width: actionWidth,
                child: Center(
                  child: BetaGlassButton(
                    key: const ValueKey('beta11-send-code'),
                    label: label,
                    width: actionWidth,
                    height: actionHeight,
                    fontSize: 13,
                    accent: grouped,
                    embeddedInPill: grouped,
                    horizontalPadding: compact ? 12 : 18,
                    loading: loading,
                    onPressed: onSend,
                    child: Text(actionLabel, textAlign: TextAlign.center),
                  ),
                ),
              ),
            ],
          ),
        ],
      );
    },
  );
}
