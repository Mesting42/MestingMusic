import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/widgets/music_glass_inputs.dart';
import '../../../shared/widgets/music_notice.dart';
import '../../../shared/widgets/beta_popup_menu_button.dart';
import 'lyric_fx_settings.dart';
import 'lyric_stage_content.dart';
import 'lyric_visual_preferences.dart';

class LyricFxPanel extends ConsumerWidget {
  const LyricFxPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scene = ref.watch(lyricVisualProvider);
    final values = ref.watch(lyricFxSettingsProvider).forScene(scene);
    final edits = ref.read(lyricFxSettingsProvider.notifier);
    Future<void> save() async {
      try {
        await edits.commit();
      } catch (_) {
        if (context.mounted) {
          showMusicNotice(
            context,
            icon: Icons.error_outline_rounded,
            title: '歌词特效参数未保存',
            message: '请再次调整或重试',
          );
        }
      }
    }

    void change(LyricFx key, num value) => edits.preview(scene, key, value);
    void reset(bool local) {
      edits.reset(scene, local: local);
      save();
    }

    final groups = <FxGroup, List<LyricFx>>{
      for (final group in FxGroup.values)
        group: [
          for (final item in LyricFx.values)
            if (item.group == group && item.visibleFor(scene, values)) item,
        ],
    }..removeWhere((_, items) => items.isEmpty);
    final common = groups.keys.where((group) => !group.local).toList();
    final local = groups.keys.where((group) => group.local).toList();

    Widget section(FxGroup group) => ExpansionTile(
      key: PageStorageKey('lyric-fx-group-${group.name}'),
      initiallyExpanded: group == common.firstOrNull,
      maintainState: false,
      tilePadding: const EdgeInsets.symmetric(horizontal: 8),
      childrenPadding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
      title: Text(group.label, style: Theme.of(context).textTheme.titleSmall),
      children: [
        for (final item in groups[group]!)
          _ParameterRow(
            parameter: item,
            value: values[item],
            color: item.color ? values.color(item) : null,
            onPreview: (value) => change(item, value),
            onCommit: save,
          ),
      ],
    );

    final controls = ListView(
      key: PageStorageKey('lyric-fx-panel-${scene.id}'),
      padding: const EdgeInsets.symmetric(horizontal: 6),
      children: [
        _PanelHeading(text: '${scene.label} · 通用参数', reset: () => reset(false)),
        for (final group in common) section(group),
        if (local.isNotEmpty) ...[
          const SizedBox(height: 8),
          _PanelHeading(
            text: '${scene.label} · 专属参数',
            reset: () => reset(true),
          ),
          for (final group in local) section(group),
        ],
      ],
    );
    final preview = ClipRRect(
      borderRadius: BorderRadius.circular(15),
      child: ColoredBox(
        color: const Color(0xff07080a),
        child: Stack(
          fit: StackFit.expand,
          children: [
            const IgnorePointer(child: LyricStageContent(preview: true)),
            PositionedDirectional(
              start: 9,
              top: 7,
              child: ColoredBox(
                color: const Color(0xa3000000),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 3,
                  ),
                  child: Text(
                    '预览',
                    style: Theme.of(
                      context,
                    ).textTheme.labelSmall?.copyWith(color: Colors.white),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
    return LayoutBuilder(
      builder: (context, bounds) {
        if (bounds.maxWidth >= 530) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(flex: 4, child: preview),
              const SizedBox(width: 12),
              Expanded(flex: 6, child: controls),
            ],
          );
        }
        return Column(
          children: [
            if (bounds.maxHeight >= 205)
              SizedBox(
                height: (bounds.maxHeight * .28).clamp(66.0, 138.0),
                child: preview,
              ),
            Expanded(child: controls),
          ],
        );
      },
    );
  }
}

class _PanelHeading extends StatelessWidget {
  const _PanelHeading({required this.text, required this.reset});
  final String text;
  final VoidCallback reset;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Text(text, style: Theme.of(context).textTheme.titleSmall),
      ),
      TextButton(onPressed: reset, child: const Text('恢复默认')),
    ],
  );
}

class _ParameterRow extends StatelessWidget {
  const _ParameterRow({
    required this.parameter,
    required this.value,
    required this.color,
    required this.onPreview,
    required this.onCommit,
  });

  final LyricFx parameter;
  final double value;
  final Color? color;
  final ValueChanged<num> onPreview;
  final Future<void> Function() onCommit;

  void _apply(num value) {
    onPreview(value);
    onCommit();
  }

