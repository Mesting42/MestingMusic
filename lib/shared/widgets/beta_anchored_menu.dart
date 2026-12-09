import '../../core/platform/distribution_channel.dart';
import 'beta_glass_controls.dart';
import 'beta_glass_popover.dart';
import 'package:flutter/material.dart';
import '../../core/platform/windows_desktop.dart';
import '../../features/themes/music_typography.dart';

/// Keep the platform selector's three-row travel even when another selector
/// has a longer list. Extra items scroll inside the glass after it lands.
double betaPlatformSelectorHeight(BuildContext context, {int extraRows = 0}) =>
    (3 + extraRows) *
    (56 + (MediaQuery.textScalerOf(context).scale(16) - 16).clamp(0, 32));

Future<T?> showBetaPlatformSelector<T>({
  required BuildContext trigger,
  required String label,
  required WidgetBuilder builder,
  double? width,
  BetaMenuPlacement placement = BetaMenuPlacement.below,
  bool centerHorizontally = false,
  int extraRows = 0,
  bool fillAvailableHeight = false,
  double? maxHeight,
  bool blurInShader = false,
}) => showBetaAnchoredGlassMenu<T>(
  trigger: trigger,
  label: label,
  maxHeight:
      maxHeight ??
      (fillAvailableHeight
          ? double.infinity
          : betaPlatformSelectorHeight(trigger, extraRows: extraRows)),
  width: width,
  placement: placement,
  centerHorizontally: centerHorizontally,
  reopenDuringClose: true,
  boundMotionToContent: true,
  blurInShader: blurInShader,
  builder: builder,
);

/// Opens the same measured, downward liquid-glass menu used by playback
/// settings. Keeping the anchor calculation here prevents feature pages from
/// drifting into slightly different morph, scroll, or dismissal behaviour.
Future<T?> showBetaAnchoredGlassMenu<T>({
  required BuildContext trigger,
  required String label,
  required WidgetBuilder builder,
  double? width,
  double maxHeight = double.infinity,
  BetaMenuPlacement placement = BetaMenuPlacement.below,
  bool centerHorizontally = false,
  bool reopenDuringClose = false,
  bool boundMotionToContent = false,
  bool blurInShader = false,
  bool matchTriggerWidth = false,
}) async {
  final renderObject = trigger.findRenderObject();
  if (renderObject is! RenderBox ||
      !renderObject.attached ||
      !renderObject.hasSize) {
    return null;
  }

  var anchor = renderObject.localToGlobal(Offset.zero) & renderObject.size;
  double menuWidth() => matchTriggerWidth
      ? anchor.width
      : (width ?? anchor.width).clamp(1.0, 360.0);
  BetaMenuLayout measure() => BetaMenuLayout(
    anchor: anchor,
    media: MediaQuery.of(trigger),
    width: menuWidth(),
    placement: BetaMenuPlacement.below,
    coverAnchor: true,
  );
  var layout = measure();
  if (placement == BetaMenuPlacement.below &&
      layout.availableBelow < 112 &&
      Scrollable.maybeOf(trigger) != null) {
    await Scrollable.ensureVisible(trigger, alignment: .22);
    if (!trigger.mounted) return null;
    await WidgetsBinding.instance.endOfFrame;
    if (!trigger.mounted) return null;
    final refreshed = trigger.findRenderObject();
    if (refreshed is! RenderBox || !refreshed.attached || !refreshed.hasSize) {
      return null;
    }
    anchor = refreshed.localToGlobal(Offset.zero) & refreshed.size;
    layout = measure();
  }
  if (!trigger.mounted || ModalRoute.isCurrentOf(trigger) == false) {
    return null;
  }
  if (!matchTriggerWidth &&
      placement == BetaMenuPlacement.below &&
      layout.availableBelow <= 0) {
    return null;
  }
  return showBetaGlassPopover<T>(
    context: trigger,
    anchor: anchor,
    width: menuWidth(),
    maxHeight: maxHeight,
    placement: matchTriggerWidth && layout.availableBelow < 64
        ? BetaMenuPlacement.automatic
        : placement,
    centerHorizontally: centerHorizontally,
    reopenDuringClose: reopenDuringClose,
    boundMotionToContent: boundMotionToContent || matchTriggerWidth,
    blurInShader: blurInShader,
    // Width-matched fields borrow their lens just like comment filters.
    // The platform and quality selectors and the centered status menu use
    // the same source lens, spring, and route dismissal.
    motion: BetaMenuMotion.standard,
    label: label,
    builder: builder,
  );
}

/// Common compact filter used by comments and the free audiobook library.
class BetaAnchoredMenu<T> extends StatefulWidget {
  const BetaAnchoredMenu({
    required this.tooltip,
    required this.value,
    required this.values,
    required this.label,
    required this.onSelected,
    this.minimumWidth = 90,
    this.matchTriggerWidth = false,
    this.itemLabel,
    this.isSelected,
    this.sectionBreakBefore,
    this.menuWidth,
    this.triggerIcon,
    super.key,
  });
  final String tooltip;
  final T value;
  final List<T> values;
  final String Function(T) label;
  final ValueChanged<T> onSelected;

