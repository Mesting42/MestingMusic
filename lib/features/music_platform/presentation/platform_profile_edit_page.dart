import 'dart:ui' as ui;
import '../../../shared/widgets/beta_glass_popover.dart';
import '../../themes/theme_pack/theme_pack.dart';
import '../../../core/platform/windows_desktop.dart';
import '../../../shared/widgets/beta_page_motion.dart';
import '../qishui/qishui_providers.dart';
import '../qishui/qishui_account_page.dart';
import 'dart:typed_data';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import '../../../shared/widgets/beta_glass_controls.dart';
import '../../../shared/widgets/beta_glass_scroll_body.dart';
import '../../../shared/widgets/beta_text_editing.dart';
import '../../../shared/widgets/liquid_glass_sheet.dart';
import '../../../shared/widgets/music_feature_page.dart';
import '../../../shared/widgets/music_notice.dart';
import '../domain/platform_session.dart';
import '../domain/platform_regions.dart';
import '../data/platform_profile_repository.dart';
import '../music_platform_providers.dart';
import '../platform_profile_provider.dart';
import 'platform_avatar.dart';
import 'platform_region_picker.dart';
import '../../themes/music_typography.dart';

Future<void> openPlatformProfileEditor(BuildContext context) async {
  if (isWindowsDesktop) {
    await showLiquidGlassBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isDismissible: false,
      desktopCloseButton: false,
      desktopMaxWidth: 560,
      builder: (_) => const PlatformProfileEditPage(inDesktopDialog: true),
    );
  } else {
    await Navigator.of(
      context,
    ).push(betaContentRoute<void>(const PlatformProfileEditPage()));
  }
}

/// One edit session belongs to the account present on entry. Account changes
/// invalidate the form rather than silently applying its draft to another user.
class PlatformProfileEditPage extends ConsumerStatefulWidget {
  const PlatformProfileEditPage({this.inDesktopDialog = false, super.key});
  final bool inDesktopDialog;
  @override
  ConsumerState<PlatformProfileEditPage> createState() =>
      _PlatformProfileEditPageState();
}

