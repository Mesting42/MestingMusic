import '../../../shared/widgets/music_notice.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../app/windows/desktop_window_chrome.dart';
import '../../../shared/widgets/beta_glass_controls.dart';
import '../../../shared/widgets/beta_page_motion.dart';
import 'bikini_scene.dart';
import 'theme_pack.dart';
import 'theme_pack_host.dart';

/// Keep the existing dress-up sheet compact. The full preview has its own
/// scrollable page instead of pushing appearance/player controls offscreen.
class ThemePackEntry extends ConsumerWidget {
  const ThemePackEntry({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selected = ref.watch(appThemePackProvider);
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: ListTile(
        key: const ValueKey('theme-pack-entry'),
        contentPadding: const EdgeInsets.symmetric(horizontal: 12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        tileColor: Theme.of(context).colorScheme.surfaceContainerLow,
        leading: Icon(
          Icons.waves_rounded,
          color: Theme.of(context).colorScheme.primary,
        ),
        title: const Text('全应用主题'),
        subtitle: Text(
          selected == AppThemePack.bikiniBottom
              ? '比奇堡奇遇 · 素材已内置'
              : '默认 · 可选比奇堡奇遇',
        ),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () => Navigator.of(context).push(
          MestingPageRoute<void>(
            builder: (_) => const DesktopTitleBarInset(child: ThemePackPage()),
          ),
        ),
      ),
    );
  }
}

class ThemePackPage extends StatelessWidget {
  const ThemePackPage({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Theme.of(context).colorScheme.surface,
    appBar: AppBar(
      leadingWidth: 68,
      leading: const Center(child: BetaGlassBackButton()),
      title: const Text('全应用主题'),
    ),
    body: SafeArea(
      top: false,
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: const [ThemePackPicker()],
      ),
    ),
  );
}

/// One free, local choice for all accounts. Other dress-up selections remain
/// independent and become visible again when the user returns to Original.
class ThemePackPicker extends ConsumerStatefulWidget {
  const ThemePackPicker({super.key});
  @override
  ConsumerState<ThemePackPicker> createState() => _ThemePackPickerState();
}

class _ThemePackPickerState extends ConsumerState<ThemePackPicker> {
  bool _busy = false;
  Future<void> _select(AppThemePack pack) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await ThemePackHost.select(context, pack);
    } catch (_) {
      if (mounted) {
        showMusicNotice(
          context,
          icon: Icons.error_outline_rounded,
          title: '主题暂未应用，请重试',
          message: '',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final selected = ref.watch(appThemePackProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('全应用主题', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 6),
        const Text('所有主题免费。素材随安装包提供，切换即可使用。'),
        const SizedBox(height: 12),
        ClipRRect(
          borderRadius: BorderRadius.circular(20),
          child: const SizedBox(
            height: 140,
            child: BikiniSceneView(animate: false),
          ),
        ),
        const SizedBox(height: 10),
        const Text(
          '比奇堡奇遇 · 立体卡通',
          style: TextStyle(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 4),
        const Text('海底场景与角色表情覆盖三个平台；停留时轻动，滚动或切页时暂停。'),
        const SizedBox(height: 12),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            for (final pack in AppThemePack.values)
              Semantics(
                selected: selected == pack,
                child: BetaGlassButton(
                  key: ValueKey('theme-pack-${pack.name}'),
                  label: pack == AppThemePack.original ? '使用默认主题' : '使用比奇堡奇遇主题',
                  onPressed: _busy ? null : () => _select(pack),
                  child: Text(
                    '${selected == pack ? '✓ ' : ''}${pack == AppThemePack.original ? '默认' : '比奇堡奇遇'}',
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 24),
      ],
    );
  }
}
