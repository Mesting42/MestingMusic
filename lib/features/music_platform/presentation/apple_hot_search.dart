import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import '../../../core/platform/windows_desktop.dart';
import '../data/platform_recommendations.dart';
import '../../themes/music_typography.dart';

/// Ranked keywords remain search actions. A compact editorial grid provides
/// scanable ranks without turning words into fabricated playable songs.
class AppleHotSearchBoards extends StatefulWidget {
  const AppleHotSearchBoards({
    required this.boards,
    required this.onSearch,
    this.header,
    super.key,
  });
  final List<PlatformHotSearchBoard> boards;
  final ValueChanged<String> onSearch;
  final Widget Function(Widget? pagination)? header;
  @override
  State<AppleHotSearchBoards> createState() => _AppleHotSearchBoardsState();
}

class _AppleHotSearchBoardsState extends State<AppleHotSearchBoards> {
  int _board = 0, _page = 0;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final index = _board.clamp(0, widget.boards.length - 1);
    final words = widget.boards[index].keywords;
    final pages = (words.length / 10).ceil();
    final page = pages == 0 ? 0 : _page.clamp(0, pages - 1);
    final header = widget.header;
    void nextPage() => setState(() => _page = (page + 1) % pages);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (header != null)
          header(
            pages > 1
                ? TextButton(onPressed: nextPage, child: const Text('换一页'))
                : null,
          ),
        if (widget.boards.length > 1)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (var i = 0; i < widget.boards.length; i++)
                  Padding(
                    padding: const EdgeInsets.only(right: 7, bottom: 12),
                    child: Semantics(
                      selected: index == i,
                      child: CupertinoButton(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 9,
                        ),
                        minimumSize: const Size(44, 44),
                        color: index == i
                            ? theme.colorScheme.surfaceContainerHigh
                            : theme.colorScheme.surfaceContainerLow,
                        borderRadius: BorderRadius.circular(12),
                        onPressed: () => setState(() {
                          _board = i;
                          _page = 0;
                        }),
                        child: Text(
                          widget.boards[i].name,
                          style: TextStyle(
                            fontSize: MusicTypography.subheadlineSize,
                            fontWeight: MusicTypography.bodyWeight,
                            color: index == i
                                ? theme.colorScheme.primary
                                : theme.colorScheme.onSurface,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        LayoutBuilder(
          builder: (context, bounds) {
            final columns = switch (bounds.maxWidth) {
              >= 940 when isWindowsDesktop => 5,
              >= 540 when isWindowsDesktop => 3,
              >= 650 => 3,
              _ => 2,
            };
            final width = bounds.maxWidth / columns;
            return Wrap(
              children: [
                for (
                  var i = page * 10;
                  i < words.length && i < (page + 1) * 10;
                  i++
                )
                  SizedBox(
                    width: width,
                    child: Semantics(
                      label: '第${i + 1}名，${words[i]}，搜索',
                      button: true,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(10),
                        onTap: () => widget.onSearch(words[i]),
                        child: Container(
                          constraints: BoxConstraints(
                            minHeight: isWindowsDesktop ? 36 : 58,
                          ),
                          padding: EdgeInsets.fromLTRB(
                            0,
                            isWindowsDesktop ? 6 : 12,
                            12,
                            isWindowsDesktop ? 6 : 12,
                          ),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 30,
                                child: Text(
                                  '${i + 1}',
                                  style: TextStyle(
                                    fontSize: MusicTypography.bodySize,
                                    fontWeight: MusicTypography.titleWeight,
                                    color: i < 3
                                        ? theme.colorScheme.primary
                                        : theme.colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ),
                              Expanded(
                                child: Text(
                                  words[i],
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: MusicTypography.subheadlineSize,
                                    height: 1.3,
                                    fontWeight: MusicTypography.bodyWeight,
                                    color: theme.colorScheme.onSurface,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
        if (pages > 1 && header == null)
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: nextPage,
              icon: const Icon(CupertinoIcons.arrow_2_circlepath, size: 16),
              label: Text('换一页 · ${page + 1}/$pages'),
            ),
          ),
      ],
    );
  }
}