class _PlatformProfileEditPageState
    extends ConsumerState<PlatformProfileEditPage> {
  late final PlatformSession? _owner;
  final _nickname = TextEditingController(),
      _signature = TextEditingController();
  PlatformProfileInfo? _initial;
  int? _sex;
  String? _birthday, _province, _city, _error;
  Uint8List? _pendingAvatar;
  bool _saving = false,
      _uploading = false,
      _allowExit = false,
      _askingDiscard = false;
  bool get _busy => _saving || _uploading;
  Map<String, Object?> get _changes => _initial == null
      ? {}
      : profileChanges(
          _initial!,
          nickname: _nickname.text,
          signature: _signature.text,
          sex: _sex,
          birthday: _birthday,
          province: _province,
          city: _city,
        );

  @override
  void initState() {
    super.initState();
    _owner = ref.read(platformAccountProvider).value;
  }

  @override
  void dispose() {
    _nickname.dispose();
    _signature.dispose();
    super.dispose();
  }

  Future<void> _leave(bool didPop, Object? result) async {
    if (didPop || _askingDiscard || _busy) return;
    _askingDiscard = true;
    final discard = await showCupertinoDialog<bool>(
      context: context,
      builder: (context) => CupertinoAlertDialog(
        title: const Text('放弃本次修改？', style: MusicTypography.titleEmphasis),
        content: const Text('尚未保存的资料会被丢弃。已提交的头像不受影响。'),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('继续编辑', style: MusicTypography.regularText),
          ),
          CupertinoDialogAction(
            isDestructiveAction: true,
            onPressed: () => Navigator.pop(context, true),
            child: const Text('放弃修改', style: MusicTypography.regularText),
          ),
        ],
      ),
    );
    _askingDiscard = false;
    if (discard == true && mounted) {
      setState(() => _allowExit = true);
      Navigator.pop(context);
    }
  }

  Future<void> _save() async {
    if (_busy || _owner == null || _changes.isEmpty) return;
    if (_nickname.text.trim().isEmpty) {
      setState(() => _error = '昵称不能为空');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final repository = ref.read(platformProfileRepositoryProvider);
      await repository.save(_owner, _changes);
      // Server acceptance and local metadata refresh are separate outcomes.
      // A failed read-back must not encourage duplicate account writes.
      try {
        final fresh = await repository.fetch(_owner);
        await ref
            .read(platformAccountProvider.notifier)
            .updateProfileMetadata(
              _owner,
              nickname: fresh.nickname,
              avatarUrl: fresh.avatarUrl,
            );
      } on Object {
        /* The submitted profile can be refreshed on the next visit. */
      }
      ref.invalidate(platformProfileProvider);
      if (!mounted) return;
      setState(() {
        _allowExit = true;
        _saving = false;
      });
      showMusicNotice(
        context,
        title: '资料已提交',
        message: '',
        icon: CupertinoIcons.check_mark,
      );
      Navigator.pop(context);
    } on Object catch (error) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = '$error';
        });
      }
    }
  }

  Future<void> _avatar() async {
    if (_busy || _owner == null) return;
    setState(() {
      _uploading = true;
      _error = null;
    });
    try {
      final image = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 1024,
        maxHeight: 1024,
        imageQuality: 85,
        requestFullMetadata: false,
      );
      if (image == null || !mounted) return;
      if (await image.length() > PlatformProfileRepository.maximumAvatarBytes) {
        throw StateError('请选择小于 2 MB 的头像图片');
      }
      final bytes = await _squareAvatar(await image.readAsBytes());
      if (!mounted) return;
      final colors = Theme.of(context).colorScheme;
      final surface = hasBikiniTheme(context)
          ? colors.surfaceContainerLow
          : colors.surface;
      final confirmed = await showBetaGlassDialog<bool>(
        context: context,
        builder: (dialog) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 24, 24, 48),
            child: Align(
              alignment: const Alignment(0, .64),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 350),
                child: Material(
                  color: surface,
                  elevation: 12,
                  borderRadius: BorderRadius.circular(26),
                  clipBehavior: Clip.antiAlias,
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(24, 22, 24, 12),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          '更换头像',
                          textAlign: TextAlign.center,
                          style: Theme.of(dialog).textTheme.titleLarge,
                        ),
                        const SizedBox(height: 20),
                        Center(
                          child: ClipOval(
                            child: Image.memory(
                              bytes,
                              width: 128,
                              height: 128,
                              fit: BoxFit.cover,
                              semanticLabel: '新头像预览',
                            ),
                          ),
                        ),
                        const SizedBox(height: 20),
                        BetaGlassButton(
                          blue: true,
                          onPressed: () => Navigator.pop(dialog, true),
                          child: const Text('使用这张头像'),
                        ),
                        const SizedBox(height: 4),
                        TextButton(
                          onPressed: () => Navigator.pop(dialog, false),
                          child: const Text('取消'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      if (confirmed != true || !mounted) return;
      final previous = ref.read(platformAccountAvatarProvider(_owner.ownerId));
      final readback = ref.read(platformAvatarReadbackProvider);
      await ref
          .read(platformProfileRepositoryProvider)
          .uploadAvatar(_owner, bytes);
      readback.start(_owner, previous);
      if (!mounted) return;
      setState(() => _pendingAvatar = bytes);
      showMusicNotice(
        context,
        title: '头像已提交',
        message: '审核后生效',
        icon: CupertinoIcons.check_mark,
      );
    } on Object {
      if (mounted) setState(() => _error = '头像未能提交，请检查图片格式和网络后重试');
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  Future<void> _pickSex() async {
    final value = await showCupertinoModalPopup<int>(
      context: context,
      builder: (context) {
        final sheet = CupertinoActionSheet(
          title: const Text('性别', style: MusicTypography.titleEmphasis),
          actions: [
            for (final choice in const [(0, '女'), (1, '男'), (2, '保密')])
              CupertinoActionSheetAction(
                onPressed: () => Navigator.pop(context, choice.$1),
                child: Text(choice.$2, style: MusicTypography.regularText),
              ),
          ],
          cancelButton: CupertinoActionSheetAction(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消', style: MusicTypography.regularText),
          ),
        );
        return isWindowsDesktop
            ? Align(
                alignment: Alignment.bottomCenter,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 392),
                    child: sheet,
                  ),
                ),
              )
            : sheet;
      },
    );
    if (value != null && mounted) setState(() => _sex = value);
  }

  Future<void> _pickBirthday() async {
    var selected = DateTime.tryParse(_birthday ?? '') ?? DateTime(2000);
    final today = DateTime.now();
    if (selected.isAfter(today)) selected = today;
    final value = await showLiquidGlassBottomSheet<String>(
      context: context,
      useRootNavigator: true,
      useSafeArea: true,
      desktopMaxWidth: 320,
      desktopCloseButton: false,
      builder: (context) {
        // Keep the native date wheel for both mouse and keyboard users.
        final wheel = SizedBox(
          height: isWindowsDesktop ? 164 : 240,
          child: CupertinoDatePicker(
            mode: CupertinoDatePickerMode.date,
            initialDateTime: selected,
            minimumDate: DateTime(1900),
            maximumDate: today,
            onDateTimeChanged: (value) => selected = value,
          ),
        );
        void finish() => Navigator.pop(
          context,
          PlatformProfileInfo.normalizeBirthday(selected.toIso8601String()),
        );
        void clear() => Navigator.pop(context, '');
        if (isWindowsDesktop) {
          return SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('生日', style: MusicTypography.titleEmphasis),
                const SizedBox(height: 8),
                wheel,
                const SizedBox(height: 8),
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 6,
                  children: [
                    TextButton(onPressed: clear, child: const Text('清除生日')),
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('取消'),
                    ),
                    FilledButton(onPressed: finish, child: const Text('完成')),
                  ],
                ),
              ],
            ),
          );
        }
        return SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  CupertinoButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('取消'),
                  ),
                  const Expanded(
                    child: Text(
                      '生日',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: MusicTypography.bodySize,
                        fontWeight: MusicTypography.titleWeight,
                      ),
                    ),
                  ),
                  CupertinoButton(onPressed: finish, child: const Text('完成')),
                ],
              ),
              wheel,
              TextButton(onPressed: clear, child: const Text('清除生日')),
            ],
          ),
        );
      },
    );
    if (value != null && mounted) setState(() => _birthday = value);
  }

  Future<void> _pickRegion() async {
    try {
      final regions = await ref.read(musicRegionsProvider.future);
      if (!mounted) return;
      final selected = await showPlatformRegionPicker(
        context,
        regions,
        province: _province,
        city: _city,
      );
      if (selected != null && mounted) {
        setState(() {
          _province = selected.province;
          _city = selected.city;
        });
      }
    } on Object {
      if (mounted) setState(() => _error = '地区列表加载失败，请重试');
    }
  }

  String _regionLabel(List<MusicRegion>? regions) {
    var provinceLabel = _province ?? '', cityLabel = _city ?? '';
    if (regions != null) {
      final selected = resolveMusicRegion(
        regions,
        province: _province,
        city: _city,
      );
      final region = selected.province;
      if (region != null) {
        provinceLabel = region.name;
        final city = selected.city;
        if (city != null) cityLabel = city.name;
      }
    }
    return [
      provinceLabel,
      if (cityLabel != provinceLabel) cityLabel,
    ].where((s) => s.isNotEmpty).join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    if (ref.watch(usesQishuiProvider)) return const QishuiAccountPage();
    final current = ref.watch(platformAccountProvider).value;
    final valid =
        _owner != null &&
        current?.ownerId == _owner.ownerId &&
        current?.token == _owner.token;
    final details = valid
        ? ref.watch(platformEditableProfileProvider(_owner))
        : null;
    final scheme = Theme.of(context).colorScheme;
    final regions = ref.watch(musicRegionsProvider).value;
    final content = !valid
        ? const MusicFeatureMessage(message: '账号已变化，请返回后重新进入资料编辑。')
        : details!.when(
            loading: () => const Center(child: BetaActivityIndicator()),
            error: (_, _) => MusicFeatureMessage(
              message: '暂时无法读取${_owner.platformLabel}资料。请重试，避免覆盖尚未读取的字段。',
              onRetry: () =>
                  ref.invalidate(platformEditableProfileProvider(_owner)),
            ),
            data: (profile) {
              if (_initial == null) {
                _initial = profile;
                _nickname.text = profile.nickname;
                _signature.text = profile.signature ?? '';
                _sex = profile.sex;
                _birthday = profile.birthday;
                _province = profile.province;
                _city = profile.city;
              }
              final avatarSize = isWindowsDesktop ? 56.0 : 96.0;
              final avatar = Center(
                child: Semantics(
                  button: true,
                  label: '更换头像',
                  child: CupertinoButton(
                    key: const ValueKey('platform-edit-avatar'),
                    padding: const EdgeInsets.all(8),
                    onPressed: _busy ? null : _avatar,
                    child: Column(
                      children: [
                        if (_pendingAvatar != null)
                          ClipOval(
                            child: Image.memory(
                              _pendingAvatar!,
                              width: avatarSize,
                              height: avatarSize,
                              fit: BoxFit.cover,
                            ),
                          )
                        else
                          PlatformAvatar(
                            url: profile.avatarUrl,
                            size: avatarSize,
                          ),
                        SizedBox(height: isWindowsDesktop ? 4 : 12),
                        Text(
                          _uploading
                              ? '正在提交头像'
                              : _pendingAvatar != null
                              ? '头像已提交，等待审核'
                              : '更换头像',
                          style: const TextStyle(
                            fontSize: MusicTypography.subheadlineSize,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
              final nickname = Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _label('昵称'),
                  BetaGlassField(
                    child: TextField(
                      key: const ValueKey('platform-edit-nickname'),
                      controller: _nickname,
                      enabled: !_busy,
                      maxLength: 30,
                      contextMenuBuilder: buildBetaEditingMenu,
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(hintText: '输入昵称'),
                    ),
                  ),
                ],
              );
              final fields = <Widget>[
                if (isWindowsDesktop)
                  Row(
                    children: [
                      SizedBox(width: 96, child: avatar),
                      const SizedBox(width: 12),
                      Expanded(child: nickname),
                    ],
                  )
                else
                  nickname,
                SizedBox(height: isWindowsDesktop ? 14 : 22),
                Container(
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(22),
                  ),
                  child: Column(
                    children: [
                      _row('性别', switch (_sex) {
                        0 => '女',
                        1 => '男',
                        2 => '保密',
                        _ => '未设置',
                      }, _pickSex),
                      const Divider(height: 1, indent: 18, endIndent: 18),
                      _row(
                        '生日',
                        _birthday?.isNotEmpty == true ? _birthday! : '未设置',
                        _pickBirthday,
                      ),
                      const Divider(height: 1, indent: 18, endIndent: 18),
                      _row('地区', _regionLabel(regions), _pickRegion),
                    ],
                  ),
                ),
                SizedBox(height: isWindowsDesktop ? 18 : 26),
                _label('个性签名'),
                BetaGlassField(
                  child: TextField(
                    key: const ValueKey('platform-edit-signature'),
                    controller: _signature,
                    enabled: !_busy,
                    minLines: 3,
                    maxLines: 5,
                    maxLength: 280,
                    contextMenuBuilder: buildBetaEditingMenu,
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(hintText: '写一点关于自己的话'),
                  ),
                ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 18),
                    child: Text(
                      _error!,
                      style: TextStyle(color: scheme.error, height: 1.5),
                    ),
                  ),
                if (!isWindowsDesktop) ...[
                  const SizedBox(height: 28),
                  BetaGlassButton(
                    key: const ValueKey('platform-edit-save'),
                    blue: true,
                    loading: _saving,
                    onPressed: _busy || _changes.isEmpty ? null : _save,
                    child: const Text('保存资料'),
                  ),
                ],
                const SizedBox(height: 14),
                Text(
                  '修改将同步到当前${_owner.platformLabel}账号。头像提交后需由平台审核。',
                  style: TextStyle(
                    color: scheme.onSurfaceVariant,
                    fontSize: MusicTypography.footnoteSize,
                    height: 1.6,
                  ),
                ),
              ];
              if (isWindowsDesktop) {
                // Keep Save visible in a short dialog and scroll only the form.
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(22, 14, 22, 12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: fields,
                        ),
                      ),
                    ),
                    const Divider(height: 1),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(22, 10, 22, 12),
                      child: Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: FilledButton(
                          key: const ValueKey('platform-edit-save'),
                          onPressed: _busy || _changes.isEmpty ? null : _save,
                          child: Text(_saving ? '正在保存…' : '保存资料'),
                        ),
                      ),
                    ),
                  ],
                );
              }
              return BetaGlassScrollBody(
                padding: const EdgeInsets.fromLTRB(22, 12, 22, 40),
                children: [avatar, const SizedBox(height: 18), ...fields],
              );
            },
          );
    return PopScope<Object?>(
      canPop: _allowExit || (!_busy && _changes.isEmpty),
      onPopInvokedWithResult: _leave,
      child: widget.inDesktopDialog
          ? SizedBox(
              height: 580,
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(22, 10, 12, 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            '编辑个人资料',
                            style: Theme.of(context).textTheme.headlineSmall,
                          ),
                        ),
                        IconButton(
                          tooltip: '关闭',
                          onPressed: _busy
                              ? null
                              : () => Navigator.maybePop(context),
                          icon: const Icon(CupertinoIcons.xmark),
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 1),
                  Expanded(child: content),
                ],
              ),
            )
          : MusicFeaturePage(title: '编辑个人资料', child: content),
    );
  }

  Widget _label(String text) => Padding(
    padding: const EdgeInsets.only(left: 8, bottom: 10),
    child: Text(
      text,
      style: const TextStyle(
        fontSize: MusicTypography.subheadlineSize,
        fontWeight: MusicTypography.bodyWeight,
      ),
    ),
  );
  Widget _row(String label, String value, VoidCallback onTap) =>
      CupertinoButton(
        padding: EdgeInsets.symmetric(
          horizontal: 18,
          vertical: isWindowsDesktop ? 13 : 20,
        ),
        onPressed: _busy ? null : onTap,
        child: Row(
          children: [
            Text(
              label,
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurface,
                fontSize: MusicTypography.calloutSize,
              ),
            ),
            const SizedBox(width: 20),
            Expanded(
              child: Text(
                value.isEmpty ? '未设置' : value,
                textAlign: TextAlign.right,
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                  fontSize: MusicTypography.subheadlineSize,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Icon(
              CupertinoIcons.chevron_forward,
              size: 15,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ],
        ),
      );
}

/// Encode one center crop, then use the same bytes for preview and submission.
Future<Uint8List> _squareAvatar(Uint8List bytes) async {
  final codec = await ui.instantiateImageCodec(bytes);
  try {
    final image = (await codec.getNextFrame()).image;
    try {
      final source = image.width < image.height ? image.width : image.height;
      final edge = source < 512 ? source : 512;
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.drawImageRect(
        image,
        Rect.fromLTWH(
          (image.width - source) / 2,
          (image.height - source) / 2,
          source.toDouble(),
          source.toDouble(),
        ),
        Rect.fromLTWH(0, 0, edge.toDouble(), edge.toDouble()),
        Paint()..filterQuality = FilterQuality.medium,
      );
      final picture = recorder.endRecording();
      try {
        final cropped = await picture.toImage(edge, edge);
        try {
          final encoded = await cropped.toByteData(
            format: ui.ImageByteFormat.png,
          );
          if (encoded == null) throw StateError('暂时无法处理这张头像');
          return encoded.buffer.asUint8List(
            encoded.offsetInBytes,
            encoded.lengthInBytes,
          );
        } finally {
          cropped.dispose();
        }
      } finally {
        picture.dispose();
      }
    } finally {
      image.dispose();
    }
  } finally {
    codec.dispose();
  }
}
