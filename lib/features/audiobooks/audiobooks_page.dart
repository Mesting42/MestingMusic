import '../../shared/widgets/beta_content_insets.dart';
import '../../shared/widgets/beta_page_motion.dart';
import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/audio/playback_providers.dart';
import '../../core/platform/windows_desktop.dart';
import '../../shared/widgets/beta_bottom_search.dart';
import '../../shared/widgets/beta_anchored_menu.dart';
import '../../shared/widgets/beta_page_search_layout.dart';
import '../../shared/widgets/artwork_image.dart';
import '../../shared/widgets/beta_glass_controls.dart';
import '../music_platform/data/music_platform_api.dart';
import '../music_platform/presentation/platform_design.dart';
import '../music_platform/presentation/platform_feedback.dart';
import '../player/presentation/beta_playback_actions.dart';
import '../music_platform/presentation/platform_comments_page.dart';
import 'audiobook_models.dart';
import 'audiobook_playback.dart';
import 'audiobook_repository.dart';
import 'audiobook_resume.dart';
import '../themes/music_typography.dart';

class AudiobooksPage extends ConsumerStatefulWidget {
  const AudiobooksPage({
    this.freeLibrary = false,
    this.initialCategory,
    super.key,
  }) : assert(!freeLibrary || initialCategory == null);

  final bool freeLibrary;
  final BookCategory? initialCategory;
  @override
  ConsumerState<AudiobooksPage> createState() => _AudiobooksPageState();
}

class _AudiobooksPageState extends ConsumerState<AudiobooksPage> {
  late final _bottomSearch = BetaPageSearchController(
    hintText: '搜索书名、作者',
    onSubmitted: (_) => _submit(),
    onCleared: _clearSearch,
  );
  TextEditingController get _search => _bottomSearch.text;
  final _scroll = ScrollController();
  AudiobookRepository? _repository;
  Completer<void>? _abort;
  int _generation = 0, _page = 0;
  bool _loading = true,
      _loadingMore = false,
      _hasMore = false,
      _resuming = false;
  late String _category = widget.initialCategory?.id ?? '906';
  String _query = '';
  int _sort = 0, _gender = 0, _status = 0;
  BookRecommendation _recommendation = BookRecommendation.daily;
  String? _error;
  List<BookAlbum> _albums = const [];