  /// Combined menus can keep one trigger label and mark both active sections.
  final double minimumWidth;
  final bool matchTriggerWidth;
  final String Function(T)? itemLabel;
  final bool Function(T)? isSelected, sectionBreakBefore;
  final double? menuWidth;

  /// An icon trigger retains the caller's toolbar geometry while using this
  /// same glass menu and selection animation.
  final IconData? triggerIcon;

  @override
  State<BetaAnchoredMenu<T>> createState() => _BetaAnchoredMenuState<T>();
}

class _BetaAnchoredMenuState<T> extends State<BetaAnchoredMenu<T>> {
  final _anchor = GlobalKey();

  // All compact filters share the same 90 dp menu at default text size.
  double _width(BuildContext context) =>
      (widget.menuWidth ?? widget.minimumWidth) +
      (MediaQuery.textScalerOf(context).scale(14) - 14).clamp(0, 22) * 4;

  String _itemLabel(T value) => (widget.itemLabel ?? widget.label)(value);
  bool _isSelected(T value) =>
      widget.isSelected?.call(value) ?? value == widget.value;

  Future<void> _open() async {
    final box = _anchor.currentContext!.findRenderObject()! as RenderBox;
    if (isWindowsDesktop || DistributionChannel.isBeta) {
      final selected = await showBetaGlassPopover<T>(
        context: context,
        // Filter menus do not edit text. Taking route focus and restoring it
        // reopens an IME that Android Back hid while its editor stayed focused.
        requestFocus: false,
        anchor: box.localToGlobal(Offset.zero) & box.size,
        width: widget.matchTriggerWidth
            ? box.size.width
            : _width(context).clamp(box.size.width, double.infinity),
        boundMotionToContent: true,
        builder: (menu) => SingleChildScrollView(
          primary: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final value in widget.values) ...[
                if (widget.sectionBreakBefore?.call(value) ?? false)
                  const Divider(height: 1, indent: 9, endIndent: 9),
                Semantics(
                  button: true,
                  selected: _isSelected(value),
                  child: InkWell(
                    onTap: () => Navigator.pop(menu, value),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 46),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 7,
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                _itemLabel(value),
                                style: const TextStyle(fontSize: 13),
                              ),
                            ),
                            if (_isSelected(value)) ...[
                              const SizedBox(width: 3),
                              const Icon(Icons.check_rounded, size: 16),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      );
      if (mounted && selected != null) widget.onSelected(selected);
      return;
    }
    final overlay =
        Navigator.of(
              context,
              rootNavigator: true,
            ).overlay!.context.findRenderObject()!
            as RenderBox;
    final origin = box.localToGlobal(Offset.zero, ancestor: overlay);
    final selected = await showMenu<T>(
      context: context,
      requestFocus: false,
      useRootNavigator: true,
      constraints: BoxConstraints.tightFor(width: _width(context)),
      position: RelativeRect.fromRect(
        Rect.fromLTWH(
          origin.dx,
          origin.dy + box.size.height + 6,
          box.size.width,
          0,
        ),
        Offset.zero & overlay.size,
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      menuPadding: const EdgeInsets.symmetric(vertical: 6),
      items: [
        for (final value in widget.values) ...[
          if (widget.sectionBreakBefore?.call(value) ?? false)
            const PopupMenuDivider(),
          PopupMenuItem<T>(
            value: value,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                if (widget.value == value) ...[
                  const Icon(Icons.check_rounded, size: 16),
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: Text(
                    _itemLabel(value),
                    maxLines: 1,
                    style: const TextStyle(
                      fontSize: MusicTypography.subheadlineSize,
                      fontWeight: MusicTypography.bodyWeight,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
    if (mounted && selected != null) widget.onSelected(selected);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.triggerIcon case final icon?) {
      return IconButton(
        key: _anchor,
        tooltip: widget.tooltip,
        onPressed: _open,
        icon: Icon(icon, size: 18),
      );
    }
    return isWindowsDesktop || DistributionChannel.isBeta
        ? Tooltip(
            message: widget.tooltip,
            child: BetaGlassButton(
              key: _anchor,
              label: widget.tooltip,
              height: 44,
              onPressed: _open,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      widget.label(widget.value),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 6),
                  const Icon(Icons.expand_more_rounded, size: 18),
                ],
              ),
            ),
          )
        : Tooltip(
            message: widget.tooltip,
            child: TextButton(
              key: _anchor,
              onPressed: _open,
              style: TextButton.styleFrom(
                minimumSize: const Size(90, 44),
                padding: const EdgeInsets.symmetric(horizontal: 14),
                foregroundColor: Theme.of(context).colorScheme.onSurface,
                backgroundColor: Theme.of(
                  context,
                ).colorScheme.surfaceContainerLow,
                shape: const StadiumBorder(),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    widget.label(widget.value),
                    style: const TextStyle(
                      fontSize: MusicTypography.subheadlineSize,
                      fontWeight: MusicTypography.bodyWeight,
                    ),
                  ),
                  const SizedBox(width: 6),
                  const Icon(Icons.expand_more_rounded, size: 18),
                ],
              ),
            ),
          );
  }
}