  @override
  Widget build(BuildContext context) {
    final reset = IconButton(
      tooltip: '恢复${parameter.label}',
      icon: const Icon(Icons.restart_alt_rounded, size: 18),
      onPressed: value == parameter.initial
          ? null
          : () => _apply(parameter.initial),
    );
    final label = Text(parameter.label);
    if (parameter.toggle) {
      return Row(
        children: [
          Expanded(child: label),
          Switch.adaptive(
            key: ValueKey('lyric-fx-${parameter.name}'),
            value: value >= .5,
            onChanged: (value) => _apply(value ? 1 : 0),
          ),
          reset,
        ],
      );
    }
    if (parameter.color) {
      return Row(
        children: [
          Expanded(child: label),
          TextButton.icon(
            key: ValueKey('lyric-fx-${parameter.name}'),
            icon: Icon(Icons.circle, color: color, size: 14),
            label: Text(color == null ? '自动' : _hex(color!)),
            onPressed: () async {
              final selected = await showDialog<int>(
                context: context,
                builder: (_) =>
                    _ColorDialog(title: parameter.label, current: color),
              );
              if (context.mounted && selected != null) _apply(selected);
            },
          ),
          reset,
        ],
      );
    }
    if (parameter.choices.isNotEmpty) {
      return Row(
        children: [
          Expanded(child: label),
          BetaPopupMenuButton<int>(
            key: ValueKey('lyric-fx-${parameter.name}'),
            tooltip: parameter.label,
            width: 136,
            overArtwork: false,
            embeddedInPill: true,
            icon: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    parameter.choices[value.round().clamp(
                      0,
                      parameter.choices.length - 1,
                    )],
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const Icon(Icons.unfold_more_rounded, size: 15),
              ],
            ),
            itemBuilder: (_) => [
              for (var index = 0; index < parameter.choices.length; index++)
                CheckedPopupMenuItem<int>(
                  value: index,
                  checked: value.round() == index,
                  child: Text(parameter.choices[index]),
                ),
            ],
            onSelected: (index) => _apply(index),
          ),
          reset,
        ],
      );
    }
    final digits = parameter.max >= 10 && parameter.min >= 0 ? 0 : 2;
    final formatted = parameter == LyricFx.coverResolution
        ? '${value.round()} × ${value.round()}'
        : value.toStringAsFixed(digits);
    return Column(
      children: [
        Row(
          children: [
            Expanded(child: label),
            Text(formatted, style: Theme.of(context).textTheme.labelMedium),
            reset,
          ],
        ),
        Semantics(
          label: parameter.label,
          child: MusicSlider(
            key: ValueKey('lyric-fx-${parameter.name}'),
            min: parameter.min,
            max: parameter.max,
            value: value,
            divisions: parameter.steps,
            label: formatted,
            onChanged: onPreview,
            onChangeEnd: (_) => onCommit(),
          ),
        ),
      ],
    );
  }
}

String _hex(Color color) =>
    '#${(color.toARGB32() & 0xffffff).toRadixString(16).padLeft(6, '0').toUpperCase()}';

class _ColorDialog extends StatefulWidget {
  const _ColorDialog({required this.title, this.current});
  final String title;
  final Color? current;

  @override
  State<_ColorDialog> createState() => _ColorDialogState();
}

class _ColorDialogState extends State<_ColorDialog> {
  late final _entry = TextEditingController(
    text: widget.current == null ? '' : _hex(widget.current!),
  );
  final _form = GlobalKey<FormState>();

  int? _rgb() {
    final text = _entry.text.trim().replaceFirst('#', '');
    return RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(text)
        ? int.parse(text, radix: 16)
        : null;
  }

  @override
  void dispose() {
    _entry.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: SingleChildScrollView(
      child: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Wrap(
              spacing: 5,
              runSpacing: 2,
              children: [
                for (final rgb in [
                  0xfff6e8,
                  0x8fd8ff,
                  0xfdd0e1,
                  0xd8a7ff,
                  0x78ebc9,
                  0xffcc77,
                  0xd35057,
                  0x101628,
                ])
                  IconButton(
                    tooltip: _hex(Color(0xff000000 | rgb)),
                    onPressed: () => Navigator.pop(context, rgb),
                    icon: Icon(Icons.circle, color: Color(0xff000000 | rgb)),
                  ),
              ],
            ),
            TextFormField(
              controller: _entry,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(
                labelText: '十六进制颜色',
                hintText: '#8FD8FF',
              ),
              validator: (_) => _rgb() == null ? '输入 6 位十六进制色值' : null,
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context, -1),
        child: const Text('自动'),
      ),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: () {
          if (_form.currentState!.validate()) Navigator.pop(context, _rgb());
        },
        child: const Text('应用'),
      ),
    ],
  );
}