  // Category pages share pagination and album navigation with the library.
  bool get _home =>
      _query.isEmpty && !widget.freeLibrary && widget.initialCategory == null;
  BookCategory _featuredCategory = _homeGenres.first.category;
  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_scroll.position.extentAfter < 400 &&
          _hasMore &&
          !_loading &&
          !_loadingMore &&
          _error == null) {
        unawaited(_load(reset: false));
      }
    });
  }

  @override
  void dispose() {
    _generation++;
    if (_abort?.isCompleted == false) {
      _abort!.complete();
    }
    _bottomSearch.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _cancel() {
    if (_abort?.isCompleted == false) _abort!.complete();
    _abort = Completer<void>();
  }

  Future<void> _refreshAll() async {
    if (_home) {
      for (final section in BookRecommendation.values) {
        ref.invalidate(bookRecommendationsProvider(section));
      }
      if (isWindowsDesktop) {
        ref.invalidate(bookCategoriesProvider);
        ref.invalidate(bookCategoryShelfProvider(_featuredCategory.id));
      }
      return;
    }
    if (widget.freeLibrary) ref.invalidate(bookCategoriesProvider);
    await _load();
  }

  Future<void> _load({bool reset = true}) async {
    final repo = _repository;
    if (repo == null || !reset && (_loading || _loadingMore || !_hasMore)) {
      return;
    }
    if (reset) {
      _generation++;
      _cancel();
    }
    if (_home) {
      setState(() {
        _loading = false;
        _loadingMore = false;
        _hasMore = false;
        _error = null;
      });
      return;
    }
    final generation = _generation, requestedPage = reset ? 1 : _page + 1;
    setState(() {
      if (reset) {
        _loading = true;
      } else {
        _loadingMore = true;
      }
      _error = null;
    });
    try {
      final result = _query.isEmpty
          ? await repo.albums(
              category: _category,
              freeOnly: widget.freeLibrary,
              sort: _sort,
              gender: _gender,
              status: _status,
              page: requestedPage,
              abortTrigger: _abort?.future,
            )
          : await repo.search(
              _query,
              page: requestedPage,
              abortTrigger: _abort?.future,
            );
      if (!mounted || generation != _generation) return;
      final ids = <String>{};
      setState(() {
        _albums = [
          if (!reset) ..._albums,
          ...result.items,
        ].where((a) => ids.add(a.id)).toList();
        _page = requestedPage;
        _hasMore = result.hasMore;
      });
    } catch (error) {
      if (mounted && generation == _generation) {
        setState(() => _error = _bookError(error));
      }
    } finally {
      if (mounted && generation == _generation) {
        setState(() {
          _loading = false;
          _loadingMore = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final repository = ref.watch(audiobookRepositoryProvider);
    // The root binding persists chapter progress outside this page as well.
    ref.watch(audiobookProgressBindingProvider);
    final store = ref.watch(audiobookResumeStoreProvider);
    final categoryState = widget.freeLibrary
        ? ref.watch(bookCategoriesProvider)
        : null;
    // Discard previous-account values on a dependency reload. A refresh of
    // the current account may keep its last successful category list visible.
    final categories = categoryState?.isReloading == true
        ? const <BookCategory>[]
        : categoryState?.value ?? const <BookCategory>[];
    if (_repository != repository) {
      _generation++;
      _cancel();
      _repository = repository;
      _albums = const [];
      _loading = !_home;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _repository == repository && !_home) {
          unawaited(_load());
        }
      });
    }
    final width = MediaQuery.sizeOf(context).width;
    final home = _home;
    final columns = width >= 700
        ? 4
        : width < 350 || MediaQuery.textScalerOf(context).scale(14) > 21
        ? 2
        : 3;
    return BetaPageSearchLayout(
      controller: _bottomSearch,
      child: PlatformPageFrame(
        title: widget.freeLibrary
            ? '免费听书库'
            : widget.initialCategory?.name ?? '听书',
        actions: [
          BetaGlassButton(
            label: '刷新听书',
            width: 48,
            height: 48,
            onPressed: _loading ? null : _refreshAll,
            child: const Icon(CupertinoIcons.arrow_clockwise, size: 21),
          ),
        ],
        child: CustomScrollView(
          controller: _scroll,
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(22, 16, 22, 22),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (home) ...[
                      if (!isWindowsDesktop)
                        _BookSearchEntry(
                          onTap: () {
                            _bottomSearch.setActive(true);
                            _bottomSearch.focus.requestFocus();
                          },
                        ),
                      ListenableBuilder(
                        listenable: store,
                        builder: (context, _) {
                          final entries = store.entries.take(3).toList();
                          if (entries.isEmpty) return const SizedBox.shrink();
                          return Padding(
                            padding: const EdgeInsets.only(top: 16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                const PlatformSectionTitle('继续收听'),
                                _BookResumeCard(
                                  entry: entries.first,
                                  busy: _resuming,
                                  onResume: _resume,
                                ),
                                if (entries.length > 1)
                                  ExpansionTile(
                                    title: const Text('更多续听'),
                                    tilePadding: EdgeInsets.zero,
                                    children: [
                                      for (final entry in entries.skip(1))
                                        Padding(
                                          padding: const EdgeInsets.only(
                                            bottom: 8,
                                          ),
                                          child: _BookResumeCard(
                                            entry: entry,
                                            busy: _resuming,
                                            onResume: _resume,
                                          ),
                                        ),
                                    ],
                                  ),
                              ],
                            ),
                          );
                        },
                      ),
                      const SizedBox(height: 12),
                      _FreeLibraryEntry(
                        onTap: () => Navigator.of(context).push(
                          mestingCupertinoRoute<void>(
                            const AudiobooksPage(freeLibrary: true),
                          ),
                        ),
                      ),
                    ],
                    if (!home) const SizedBox(height: 18),
                    if (_query.isNotEmpty)
                      PlatformSectionTitle('“$_query”的搜索结果'),
                    if (widget.freeLibrary && _query.isEmpty) _freeFilters(),
                    if (widget.freeLibrary &&
                        _query.isEmpty &&
                        categories.isNotEmpty)
                      SizedBox(
                        height:
                            46 +
                            (MediaQuery.textScalerOf(context).scale(16) - 16)
                                .clamp(0, 30),
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          itemCount: categories.length,
                          separatorBuilder: (_, _) => const SizedBox(width: 8),
                          itemBuilder: (context, index) {
                            final category = categories[index];
                            return _BookCategoryButton(
                              label: category.name,
                              selected: _category == category.id,
                              onTap: () {
                                FocusScope.of(context).unfocus();
                                _search.clear();
                                _query = '';
                                _bottomSearch.hasResults = false;
                                _category = category.id;
                                unawaited(_load());
                              },
                            );
                          },
                        ),
                      ),
                    if (widget.freeLibrary &&
                        categories.isEmpty &&
                        categoryState?.hasError == true &&
                        categoryState?.isLoading != true)
                      TextButton(
                        onPressed: () => ref.invalidate(bookCategoriesProvider),
                        child: const Text('重新加载分类'),
                      ),
                    if (_query.isNotEmpty)
                      TextButton(
                        onPressed: _bottomSearch.clearResults,
                        child: const Text('返回书库'),
                      ),
                    if (!home && _loading)
                      const Padding(
                        padding: EdgeInsets.all(35),
                        child: Center(child: BetaActivityIndicator()),
                      ),
                    if (!home && !_loading && _albums.isEmpty && _error == null)
                      const _BookMessage('暂未找到相关听书内容，换一个关键词或分类试试。'),
                  ],
                ),
              ),
            ),
            if (home) ...[
              if (isWindowsDesktop)
                SliverToBoxAdapter(
                  child: _HomeBookGenreShortcuts(
                    onOpen: _openCategory,
                    onMore: _openCategoryDirectory,
                  ),
                ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(22, 0, 22, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const PlatformSectionTitle('为你推荐'),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          for (final section in BookRecommendation.values)
                            _BookCategoryButton(
                              label: switch (section) {
                                BookRecommendation.daily => '每日精选',
                                BookRecommendation.rank => '排行榜',
                                BookRecommendation.week => '每周',
                                BookRecommendation.vip => '会员',
                              },
                              selected: section == _recommendation,
                              onTap: () =>
                                  setState(() => _recommendation = section),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: _RecommendationShelf(
                  key: ValueKey(_recommendation),
                  section: _recommendation,
                  showTitle: false,
                  onOpen: _openAlbum,
                ),
              ),
              if (isWindowsDesktop)
                SliverToBoxAdapter(
                  child: _HomeBookCategoryShelf(
                    category: _featuredCategory,
                    onSelect: _selectFeaturedCategory,
                    onOpen: _openAlbum,
                    onOpenCategory: () => _openCategory(_featuredCategory),
                  ),
                ),
              if (_recommendation == BookRecommendation.daily)
                SliverToBoxAdapter(
                  child: _RecommendationShelf(
                    section: BookRecommendation.rank,
                    title: '热门推荐',
                    onOpen: _openAlbum,
                  ),
                ),
            ],
            if (!home && !_loading)
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 22),
                sliver: SliverGrid(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns,
                    crossAxisSpacing: 14,
                    mainAxisSpacing: 22,
                    mainAxisExtent:
                        (width - 44 - 14 * (columns - 1)) / columns +
                        82 *
                            (MediaQuery.textScalerOf(context).scale(14) / 14)
                                .clamp(1.0, 1.8),
                  ),
                  delegate: SliverChildBuilderDelegate((context, index) {
                    final album = _albums[index];
                    return Semantics(
                      button: true,
                      label: '打开${album.name}',
                      child: InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: () => _openAlbum(album),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            AspectRatio(
                              aspectRatio: 1,
                              child: _BookCover(album: album),
                            ),
                            const SizedBox(height: 9),
                            Text(
                              album.name,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: MusicTypography.titleWeight,
                                height: 1.3,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              album.author,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                    );
                  }, childCount: _albums.length),
                ),
              ),
            SliverPadding(
              padding: BetaContentInsets.musicPaddingOf(
                context,
                EdgeInsets.fromLTRB(22, 22, 22, 160),
              ),
              sliver: SliverToBoxAdapter(
                child: Column(
                  children: [
                    if (!home && _error != null)
                      _BookMessage(
                        _error!,
                        retry: () => _load(reset: _albums.isEmpty),
                      ),
                    if (_loadingMore) const BetaActivityIndicator(),
                    if (!_loading &&
                        !_loadingMore &&
                        _hasMore &&
                        _error == null)
                      TextButton(
                        onPressed: () => _load(reset: false),
                        child: const Text('加载更多'),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _freeFilters() {
    Widget field(
      String title,
      int current,
      List<String> options,
      ValueChanged<int> change,
    ) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 10, bottom: 6),
            child: Text(title, style: Theme.of(context).textTheme.labelMedium),
          ),
          BetaAnchoredMenu<int>(
            tooltip: title,
            value: current,
            values: List.generate(options.length, (index) => index),
            label: (index) => options[index],
            onSelected: (next) {
              if (next == current) return;
              change(next);
              unawaited(_load());
            },
          ),
        ],
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        children: [
          field('排序', _sort, const [
            '默认',
            '播放量',
            '更新时间',
          ], (value) => _sort = value),
          const SizedBox(width: 6),
          field('频道', _gender, const [
            '不限',
            '男频',
            '女频',
          ], (value) => _gender = value),
          const SizedBox(width: 6),
          field('状态', _status, const [
            '全部',
            '连载',
            '完结',
          ], (value) => _status = value),
        ],
      ),
    );
  }

  void _submit() {
    FocusScope.of(context).unfocus();
    _query = _search.text.trim();
    _bottomSearch.hasResults = _query.isNotEmpty;
    unawaited(_load());
  }

  void _clearSearch() {
    _query = '';
    unawaited(_load());
  }

  void _openAlbum(BookAlbum album) => Navigator.of(
    context,
  ).push(mestingCupertinoRoute<void>(AudiobookAlbumPage(album: album)));

  void _selectFeaturedCategory(BookCategory category) =>
      setState(() => _featuredCategory = category);

  void _openCategory(BookCategory category) => Navigator.of(context).push(
    mestingCupertinoRoute<void>(AudiobooksPage(initialCategory: category)),
  );

  void _openCategoryDirectory() => Navigator.of(
    context,
  ).push(mestingCupertinoRoute<void>(const _BookCategoryDirectory()));
  Future<void> _resume(BookResume entry) async {
    setState(() => _resuming = true);
    try {
      await resumeAudiobook(context, ref, entry);
    } catch (error) {
      if (mounted) showPlatformFailure(context, error);
    } finally {
      if (mounted) setState(() => _resuming = false);
    }
  }
}

