import '../../../shared/widgets/music_activity_indicator.dart';
import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/widgets/beta_content_insets.dart';
import '../../../shared/widgets/beta_page_motion.dart';
import '../../../shared/widgets/beta_selection_controls.dart';
import '../data/kugou_effect_catalog_repository.dart';
import '../data/kugou_official_effect_catalog.dart';
import 'kugou_effect_info_page.dart';
import 'platform_design.dart';

final _ambientCategoriesProvider =
    FutureProvider.autoDispose<List<KugouEffectAmbientCategory>>(
      (ref) =>
          ref.watch(kugouEffectCatalogRepositoryProvider).ambientCategories(),
    );

class KugouAmbientEffectsPage extends ConsumerStatefulWidget {
  const KugouAmbientEffectsPage({super.key});

  @override
  ConsumerState<KugouAmbientEffectsPage> createState() =>
      _KugouEffectAmbientPageState();
}

class _KugouEffectAmbientPageState
    extends ConsumerState<KugouAmbientEffectsPage> {
  final _items = <KugouEffectAmbientSound>[];
  int? _category;
  int _page = 0, _generation = 0;
  bool _loading = false, _failed = false, _hasMore = false;

  void _select(int category) {
    if (_category == category) return;
    setState(() {
      _category = category;
      _generation++;
      _items.clear();
      _page = 0;
      _loading = false;
      _failed = false;
      _hasMore = false;
    });
    unawaited(_load());
  }

  Future<void> _load() async {
    final category = _category;
    if (category == null || _loading) return;
    final generation = _generation;
    final page = _page + 1;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final result = await ref
          .read(kugouEffectCatalogRepositoryProvider)
          .ambientSounds(category, page: page);
      if (!mounted || generation != _generation) return;
      final ids = _items.map((item) => item.id).toSet();
      setState(() {
        _items.addAll(result.items.where((item) => ids.add(item.id)));
        _page = page;
        _hasMore = result.hasMore;
        _loading = false;
      });
    } on Object {
      if (!mounted || generation != _generation) return;
      setState(() {
        _loading = false;
        _failed = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) => PlatformPageFrame(
    settingsPage: true,
    title: '环境音效',
    child: ref
        .watch(_ambientCategoriesProvider)
        .when(
          loading: () => const Center(child: MusicActivityIndicator.windows()),
          error: (_, _) => Center(
            child: TextButton(
              onPressed: () => ref.invalidate(_ambientCategoriesProvider),
              child: const Text('分类读取失败，重试'),
            ),
          ),
          data: (categories) {
            if (categories.isEmpty) {
              return const Center(child: Text('酷狗暂无环境音效分类'));
            }
            if (_category == null) {
              final first = categories.first.id;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted && _category == null) _select(first);
              });
            }
            return ListView(
              padding: BetaContentInsets.musicPaddingOf(
                context,
                const EdgeInsets.fromLTRB(16, 10, 16, 28),
              ),
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    for (final category in categories)
                      BetaSelectionChip(
                        label: Text(category.name),
                        selected: category.id == _category,
                        onSelected: (_) => _select(category.id),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                for (final item in _items)
                  ListTile(
                    key: ValueKey('ambient-${item.id}'),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 2,
                      vertical: 6,
                    ),
                    leading: KugouEffectArtwork(item.icon),
                    title: Text(
                      item.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      item.description.isNotEmpty
                          ? item.description
                          : item.author,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: const Icon(
                      CupertinoIcons.chevron_forward,
                      size: 16,
                    ),
                    onTap: () => Navigator.of(context).push(
                      betaContentRoute<void>(
                        KugouEffectInfoPage(
                          KugouOfficialEffectInfo(
                            id: '${item.id}',
                            name: item.name,
                            description: item.description,
                            icon: item.icon,
                          ),
                        ),
                      ),
                    ),
                  ),
                if (_loading)
                  const Center(
                    child: Padding(
                      padding: EdgeInsets.all(16),
                      child: MusicActivityIndicator.windows(),
                    ),
                  ),
                if (_failed)
                  Center(
                    child: TextButton(
                      onPressed: _load,
                      child: const Text('音效读取失败，重试'),
                    ),
                  ),
                if (!_loading && !_failed && _hasMore)
                  Center(
                    child: TextButton(
                      onPressed: _load,
                      child: const Text('加载更多'),
                    ),
                  ),
                if (!_loading &&
                    !_failed &&
                    _category != null &&
                    _items.isEmpty)
                  const Center(child: Text('酷狗暂无此类环境音效')),
              ],
            );
          },
        ),
  );
}
