import '../../../shared/widgets/music_activity_indicator.dart';
import '../../../shared/widgets/music_notice.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qr_flutter/qr_flutter.dart';
import '../../../shared/widgets/beta_glass_controls.dart';
import '../../auth/presentation/entry_glass.dart';
import '../domain/platform_session.dart';
import '../presentation/platform_app_icon.dart';
import '../music_platform_providers.dart';
import 'qishui_api.dart';
import 'qishui_qr_login.dart';
import 'qishui_windows_qr_gateway.dart';
import '../../../core/platform/windows_desktop.dart';

final qishuiQrLoginFactoryProvider = Provider<QishuiQrLogin Function()>(
  (ref) =>
      () => QishuiQrLogin(const AndroidQishuiQrGateway()),
);

/// UI owns the transaction's lifetime, not its protocol. Switching to Qishui
/// pauses polling without cancelling the QR; leaving this route cancels it.
class QishuiQrLoginPage extends ConsumerStatefulWidget {
  const QishuiQrLoginPage({super.key});
  @override
  ConsumerState<QishuiQrLoginPage> createState() => _QishuiQrLoginPageState();
}

class _QishuiQrLoginPageState extends ConsumerState<QishuiQrLoginPage>
    with WidgetsBindingObserver {
  QishuiQrLogin? _login;
  QishuiQrStatus? _status;
  Timer? _timer;
  String? _error;
  bool _loading = true, _busy = false, _foreground = true;
  int _generation = 0;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_start());
  }

  @override
  void dispose() {
    ++_generation;
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    final login = _login;
    if (login != null) unawaited(login.close());
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _timer?.cancel();
    if (_foreground && !_loading && !_busy && _error == null) {
      unawaited(_poll());
    }
  }

  Future<void> _start() async {
    final generation = ++_generation;
    _timer?.cancel();
    final old = _login;
    setState(() {
      _loading = true;
      _busy = false;
      _error = null;
      _status = null;
      _login = null;
    });
    await old?.close();
    if (!mounted || generation != _generation) return;
    final base = ref.read(qishuiQrLoginFactoryProvider)();
    // Keep provider-injected test gateways and the existing Android bridge.
    final login = isWindowsDesktop && base.gateway is AndroidQishuiQrGateway
        ? QishuiQrLogin(
            WindowsQishuiQrGateway(
              () => mounted ? Navigator.of(context, rootNavigator: true) : null,
            ),
          )
        : base;
    _login = login;
    try {
      await login.start();
      if (!mounted || generation != _generation) return;
      setState(() {
        _loading = false;
        _status = const QishuiQrStatus(QishuiQrPhase.waiting, '等待汽水音乐扫码');
      });
      _schedule();
    } on Object catch (error) {
      unawaited(login.close());
      if (mounted && generation == _generation) {
        setState(() {
          _loading = false;
          _error = _message(error);
        });
      }
    }
  }

  String _message(Object error) =>
      error is QishuiException ? error.message : '扫码登录未完成，请重试；原账号已保留';

  Future<void> _openScanner() async {
    final login = _login;
    if (login == null || _loading || _busy) return;
    try {
      final opened = await login.openScanner();
      if (!opened && mounted) {
        showMusicNotice(
          context,
          icon: Icons.error_outline_rounded,
          title: '未找到可用的汽水扫一扫，请安装或更新汽水音乐官方App',
          message: '',
        );
      }
    } on Object catch (error) {
      if (mounted) {
        showMusicNotice(
          context,
          icon: Icons.error_outline_rounded,
          title: _message(error),
          message: '',
        );
      }
    }
  }

  void _schedule() {
    _timer?.cancel();
    if (!mounted ||
        !_foreground ||
        _error != null ||
        _status?.phase == QishuiQrPhase.expired ||
        _status?.phase == QishuiQrPhase.verificationRequired) {
      return;
    }
    _timer = Timer(const Duration(seconds: 3), () => unawaited(_poll()));
  }

  Future<void> _poll({bool verify = false}) async {
    final login = _login, generation = _generation;
    if (_busy || _loading || login == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final status = verify ? await login.verify() : await login.poll();
      if (!mounted || generation != _generation) return;
      setState(() => _status = status);
      final session = status.session;
      if (session != null) {
        await ref
            .read(platformAccountProvider.notifier)
            .acceptQishui(
              session,
              isCurrent: () => mounted && generation == _generation,
            );
        if (mounted && generation == _generation) {
          Navigator.of(context).pop(true);
        }
      }
    } on Object catch (error) {
      if (mounted && generation == _generation) {
        setState(() => _error = _message(error));
      }
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _busy = false);
        _schedule();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final url = _login?.scanUrl ?? '';
    final expired = _status?.phase == QishuiQrPhase.expired;
    final verification = _status?.phase == QishuiQrPhase.verificationRequired;
    final colors = Theme.of(context).colorScheme;
    const instructions = '请打开已登录原有账号的汽水音乐，在官方 App 扫码并确认登录。';
    return EntryChoiceFrame(
      desktopLogin: true,
      routeKey: const ValueKey('qishui-glass-qr-login'),
      children: [
        if (isWindowsDesktop)
          const EntryDesktopPlatformHeading(
            mark: DesktopEntryPlatformMark(MusicPlatform.qishui),
            title: '汽水扫码登录',
            subtitle: instructions,
          )
        else ...[
          const Center(child: EntryGlassMark(size: 77)),
          const SizedBox(height: 8),
          const EntryLoginHeading(
            title: '汽水扫码登录',
            subtitle: instructions,
            centered: true,
            titleSize: 28,
          ),
        ],
        const SizedBox(height: 22),
        EntryGlassPanel(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Semantics(
                  label: expired ? '汽水登录二维码已过期' : '汽水登录二维码，请使用汽水音乐扫一扫',
                  child: ExcludeSemantics(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 246),
                      child: EntryQrBacking(
                        child: AspectRatio(
                          aspectRatio: 1,
                          child: _loading
                              ? const Center(
                                  child: MusicActivityIndicator.windows(
                                    color: Color(0xff005aca),
                                    radius: 15,
                                    label: '正在生成登录二维码',
                                  ),
                                )
                              : url.isEmpty || expired
                              ? Icon(
                                  expired
                                      ? Icons.timer_off_outlined
                                      : Icons.qr_code_2,
                                  size: 64,
                                  color: Colors.black54,
                                )
                              : QrImageView(
                                  data: url,
                                  backgroundColor: Colors.white,
                                  padding: EdgeInsets.zero,
                                ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Semantics(
                liveRegion: true,
                child: Text(
                  _loading
                      ? '正在生成登录二维码…'
                      : _error ?? _status?.message ?? '等待汽水音乐扫码',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: _error == null ? colors.onSurface : colors.error,
                  ),
                ),
              ),
              const SizedBox(height: 16),
              if (verification) ...[
                BetaGlassButton(
                  key: const ValueKey('qishui-qr-verify'),
                  blue: true,
                  loading: _busy,
                  onPressed: _busy ? null : () => _poll(verify: true),
                  child: const Text('完成安全验证'),
                ),
                const SizedBox(height: 12),
              ],
              if (_error != null && url.isNotEmpty && !expired) ...[
                BetaGlassButton(
                  onPressed: _busy ? null : () => _poll(),
                  child: const Text('重试查询'),
                ),
                const SizedBox(height: 12),
              ],
              if (!isWindowsDesktop && url.isNotEmpty && !expired) ...[
                BetaGlassButton(
                  key: const ValueKey('qishui-qr-open-scanner'),
                  onPressed: _busy ? null : _openScanner,
                  child: const Text('打开汽水扫一扫'),
                ),
                const SizedBox(height: 12),
              ],
              BetaGlassButton(
                key: const ValueKey('qishui-qr-refresh'),
                accent: true,
                onPressed: _loading || _busy ? null : _start,
                child: const Text('重新生成二维码'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        if (!isWindowsDesktop && url.isNotEmpty && !expired) ...[
          const Text('同一部手机请先截图保存二维码，再打开汽水扫一扫，从相册选择截图。'),
          const SizedBox(height: 8),
        ],
        const Text('请勿将登录二维码发送给他人。'),
        const SizedBox(height: 8),
        const Text('部分汽水功能尚未适配扫码会话，会在操作时说明。'),
      ],
    );
  }
}