/// The top search shortcut hands focus to the same mounted glass editor.
class _BookSearchEntry extends StatelessWidget {
  const _BookSearchEntry({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: Color.alphaBlend(
        colors.onSurface.withValues(alpha: .05),
        colors.surface,
      ),
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        key: const ValueKey('audiobook-home-search'),
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Icon(
                CupertinoIcons.search,
                color: colors.onSurfaceVariant,
                size: 17,
              ),
              const SizedBox(width: 10),
              Flexible(
                child: Text(
                  '搜索书名、作者',
                  style: TextStyle(color: colors.onSurfaceVariant),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FreeLibraryEntry extends StatelessWidget {
  const _FreeLibraryEntry({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: Color.alphaBlend(
        colors.onSurface.withValues(alpha: .05),
        colors.surface,
      ),
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        key: const ValueKey('audiobook-free-library'),
        leading: Icon(CupertinoIcons.book, color: colors.primary, size: 22),
        title: const Text('免费听书库'),
        subtitle: const Text('按分类、频道和连载状态找书'),
        trailing: const Icon(CupertinoIcons.chevron_right, size: 15),
        onTap: onTap,
      ),
    );
  }
}

class _BookResumeCard extends StatelessWidget {
  const _BookResumeCard({
    required this.entry,
    required this.busy,
    required this.onResume,
  });

  final BookResume entry;
  final bool busy;
  final ValueChanged<BookResume> onResume;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final duration = entry.track.duration;
    final progress = duration > Duration.zero
        ? (entry.position.inMilliseconds / duration.inMilliseconds).clamp(
            0.0,
            1.0,
          )
        : null;
    final time = _bookTime(entry.position);
    return DecoratedBox(
      key: const ValueKey('audiobook-resume-card'),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        gradient: LinearGradient(
          colors: [
            Color.alphaBlend(const Color(0x267B4BA1), colors.surface),
            Color.alphaBlend(const Color(0x14AA6196), colors.surface),
          ],
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            _BookCover(album: entry.album, size: 70),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entry.album.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: MusicTypography.titleWeight,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    entry.track.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall,
                  ),
                  if (progress != null) ...[
                    const SizedBox(height: 8),
                    LinearProgressIndicator(
                      value: progress,
                      color: colors.primary,
                      backgroundColor: colors.onSurface.withValues(alpha: .11),
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ],
                  const SizedBox(height: 5),
                  Text(
                    duration > Duration.zero
                        ? '已听 $time / ${_bookTime(duration)}'
                        : '已听 $time',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 9),
            BetaGlassButton(
              label: '继续收听${entry.album.name}',
              width: 46,
              height: 46,
              castShadow: false,
              loading: busy,
              onPressed: busy ? null : () => onResume(entry),
              child: const Icon(CupertinoIcons.play_fill, size: 17),
            ),
          ],
        ),
      ),
    );
  }
}

class _BookCategoryButton extends StatelessWidget {
  const _BookCategoryButton({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      selected: selected,
      child: Material(
        color: selected
            ? colors.primary.withValues(alpha: .10)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(26),
        child: InkWell(
          borderRadius: BorderRadius.circular(26),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (selected) ...[
                  Icon(
                    CupertinoIcons.check_mark,
                    size: 13,
                    color: colors.primary,
                  ),
                  const SizedBox(width: 5),
                ],
                Text(
                  label,
                  style: TextStyle(
                    color: selected ? colors.primary : colors.onSurface,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// IDs match the category URLs of the public Kugou audiobook charts. Other
// categories come from the tagged catalogue so their order can evolve.
const _homeGenres = [
  (
    category: BookCategory('906', '有声小说'),
    icon: CupertinoIcons.book,
    accent: CupertinoColors.systemPurple,
  ),
  (
    category: BookCategory('932', '相声评书'),
    icon: CupertinoIcons.mic,
    accent: CupertinoColors.systemOrange,
  ),
  (
    category: BookCategory('931', '儿童天地'),
    icon: CupertinoIcons.smiley,
    accent: CupertinoColors.systemYellow,
  ),
  (
    category: BookCategory('933', '人文'),
    icon: Icons.account_balance_outlined,
    accent: CupertinoColors.systemTeal,
  ),
  (
    category: BookCategory('1070', '助眠解压'),
    icon: CupertinoIcons.moon_zzz,
    accent: CupertinoColors.systemIndigo,
  ),
];

class _HomeBookGenreShortcuts extends StatelessWidget {
  const _HomeBookGenreShortcuts({required this.onOpen, required this.onMore});

  final ValueChanged<BookCategory> onOpen;
  final VoidCallback onMore;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(22, 0, 22, 22),
    child: LayoutBuilder(
      builder: (context, bounds) {
        final minTileWidth = MediaQuery.textScalerOf(context).scale(138);
        final count = ((bounds.maxWidth + 8) / (minTileWidth + 8))
            .floor()
            .clamp(1, 6);
        final width = (bounds.maxWidth - (count - 1) * 8) / count;
        Widget tile(
          String title,
          IconData icon,
          VoidCallback open, {
          Color? accent,
        }) => SizedBox(
          width: width,
          child: FilledButton.tonalIcon(
            onPressed: open,
            icon: Icon(icon, size: 19, color: accent),
            label: Text(title),
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
              minimumSize: const Size(0, 46),
              backgroundColor: Theme.of(context).colorScheme.surfaceContainer,
              foregroundColor: Theme.of(context).colorScheme.onSurface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          ),
        );

        return Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final genre in _homeGenres)
              tile(
                genre.category.name,
                genre.icon,
                () => onOpen(genre.category),
                accent: genre.accent.resolveFrom(context),
              ),
            tile('更多分类', CupertinoIcons.square_grid_2x2, onMore),
          ],
        );
      },
    ),
  );
}

class _BookCategoryDirectory extends ConsumerWidget {
  const _BookCategoryDirectory();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = ref.watch(bookCategoriesProvider);
    final categories = {
      for (final genre in _homeGenres) genre.category.id: genre.category,
      if (!value.isReloading)
        for (final category in value.value ?? const <BookCategory>[])
          category.id: category,
    };
    return PlatformPageFrame(
      title: '听书分类',
      child: ListView(
        padding: EdgeInsets.fromLTRB(
          22,
          12,
          22,
          BetaContentInsets.musicBottomOf(context, 36),
        ),
        children: [
          for (final category in categories.values)
            ListTile(
              title: Text(category.name),
              trailing: const Icon(CupertinoIcons.chevron_right, size: 15),
              onTap: () => Navigator.of(context).push(
                mestingCupertinoRoute<void>(
                  AudiobooksPage(initialCategory: category),
                ),
              ),
            ),
          if (value.isLoading)
            const Center(child: BetaActivityIndicator())
          else if (value.hasError)
            TextButton(
              onPressed: () => ref.invalidate(bookCategoriesProvider),
              child: const Text('重新加载其他分类'),
            ),
        ],
      ),
    );
  }
}

class _HomeBookCategoryShelf extends ConsumerWidget {
  const _HomeBookCategoryShelf({
    required this.category,
    required this.onSelect,
    required this.onOpen,
    required this.onOpenCategory,
  });

  final BookCategory category;
  final ValueChanged<BookCategory> onSelect;
  final ValueChanged<BookAlbum> onOpen;
  final VoidCallback onOpenCategory;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = bookCategoryShelfProvider(category.id);
    return _BookShelf(
      key: ValueKey(category.id),
      albums: ref.watch(provider),
      onRetry: () => ref.invalidate(provider),
      onOpen: onOpen,
      emptyLabel: '此分类暂无书目',
      heading: Row(
        children: [
          Expanded(
            child: Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const PlatformSectionTitle('分类精选'),
                for (final genre in _homeGenres)
                  _BookCategoryButton(
                    label: genre.category.name,
                    selected: genre.category.id == category.id,
                    onTap: () => onSelect(genre.category),
                  ),
              ],
            ),
          ),
          TextButton(onPressed: onOpenCategory, child: const Text('查看全部')),
        ],
      ),
    );
  }
}

