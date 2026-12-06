import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'beta_content_insets.dart';
import 'beta_control_material.dart';

/// A form/settings body with one explicit uniform backing inside its scroll
/// pass. Controls can use tint/rim without filtering a backdrop that contains
/// no image detail. Artwork overlays must opt back into live material locally.
class BetaGlassScrollBody extends StatelessWidget {
  const BetaGlassScrollBody({
    required this.children,
    this.padding = const EdgeInsets.fromLTRB(24, 30, 24, 32),
    this.controller,
    this.keyboardDismissBehavior = ScrollViewKeyboardDismissBehavior.manual,
    this.lazy = false,
    this.paintBackground = true,
    super.key,
  }) : slivers = null;

  /// Compose large form sections as genuine slivers so a tall options panel
  /// cannot eagerly mount every offscreen control inside one list item.
  const BetaGlassScrollBody.slivers({
    required this.slivers,
    this.padding = const EdgeInsets.fromLTRB(24, 30, 24, 32),
    this.controller,
    this.keyboardDismissBehavior = ScrollViewKeyboardDismissBehavior.manual,
    this.paintBackground = true,
    super.key,
  }) : children = const [],
       lazy = true;

  final List<Widget> children;
  final EdgeInsetsGeometry padding;
  final ScrollController? controller;
  final ScrollViewKeyboardDismissBehavior keyboardDismissBehavior;
  final bool lazy;

  /// An entry surface with its own artwork paints the backing once, behind
  /// both the header and this scrolling area.
  final bool paintBackground;
  final List<Widget>? slivers;

  @override
  Widget build(BuildContext context) {
    final body = slivers != null
        ? _sliverBody(context)
        : lazy
        ? _lazyBody(context)
        : _formBody(context);
    return paintBackground ? BetaControlMaterial.uniform(child: body) : body;
  }

  Color _backingColor(BuildContext context) => paintBackground
      ? Theme.of(context).colorScheme.surface
      : Colors.transparent;

  Widget _sliverBody(BuildContext context) {
    final inset = padding.resolve(Directionality.of(context));
    return GlassBackdropGroup(
      joinEnclosing: true,
      child: ColoredBox(
        key: const ValueKey('glass-scroll-backing-surface'),
        color: _backingColor(context),
        child: CustomScrollView(
          controller: controller,
          keyboardDismissBehavior: keyboardDismissBehavior,
          slivers: [
            SliverPadding(
              padding: inset.copyWith(
                bottom: BetaContentInsets.bottomOf(context, inset.bottom),
              ),
              sliver: SliverMainAxisGroup(slivers: slivers!),
            ),
          ],
        ),
      ),
    );
  }

  Widget _lazyBody(BuildContext context) {
    final inset = padding.resolve(Directionality.of(context));
    final list = ColoredBox(
      key: const ValueKey('glass-scroll-backing-surface'),
      color: _backingColor(context),
      child: ListView.builder(
        controller: controller,
        padding: inset.copyWith(
          bottom: BetaContentInsets.bottomOf(context, inset.bottom),
        ),
        keyboardDismissBehavior: keyboardDismissBehavior,
        itemCount: children.length,
        itemBuilder: (_, index) => children[index],
      ),
    );
    return GlassBackdropGroup(joinEnclosing: true, child: list);
  }

  Widget _formBody(BuildContext context) => LayoutBuilder(
    builder: (context, viewport) => ListView(
      controller: controller,
      keyboardDismissBehavior: keyboardDismissBehavior,
      padding: EdgeInsets.zero,
      children: [
        ConstrainedBox(
          constraints: BoxConstraints(minHeight: viewport.maxHeight),
          child: ColoredBox(
            key: const ValueKey('glass-scroll-backing-surface'),
            color: _backingColor(context),
            child: Padding(
              padding: padding
                  .resolve(Directionality.of(context))
                  .copyWith(
                    bottom: BetaContentInsets.bottomOf(
                      context,
                      padding.resolve(Directionality.of(context)).bottom,
                    ),
                  ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: children,
              ),
            ),
          ),
        ),
      ],
    ),
  );
}
