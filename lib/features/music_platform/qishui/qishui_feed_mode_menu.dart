import '../../../shared/widgets/music_activity_indicator.dart';
import 'package:flutter/material.dart';
import '../../../shared/widgets/beta_glass_controls.dart';
import '../../../shared/widgets/beta_anchored_menu.dart';
import 'qishui_models.dart';

/// The liquid lens gets a stable target once the mode choices are ready.
class QishuiFeedModeMenu extends StatefulWidget {
  const QishuiFeedModeMenu({
    required this.load,
    required this.onSelected,
    required this.isCurrent,
    this.selected,
    this.readyOptions,
    this.reload,
    super.key,
  });
  final Future<List<QishuiFeedMode>> Function() load;
  final ValueChanged<QishuiFeedMode> onSelected;
  final bool Function() isCurrent;
  final QishuiFeedMode? selected;
  final List<QishuiFeedMode>? readyOptions;
  final Future<List<QishuiFeedMode>> Function()? reload;

  @override
  State<QishuiFeedModeMenu> createState() => _QishuiFeedModeMenuState();
}

class _QishuiFeedModeMenuState extends State<QishuiFeedModeMenu> {
  bool _opening = false;
  bool _loading = false;

  Future<void> _show(BuildContext anchor) async {
    if (_opening || !widget.isCurrent()) return;
    _opening = true;
    try {
      Object? result;
      do {
        var options = result == _ModeAction.retry ? null : widget.readyOptions;
        if (options == null) {
          setState(() => _loading = true);
          try {
            final load = result == _ModeAction.retry
                ? widget.reload ?? widget.load
                : widget.load;
            options = List.unmodifiable(await load());
          } on Object {
            // Retry keeps the same anchored selector and lens.
          }
          if (!mounted) return;
          setState(() => _loading = false);
          await WidgetsBinding.instance.endOfFrame;
        }
        if (!anchor.mounted || !widget.isCurrent()) return;
        final visibleOptions = options;
        result = await showBetaPlatformSelector<Object>(
          trigger: anchor,
          width: 300,
          maxHeight: MediaQuery.sizeOf(anchor).height * .52,
          blurInShader: true,
          label: '关闭听歌模式',
          builder: (menu) => _QishuiModeOptions(
            modes: visibleOptions,
            selectedId: widget.selected?.id,
          ),
        );
        if (!mounted || !widget.isCurrent()) return;
      } while (result == _ModeAction.retry);
      if (result is QishuiFeedMode) widget.onSelected(result);
    } finally {
      _opening = false;
    }
  }

  @override
  Widget build(BuildContext context) => Builder(
    builder: (anchor) => BetaGlassButton(
      key: const ValueKey('qishui-feed-mode-dropdown'),
      label: '听歌模式：${widget.selected?.name ?? '请选择'}',
      height: 46,
      horizontalPadding: 14,
      onPressed: () => _show(anchor),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
              widget.selected?.name ?? '听歌模式',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 5),
          SizedBox.square(
            dimension: 24,
            child: _loading
                ? const Padding(
                    padding: EdgeInsets.all(4),
                    child: MusicActivityIndicator.windows(
                      strokeWidth: 2,
                      radius: 8,
                      label: '正在读取听歌模式',
                    ),
                  )
                : const Icon(Icons.expand_more_rounded),
          ),
        ],
      ),
    ),
  );
}

enum _ModeAction { retry }

class _QishuiModeOptions extends StatelessWidget {
  const _QishuiModeOptions({required this.modes, required this.selectedId});
  final List<QishuiFeedMode>? modes;
  final String? selectedId;

  @override
  Widget build(BuildContext context) {
    final options = modes;
    return SingleChildScrollView(
      key: const ValueKey('qishui-feed-mode-options'),
      primary: false,
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (options == null || options.isEmpty) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
              child: Text(options == null ? '听歌模式暂时无法读取' : '汽水暂未返回听歌模式'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, _ModeAction.retry),
              child: const Text('重新读取'),
            ),
          ] else
            for (final mode in options)
              ListTile(
                selected: mode.id == selectedId,
                title: Text(mode.name),
                trailing: mode.id == selectedId
                    ? const Icon(Icons.check_rounded)
                    : null,
                onTap: () => Navigator.pop(context, mode),
              ),
        ],
      ),
    );
  }
}
