import '../../../shared/widgets/music_activity_indicator.dart';
import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/widgets/beta_content_insets.dart';
import '../../../shared/widgets/beta_page_motion.dart';
import '../data/kugou_effect_catalog_repository.dart';
import '../data/kugou_official_effect_catalog.dart';
import 'kugou_effect_info_page.dart';
import 'platform_design.dart';

final _effectHotwordsProvider = FutureProvider.autoDispose<List<String>>(
  (ref) => ref.watch(kugouEffectCatalogRepositoryProvider).hotwords(),
);

class KugouOfficialEffectSearchPage extends ConsumerStatefulWidget {
  const KugouOfficialEffectSearchPage({super.key});

  @override
  ConsumerState<KugouOfficialEffectSearchPage> createState() =>
      _KugouEffectSearchPageState();
}

class _KugouEffectSearchPageState
    extends ConsumerState<KugouOfficialEffectSearchPage> {
  final _input = TextEditingController();
  final _items = <KugouEffectCatalogItem>[];
  String _query = '';
  int _page = 0;
  int _generation = 0;
  bool _loading = false;
  bool _hasMore = false;
  bool _failed = false;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  void _submit(String input) {
    final query = input.trim();
    // A freshly submitted query always owns a fresh page cursor. Keep the
    // most recent input independent of any slower earlier network result.
    setState(() {
      _generation++;
      _query = query;
      _page = 0;
      _items.clear();
      _loading = false;
      _hasMore = false;
      _failed = false;
    });
    if (query.isNotEmpty) unawaited(_load());
  }

  Future<void> _load() async {
    if (_query.isEmpty || _loading) return;
    final generation = _generation;
    final page = _page + 1;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final result = await ref
          .read(kugouEffectCatalogRepositoryProvider)
          .search(_query, page: page);
      if (!mounted || _generation != generation) return;
      final seen = {for (final item in _items) (item.kind, item.id)};
      setState(() {
        _items.addAll(
          result.items.where((item) => seen.add((item.kind, item.id))),
        );
        _page = page;
        _hasMore = result.hasMore;
        _loading = false;
      });
    } on Object {
      if (!mounted || _generation != generation) return;
      setState(() {
        _loading = false;
        _failed = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) => PlatformPageFrame(
    settingsPage: true,
    title: '搜索音效',
    child: Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
          child: Row(
            children: [
              Expanded(
                child: CupertinoSearchTextField(
                  controller: _input,
                  placeholder: '搜索酷狗音效和耳机',
                  onSubmitted: _submit,
                  onChanged: (value) {
                    if (value.trim().isEmpty && _query.isNotEmpty) _submit('');
                  },
                ),
              ),
              TextButton(
                onPressed: () {
                  FocusScope.of(context).unfocus();
                  _submit(_input.text);
                },
                child: const Text('搜索'),
              ),
            ],
          ),
        ),
        if (_query.isEmpty)
          if (ref.watch(_effectHotwordsProvider).value case final words?
              when words.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final word in words.take(12))
                    ActionChip(
                      label: Text(word),
                      onPressed: () {
                        _input.text = word;
                        FocusScope.of(context).unfocus();
                        _submit(word);
                      },
                    ),
                ],
              ),
            ),
        Expanded(
          child: ListView.builder(
            padding: BetaContentInsets.musicPaddingOf(
              context,
              const EdgeInsets.fromLTRB(16, 8, 16, 24),
            ),
            itemCount: _items.length + 1,
            itemBuilder: (context, index) {
              if (index == _items.length) {
                if (_loading) {
                  return const Center(
                    child: Padding(
                      padding: EdgeInsets.all(14),
                      child: MusicActivityIndicator.windows(),
                    ),
                  );
                }
                if (_failed) {
                  return Center(
                    child: TextButton(
                      onPressed: _load,
                      child: const Text('搜索请求失败，重试'),
                    ),
                  );
                }
                if (_hasMore) {
                  return Center(
                    child: TextButton(
                      onPressed: _load,
                      child: const Text('加载更多'),
                    ),
                  );
                }
                if (_query.isNotEmpty && _items.isEmpty) {
                  return const Center(child: Text('酷狗没有返回匹配的音效'));
                }
                return const SizedBox.shrink();
              }
              final item = _items[index];
              final effect = KugouOfficialEffectInfo(
                id: item.id,
                name: item.name,
                icon: item.icon,
                description: item.description,
                trialType: item.type,
              );
              return ListTile(
                key: ValueKey((item.kind, item.id)),
                leading: KugouEffectArtwork(effect.icon),
                title: Text(
                  effect.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: effect.description.isEmpty
                    ? null
                    : Text(
                        effect.description,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                trailing: const Icon(CupertinoIcons.chevron_forward, size: 16),
                onTap: () => Navigator.of(
                  context,
                ).push(betaContentRoute<void>(KugouEffectInfoPage(effect))),
              );
            },
          ),
        ),
      ],
    ),
  );
}
