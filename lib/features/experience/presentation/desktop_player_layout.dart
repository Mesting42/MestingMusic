import 'dart:math' as math;

import 'package:flutter/material.dart';

/// The toolbar owns the window edges. The cover, metadata and transport share
/// a single left column while the remaining space belongs to lyrics or queue.
class DesktopPlayerLayout extends StatelessWidget {
  static const detailRightInset = 19.0;
  static const detailBottomInset = 18.0;

  const DesktopPlayerLayout({
    required this.toolbar,
    required this.artwork,
    required this.metadata,
    required this.seekBar,
    required this.transport,
    required this.detail,
    required this.detailSwitch,
    required this.showCompactDetail,
    this.queueSelected = false,
    this.commentsSelected = false,
    this.roomHeader,
    this.quality,
    super.key,
  });

  static const splitWidth = 760.0;
  final Widget toolbar,
      artwork,
      metadata,
      seekBar,
      transport,
      detail,
      detailSwitch;
  final bool showCompactDetail;
  final bool queueSelected, commentsSelected;

  String get _detailId => queueSelected
      ? 'queue'
      : commentsSelected
      ? 'comments'
      : 'lyrics';
  final Widget? roomHeader, quality;

  Widget _playback({bool wide = false}) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (quality case final selector?) ...[
        Center(child: selector),
        SizedBox(height: wide ? 8 : 4),
      ],
      seekBar,
      SizedBox(height: wide ? 18 : 12),
      transport,
    ],
  );

  Widget _player({bool wide = false, double bottomClearance = 0}) => Padding(
    padding: EdgeInsets.only(bottom: bottomClearance),
    child: LayoutBuilder(
      builder: (context, area) {
        final availableHeight = area.maxHeight;
        final width = math.min(
          area.maxWidth,
          math.max(280.0, availableHeight * .83),
        );
        final short = availableHeight < 340;
        // Match the idle column's height when a room joins. Flex gives the
        // cover the space remaining after the real text and controls lay out.
        final columnHeight = math.min(availableHeight, width + 220);
        return Align(
          // Keep the cover and transport together and distribute unused height
          // around them. The toolbar and the lyrics column own their own insets.
          alignment: wide ? const Alignment(0, .24) : Alignment.topCenter,
          child: SizedBox(
            width: width,
            height: columnHeight,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, coverBounds) {
                      final headerHeight = roomHeader == null ? 0.0 : 48.0;
                      final dimension = math.min(
                        coverBounds.maxWidth,
                        math.max(0.0, coverBounds.maxHeight - headerHeight),
                      );
                      return Align(
                        alignment: Alignment.bottomCenter,
                        child: SizedBox(
                          width: dimension,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (roomHeader case final header?)
                                SizedBox(height: headerHeight, child: header),
                              SizedBox.square(
                                key: const ValueKey('desktop-player-cover'),
                                dimension: dimension,
                                child: artwork,
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
                SizedBox(height: short ? 8 : 18),
                metadata,
                SizedBox(height: short ? 6 : (wide ? 16 : 10)),
                _playback(wide: wide && !short),
              ],
            ),
          ),
        );
      },
    ),
  );

  /// Keep outgoing content available for the reverse slide without allowing
  /// it to receive clicks or expose duplicate controls to accessibility.
  Widget _switchDetail(
    BuildContext context,
    Widget visible, {
    required Object id,
  }) {
    if (MediaQuery.disableAnimationsOf(context)) return visible;
    return ClipRect(
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 245),
        reverseDuration: const Duration(milliseconds: 175),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        layoutBuilder: (current, previous) => Stack(
          fit: StackFit.expand,
          children: [
            for (final child in previous)
              IgnorePointer(
                child: ExcludeFocus(child: ExcludeSemantics(child: child)),
              ),
            ?current,
          ],
        ),
        transitionBuilder: (child, progress) => FadeTransition(
          opacity: progress,
          child: child.key == const ValueKey('queue')
              ? SlideTransition(
                  position: progress.drive(
                    Tween(begin: const Offset(.10, 0), end: Offset.zero),
                  ),
                  child: child,
                )
              : child,
        ),
        child: KeyedSubtree(key: ValueKey(id), child: visible),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ScrollConfiguration(
    behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
    child: LayoutBuilder(
      builder: (context, window) {
        final wide = window.maxWidth >= splitWidth;
        final compactDetail = !wide && showCompactDetail;
        return Padding(
          padding: const EdgeInsets.fromLTRB(
            19,
            12,
            detailRightInset,
            detailBottomInset,
          ),
          child: Column(
            children: [
              toolbar,
              SizedBox(
                height: wide ? (window.maxHeight * .045).clamp(14.0, 48.0) : 10,
              ),
              Expanded(
                child: wide
                    ? Stack(
                        fit: StackFit.expand,
                        children: [
                          Padding(
                            padding: EdgeInsets.fromLTRB(
                              window.maxWidth * .068,
                              0,
                              window.maxWidth * .048,
                              0,
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Expanded(
                                  flex: 44,
                                  // Leave room for the bottom panel switch
                                  // when both columns are in a short window.
                                  child: _player(
                                    wide: true,
                                    bottomClearance: window.maxHeight < 480
                                        ? 28
                                        : 0,
                                  ),
                                ),
                                SizedBox(
                                  width: (window.maxWidth * .061).clamp(
                                    30.0,
                                    132.0,
                                  ),
                                ),
                                Expanded(
                                  flex: 56,
                                  child: Padding(
                                    padding: const EdgeInsets.only(bottom: 50),
                                    child: _switchDetail(
                                      context,
                                      detail,
                                      id: _detailId,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Align(
                            alignment: Alignment.bottomRight,
                            child: detailSwitch,
                          ),
                        ],
                      )
                    : _switchDetail(
                        context,
                        compactDetail ? detail : _player(),
                        id: compactDetail ? _detailId : 'player',
                      ),
              ),
              if (compactDetail)
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 448),
                  child: _playback(),
                ),
              if (!wide)
                Align(alignment: Alignment.centerRight, child: detailSwitch),
            ],
          ),
        );
      },
    ),
  );
}