class _RecommendationShelf extends ConsumerWidget {
  const _RecommendationShelf({
    required this.section,
    required this.onOpen,
    this.showTitle = true,
    this.title,
    super.key,
  });
  final BookRecommendation section;
  final bool showTitle;
  final String? title;
  final ValueChanged<BookAlbum> onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) => _BookShelf(
    albums: ref.watch(bookRecommendationsProvider(section)),
    onRetry: () => ref.invalidate(bookRecommendationsProvider(section)),
    onOpen: onOpen,
    heading: showTitle ? PlatformSectionTitle(title ?? section.title) : null,
  );
}

class _BookShelf extends StatelessWidget {
  const _BookShelf({
    required this.albums,
    required this.onOpen,
    required this.onRetry,
    this.heading,
    this.emptyLabel = '暂无推荐',
    super.key,
  });

  final AsyncValue<List<BookAlbum>> albums;
  final ValueChanged<BookAlbum> onOpen;
  final VoidCallback onRetry;
  final Widget? heading;
  final String emptyLabel;

  @override
  Widget build(BuildContext context) {
    final available = MediaQuery.sizeOf(context).width - 44;
    final columns = available < 300
        ? 2
        : available < 590
        ? 3
        : 4;
    final cover = ((available - (columns - 1) * 10) / columns).clamp(
      94.0,
      154.0,
    );
    // Two title lines and the author stay legible at large font sizes.
    final height = cover + 16 + MediaQuery.textScalerOf(context).scale(62);
    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 3, 22, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ?heading,
          albums.when(
            skipLoadingOnReload: false,
            loading: () => const SizedBox(
              height: 112,
              child: Center(child: BetaActivityIndicator()),
            ),
            error: (error, _) =>
                _BookMessage(_bookError(error), retry: onRetry),
            data: (items) => items.isEmpty
                ? Text(emptyLabel)
                : SizedBox(
                    height: height,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: items.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 10),
                      itemBuilder: (context, index) {
                        final album = items[index];
                        return Semantics(
                          button: true,
                          label: '打开${album.name}',
                          child: InkWell(
                            borderRadius: BorderRadius.circular(14),
                            onTap: () => onOpen(album),
                            child: SizedBox(
                              width: cover,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  _BookCover(album: album, size: cover),
                                  const SizedBox(height: 8),
                                  Text(
                                    album.name,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  if (album.author.isNotEmpty)
                                    Text(
                                      album.author,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: Theme.of(
                                        context,
                                      ).textTheme.bodySmall,
                                    ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class AudiobookAlbumPage extends ConsumerStatefulWidget {
  const AudiobookAlbumPage({required this.album, super.key});
  final BookAlbum album;
  @override
  ConsumerState<AudiobookAlbumPage> createState() => _AudiobookAlbumPageState();
}

class _AudiobookAlbumPageState extends ConsumerState<AudiobookAlbumPage> {
  final _scroll = ScrollController();
  Completer<void> _abort = Completer<void>();
  AudiobookRepository? _repository;
  late BookAlbum _album = widget.album;
  List<BookChapter> _chapters = const [];
  final Map<String, int> _chapterPages = {};
  bool _loading = true,
      _loadingMore = false,
      _hasMore = false,
      _playing = false,
      _expanded = false;
  int _page = 0, _generation = 0;
  String? _error, _detailError;
  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_scroll.position.extentAfter < 350 &&
          _hasMore &&
          !_loading &&
          !_loadingMore &&
          _error == null) {
        unawaited(_load(reset: false));
      }
    });
  }

  @override
  void dispose() {
    if (!_abort.isCompleted) _abort.complete();
    _generation++;
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load({bool reset = true}) async {
    final repo = _repository;
    if (repo == null || !reset && (_loading || _loadingMore || !_hasMore)) {
      return;
    }
    if (reset) {
      _generation++;
      if (!_abort.isCompleted) _abort.complete();
      _abort = Completer<void>();
    }
    final generation = _generation, page = reset ? 1 : _page + 1;
    setState(() {
      _error = null;
      if (reset) {
        _loading = true;
      } else {
        _loadingMore = true;
      }
    });
    if (reset) {
      unawaited(() async {
        try {
          final detail = await repo.detail(
            widget.album,
            abortTrigger: _abort.future,
          );
          if (mounted && generation == _generation) {
            setState(() {
              _album = detail;
              _detailError = null;
            });
          }
        } catch (_) {
          if (mounted && generation == _generation) {
            setState(() => _detailError = '简介暂未加载');
          }
        }
      }());
    }
    try {
      final result = await repo.chapters(
        _album,
        page: page,
        abortTrigger: _abort.future,
      );
      if (!mounted || generation != _generation) return;
      final ids = <String>{};
      setState(() {
        if (reset) _chapterPages.clear();
        for (final chapter in result.items) {
          _chapterPages[chapter.track.id] = page;
        }
        _chapters = [
          if (!reset) ..._chapters,
          ...result.items,
        ].where((c) => ids.add(c.track.id)).toList();
        _hasMore = result.hasMore;
        _page = page;
      });
    } catch (error) {
      if (mounted && generation == _generation) {
        setState(() => _error = _bookError(error));
      }
    } finally {
      if (mounted && generation == _generation) {
        setState(() {
          _loading = false;
          _loadingMore = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final repository = ref.watch(audiobookRepositoryProvider);
    ref.watch(audiobookProgressBindingProvider);
    final store = ref.watch(audiobookResumeStoreProvider);
    if (_repository != repository) {
      _generation++;
      if (!_abort.isCompleted) {
        _abort.complete();
      }
      _abort = Completer<void>();
      _chapters = const [];
      _chapterPages.clear();
      _loading = true;
      _repository = repository;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && repository == _repository) unawaited(_load());
      });
    }
    final playingId = ref.watch(
      currentMediaItemProvider.select((s) => s.value?.id),
    );
    return PlatformPageFrame(
      title: '听书专辑',
      actions: [
        BetaGlassButton(
          label: '刷新章节',
          width: 48,
          height: 48,
          onPressed: _loading ? null : _load,
          child: const Icon(CupertinoIcons.arrow_clockwise, size: 21),
        ),
      ],
      child: CustomScrollView(
        controller: _scroll,
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(22, 22, 22, 20),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _BookCover(
                        album: _album,
                        size: MediaQuery.sizeOf(context).width < 350 ? 90 : 112,
                      ),
                      const SizedBox(width: 18),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _album.name,
                              style: Theme.of(context).textTheme.titleLarge
                                  ?.copyWith(
                                    fontWeight: MusicTypography.titleWeight,
                                    height: 1.3,
                                  ),
                            ),
                            const SizedBox(height: 10),
                            Text(_album.author),
                            if (_album.chapterCount > 0)
                              Padding(
                                padding: const EdgeInsets.only(top: 8),
                                child: Text(
                                  '${_album.chapterCount} 个章节',
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  if (_album.intro.isNotEmpty) ...[
                    const SizedBox(height: 22),
                    Text(
                      _album.intro,
                      maxLines: _expanded ? null : 4,
                      overflow: _expanded ? null : TextOverflow.ellipsis,
                      style: Theme.of(
                        context,
                      ).textTheme.bodyMedium?.copyWith(height: 1.7),
                    ),
                    TextButton(
                      onPressed: () => setState(() => _expanded = !_expanded),
                      child: Text(_expanded ? '收起简介' : '展开简介'),
                    ),
                  ],
                  if (_detailError != null)
                    TextButton(onPressed: _load, child: const Text('重新加载简介')),
                  const SizedBox(height: 22),
                  Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    children: [
                      BetaGlassButton(
                        blue: true,
                        loading: _playing,
                        onPressed:
                            _playing || _chapters.every((c) => !c.canPlay)
                            ? null
                            : () => _play(0),
                        child: const Text('从头播放'),
                      ),
                      ListenableBuilder(
                        listenable: store,
                        builder: (context, _) {
                          final resume = store.forAlbum(_album.id);
                          if (resume == null) return const SizedBox.shrink();
                          return BetaGlassButton(
                            onPressed: _playing ? null : () => _resume(resume),
                            child: const Text('继续收听'),
                          );
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 26),
                  Row(
                    children: [
                      const Expanded(child: PlatformSectionTitle('章节')),
                      TextButton(
                        onPressed: () => openPlatformAudiobookComments(
                          context,
                          ref,
                          id: _album.id,
                          name: _album.name,
                        ),
                        child: const Text('听书评论'),
                      ),
                    ],
                  ),
                  if (_loading)
                    const Center(
                      child: Padding(
                        padding: EdgeInsets.all(28),
                        child: BetaActivityIndicator(),
                      ),
                    ),
                  if (!_loading && _chapters.isEmpty && _error == null)
                    const _BookMessage('平台暂未返回章节，请稍后重试。'),
                ],
              ),
            ),
          ),
          if (!_loading)
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              sliver: SliverList.builder(
                itemCount: _chapters.length,
                itemBuilder: (context, index) {
                  final chapter = _chapters[index],
                      selected = chapter.track.id == playingId;
                  return ListTile(
                    key: ValueKey(chapter.track.id),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 7,
                    ),
                    leading: SizedBox(
                      width: 32,
                      child: Center(
                        child: selected
                            ? Icon(
                                CupertinoIcons.speaker_2_fill,
                                size: 20,
                                color: Theme.of(context).colorScheme.primary,
                              )
                            : Text(
                                '${index + 1}',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                      ),
                    ),
                    title: Text(
                      chapter.track.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontWeight: MusicTypography.titleWeight,
                        color: selected
                            ? Theme.of(context).colorScheme.primary
                            : null,
                      ),
                    ),
                    subtitle: Text(
                      chapter.canPlay
                          ? _bookTime(chapter.duration)
                          : '需要相应购买或会员权限',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    trailing: chapter.canPlay
                        ? const Icon(CupertinoIcons.play_circle, size: 26)
                        : const Icon(CupertinoIcons.lock, size: 19),
                    onTap: !chapter.canPlay || _playing
                        ? null
                        : () => _play(index),
                  );
                },
              ),
            ),
          SliverPadding(
            padding: BetaContentInsets.musicPaddingOf(
              context,
              EdgeInsets.fromLTRB(22, 20, 22, 160),
            ),
            sliver: SliverToBoxAdapter(
              child: Column(
                children: [
                  if (_error != null)
                    _BookMessage(
                      _error!,
                      retry: () => _load(reset: _chapters.isEmpty),
                    ),
                  if (_loadingMore) const BetaActivityIndicator(),
                  if (!_loading && !_loadingMore && _hasMore && _error == null)
                    TextButton(
                      onPressed: () => _load(reset: false),
                      child: const Text('加载后续章节'),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _play(int index) async {
    final chosen = _chapters.skip(index).where((c) => c.canPlay).toList();
    if (chosen.isEmpty) return;
    setState(() => _playing = true);
    try {
      final played = await playBetaSelection(
        context,
        ref,
        chosen.first.track,
        playAll: chosen.map((c) => c.track).toList(),
      );
      if (played && mounted) {
        ref
            .read(audiobookProgressBindingProvider)
            .begin(
              _album,
              _chapters,
              firstPage: 1,
              nextPage: _page + 1,
              hasMore: _hasMore,
              chapterPages: _chapterPages,
            );
      }
    } finally {
      if (mounted) setState(() => _playing = false);
    }
  }

  Future<void> _resume(BookResume entry) async {
    setState(() => _playing = true);
    try {
      await resumeAudiobook(context, ref, entry);
    } catch (error) {
      if (mounted) showPlatformFailure(context, error);
    } finally {
      if (mounted) setState(() => _playing = false);
    }
  }
}

Future<void> resumeAudiobook(
  BuildContext context,
  WidgetRef ref,
  BookResume resume,
) async {
  final repository = ref.read(audiobookRepositoryProvider);
  var page = await repository.chapters(resume.album, page: resume.chapterPage);
  if (!context.mounted) return;
  var index = page.items.indexWhere((c) => c.track.id == resume.track.id);
  if (index < 0) throw const MusicPlatformException('原章节已变更，请从专辑重新选择章节');
  var position = resume.position;
  if (resume.track.duration > Duration.zero &&
      position >= resume.track.duration - const Duration(seconds: 2)) {
    index++;
    position = Duration.zero;
    if (index >= page.items.length && page.hasMore) {
      page = await repository.chapters(resume.album, page: page.page + 1);
      index = 0;
    }
  }
  final chosen = page.items.skip(index).where((c) => c.canPlay).toList();
  if (chosen.isEmpty) throw const MusicPlatformException('这本书已听完，或后续章节暂不可播放');
  if (!context.mounted) return;
  final played = await playBetaSelection(
    context,
    ref,
    chosen.first.track,
    playAll: chosen.map((c) => c.track).toList(),
  );
  if (!played || !context.mounted) return;
  if (position > Duration.zero) {
    await ref.read(audioHandlerProvider).seek(position);
  }
  ref
      .read(audiobookProgressBindingProvider)
      .begin(
        resume.album,
        page.items,
        firstPage: page.page,
        nextPage: page.page + 1,
        hasMore: page.hasMore,
      );
}

class _BookCover extends StatelessWidget {
  const _BookCover({required this.album, this.size});
  final BookAlbum album;
  final double? size;
  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(14),
    child: album.cover.isEmpty
        ? Container(
            width: size,
            height: size,
            color: Theme.of(context).colorScheme.surfaceContainerHigh,
            alignment: Alignment.center,
            child: Icon(
              CupertinoIcons.book_fill,
              color: Theme.of(context).colorScheme.primary,
              size: size == null ? 38 : size! * .38,
            ),
          )
        : ArtworkImage(
            uri: album.cover,
            width: size,
            height: size,
            decodeWidth: 360,
            persistentNetworkCacheKey: 'kugou-book-${album.id}',
            retryOnNetworkError: true,
          ),
  );
}

class _BookMessage extends StatelessWidget {
  const _BookMessage(this.message, {this.retry});
  final String message;
  final VoidCallback? retry;
  @override
  Widget build(BuildContext context) => PlatformPanel(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(message),
        if (retry != null) ...[
          const SizedBox(height: 12),
          TextButton(onPressed: retry, child: const Text('重试')),
        ],
      ],
    ),
  );
}

String _bookError(Object error) =>
    error is MusicPlatformException ? error.message : '听书内容暂未加载，请重试';
String _bookTime(Duration duration) {
  final seconds = duration.inSeconds.clamp(0, 864000);
  return seconds >= 3600
      ? '${seconds ~/ 3600}:${(seconds ~/ 60 % 60).toString().padLeft(2, '0')}:${(seconds % 60).toString().padLeft(2, '0')}'
      : '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
}
