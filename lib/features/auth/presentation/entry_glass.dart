import 'dart:math' as math;

import 'package:flutter/material.dart';
import '../../../app/windows/desktop_glass.dart';
import '../../../app/windows/desktop_window_chrome.dart';
import '../../../core/platform/windows_desktop.dart';
import '../../../shared/widgets/music_activity_indicator.dart';

import '../../../shared/widgets/beta_glass_controls.dart';
import '../../../shared/widgets/beta_entry_transition_cache.dart';
import '../../../shared/widgets/beta_music_chrome_scope.dart';

/// A single painted backdrop gives the login controls something to refract.
class EntryGlassBackdrop extends StatelessWidget {
  const EntryGlassBackdrop({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: dark
              ? const [Color(0xFF15263C), Color(0xFF101925), Color(0xFF17283D)]
              : const [Color(0xFFEDF5FF), Color(0xFFDEEAF8), Color(0xFFCFE2F8)],
          stops: const [0, .52, 1],
        ),
      ),
      child: CustomPaint(painter: _EntryHorizon(dark), child: child),
    );
  }
}

class _EntryHorizon extends CustomPainter {
  const _EntryHorizon(this.dark);
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(0, size.height * .64)
      ..cubicTo(
        size.width * .43,
        size.height * .61,
        size.width * .72,
        size.height * .37,
        size.width,
        size.height * .36,
      )
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    final bounds = Offset.zero & size;
    canvas.drawPath(
      path,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topRight,
          end: Alignment.bottomLeft,
          colors: dark
              ? const [Color(0x315095D4), Color(0x0064A3DA)]
              : const [Color(0xA5F5FAFF), Color(0x00FFFFFF)],
        ).createShader(bounds),
    );
  }

  @override
  bool shouldRepaint(_EntryHorizon oldDelegate) => dark != oldDelegate.dark;
}

/// One backing and one rim keep form fields readable through the ice-blue art.
class EntryGlassPanel extends StatelessWidget {
  const EntryGlassPanel({
    required this.child,
    this.padding = const EdgeInsets.all(12),
    super.key,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    if (isWindowsDesktop) {
      return DesktopGlass(
        child: Padding(padding: padding, child: child),
      );
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(28),
        border: Border.all(
          color: dark ? const Color(0x3A8ABCE8) : const Color(0xDFFFFFFF),
        ),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: dark
              ? const [Color(0x873A5773), Color(0x68131F31)]
              : const [Color(0xC7F7FBFF), Color(0x75F4F9FF)],
        ),
        boxShadow: [
          BoxShadow(
            color: (dark ? Colors.black : const Color(0xFF315B8E)).withValues(
              alpha: dark ? .17 : .08,
            ),
            blurRadius: 22,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Padding(padding: padding, child: child),
    );
  }
}

/// Shared type hierarchy for the welcome and dedicated entry pages.
class EntryLoginHeading extends StatelessWidget {
  const EntryLoginHeading({
    required this.title,
    this.subtitle,
    this.centered = false,
    this.titleSize = 34,
    super.key,
  });
  final String title;
  final String? subtitle;
  final bool centered;
  final double titleSize;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final align = centered ? TextAlign.center : TextAlign.start;
    return Column(
      crossAxisAlignment: centered
          ? CrossAxisAlignment.center
          : CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          child: Text(
            title,
            textAlign: align,
            style: theme.textTheme.headlineLarge?.copyWith(
              color: theme.colorScheme.onSurface,
              fontSize: titleSize,
              height: 1.12,
              fontWeight: FontWeight.w700,
              letterSpacing: -.6,
            ),
          ),
        ),
        if (subtitle case final text?) ...[
          const SizedBox(height: 10),
          Text(
            text,
            textAlign: align,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontSize: 16,
              height: 1.45,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ],
    );
  }
}

/// The brand stays beside the heading as the available text width changes.
class EntryBrandHeading extends StatelessWidget {
  const EntryBrandHeading({required this.title, this.subtitle, super.key});

  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      const EntryGlassMark(size: 62),
      const SizedBox(width: 14),
      Expanded(
        child: EntryLoginHeading(
          title: title,
          subtitle: subtitle,
          titleSize: 28,
        ),
      ),
    ],
  );
}

/// The frame owns route chrome. The caller supplies controls and their state.
class EntryChoiceFrame extends StatelessWidget {
  const EntryChoiceFrame({
    required this.children,
    this.headerAction,
    this.routeKey,
    this.desktopLogin = false,
    this.desktopHeading,
    this.desktopLargeBrand = false,
    super.key,
  });

  final bool desktopLogin, desktopLargeBrand;
  final List<Widget> children;
  final Widget? headerAction, desktopHeading;
  final Key? routeKey;

  @override
  Widget build(BuildContext context) => BetaEntryTransitionCache(
    child: BetaMusicChromeCover(
      child: Scaffold(
        key: routeKey,
        backgroundColor: Theme.of(context).colorScheme.surface,
        body: EntryGlassBackdrop(
          child: isWindowsDesktop && desktopLogin
              ? DesktopTitleBarInset(
                  child: _DesktopLoginForm(
                    headerAction: headerAction,
                    heading: desktopHeading,
                    largeBrand: desktopLargeBrand,
                    children: children,
                  ),
                )
              : SafeArea(
                  child: Center(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: isWindowsDesktop ? 780 : 540,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const EntryLoginBack(),
                              if (headerAction case final action?)
                                Padding(
                                  padding: const EdgeInsets.only(right: 22),
                                  child: action,
                                ),
                            ],
                          ),
                          Expanded(
                            child: ListView(
                              padding: const EdgeInsets.fromLTRB(
                                22,
                                20,
                                22,
                                28,
                              ),
                              children: children,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
        ),
      ),
    ),
  );
}

/// Place a method picker, QR view, or form on the same full-window backdrop.
class _DesktopLoginForm extends StatelessWidget {
  const _DesktopLoginForm({
    required this.children,
    required this.largeBrand,
    this.headerAction,
    this.heading,
  });

  final List<Widget> children;
  final Widget? headerAction, heading;
  final bool largeBrand;

  @override
  Widget build(BuildContext context) => SafeArea(
    child: LayoutBuilder(
      builder: (context, bounds) {
        final wide =
            bounds.maxWidth >= 760 &&
            MediaQuery.textScalerOf(context).scale(16) <= 23;
        final panel = EntryGlassPanel(
          padding: EdgeInsets.all(wide ? 26 : 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  IconButton(
                    tooltip: '返回',
                    onPressed: () => Navigator.maybePop(context),
                    icon: const Icon(Icons.arrow_back_rounded),
                  ),
                  if (heading case final title?) ...[
                    const SizedBox(width: 8),
                    Expanded(child: title),
                  ],
                  ?headerAction,
                ],
              ),
              SizedBox(height: heading == null ? 8 : 18),
              ...children,
            ],
          ),
        );
        return Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 18),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: wide ? (largeBrand ? 1100 : 880) : 480,
              ),
              child: wide
                  ? Row(
                      children: [
                        Expanded(
                          child: Center(
                            child: largeBrand
                                ? const Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      EntryGlassMark(size: 216),
                                      SizedBox(height: 16),
                                      EntryLoginHeading(
                                        title: 'Mesting Music',
                                        titleSize: 27,
                                        centered: true,
                                      ),
                                    ],
                                  )
                                : const EntryGlassMark(size: 148),
                          ),
                        ),
                        const SizedBox(width: 30),
                        Expanded(flex: 2, child: panel),
                      ],
                    )
                  : panel,
            ),
          ),
        );
      },
    ),
  );
}

class EntryDesktopPlatformHeading extends StatelessWidget {
  const EntryDesktopPlatformHeading({
    required this.mark,
    required this.title,
    this.subtitle,
    super.key,
  });

  final Widget mark;
  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: subtitle == null
        ? CrossAxisAlignment.center
        : CrossAxisAlignment.start,
    children: [
      Padding(
        padding: EdgeInsets.only(top: subtitle == null ? 0 : 2),
        child: mark,
      ),
      const SizedBox(width: 12),
      Expanded(
        child: EntryLoginHeading(
          title: title,
          subtitle: subtitle,
          titleSize: 26,
        ),
      ),
    ],
  );
}

/// One painted tile per action avoids extra backdrop filters within the panel.
class EntryChoiceTile extends StatelessWidget {
  const EntryChoiceTile({
    required this.title,
    required this.leading,
    this.subtitle,
    this.titleColor,
    this.trailing,
    this.highlight = false,
    this.selected = false,
    this.busy = false,
    this.onTap,
    this.minimumHeight = 56,
    this.titleSize = 16,
    this.horizontalPadding = 14,
    super.key,
  });

  final String title;
  final Color? titleColor;
  final Widget leading;
  final String? subtitle;
  final Widget? trailing;
  final bool highlight;
  final bool selected;
  final bool busy;
  final VoidCallback? onTap;
  final double minimumHeight, titleSize, horizontalPadding;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final stackStatus =
        !busy &&
        (trailing is EntryCurrentStatus || trailing is Text) &&
        MediaQuery.sizeOf(context).width < 400 &&
        MediaQuery.textScalerOf(context).scale(16) > 24;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(23),
      side: BorderSide(color: colors.onSurface.withValues(alpha: .06)),
    );
    return Semantics(
      selected: selected ? true : null,
      child: Material(
        color: highlight || selected
            ? colors.primary.withValues(alpha: .12)
            : colors.surface.withValues(alpha: .40),
        shape: shape,
        child: InkWell(
          customBorder: shape,
          onTap: onTap,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: minimumHeight),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: horizontalPadding,
                vertical: 10,
              ),
              child: Row(
                children: [
                  ExcludeSemantics(child: leading),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: TextStyle(
                            color: titleColor ?? colors.onSurface,
                            fontSize: titleSize,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (subtitle case final detail?) ...[
                          const SizedBox(height: 3),
                          Text(
                            detail,
                            style: TextStyle(
                              color: colors.onSurfaceVariant,
                              fontSize: 13,
                              height: 1.35,
                            ),
                          ),
                        ],
                        if (stackStatus) ...[
                          const SizedBox(height: 6),
                          trailing!,
                        ],
                      ],
                    ),
                  ),
                  if (!stackStatus) ...[
                    const SizedBox(width: 8),
                    if (busy)
                      const MusicActivityIndicator(radius: 9, independent: true)
                    else
                      trailing ??
                          Icon(
                            Icons.chevron_right_rounded,
                            color: colors.onSurfaceVariant,
                          ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class EntryCurrentStatus extends StatelessWidget {
  const EntryCurrentStatus(this.label, {super.key});

  final String label;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    final textWidth = MediaQuery.textScalerOf(context).scale(13) * 5;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.check_rounded, size: 17, color: color),
        const SizedBox(width: 4),
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: textWidth),
          child: Text(
            label,
            style: TextStyle(
              color: color,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }
}

class EntryLoginBack extends StatelessWidget {
  const EntryLoginBack({super.key});

  @override
  Widget build(BuildContext context) => Align(
    alignment: AlignmentDirectional.centerStart,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 6),
      child: BetaGlassBackButton(),
    ),
  );
}

/// The surrounding panel owns the glass, leaving the caret and hit area on a
/// plain field. Individual rows do not add another background filter.
class EntryLoginField extends StatelessWidget {
  const EntryLoginField({required this.child, super.key});
  final Widget child;

  @override
  Widget build(BuildContext context) => Theme(
    data: Theme.of(context).copyWith(
      inputDecorationTheme: const InputDecorationTheme(
        filled: false,
        border: InputBorder.none,
        enabledBorder: InputBorder.none,
        focusedBorder: InputBorder.none,
        disabledBorder: InputBorder.none,
        contentPadding: EdgeInsets.symmetric(horizontal: 20, vertical: 17),
      ),
    ),
    child: child,
  );
}

/// Preserve a white, quiet border around scan codes in both color schemes.
class EntryQrBacking extends StatelessWidget {
  const EntryQrBacking({required this.child, this.rounded = true, super.key});

  final Widget child;
  final bool rounded;

  @override
  Widget build(BuildContext context) => Container(
    padding: EdgeInsets.all(rounded ? 19 : 12),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: rounded ? BorderRadius.circular(25) : BorderRadius.zero,
    ),
    child: child,
  );
}

/// The artwork is static. Only the bounded emblem moves and receives a small
/// highlight, so the backdrop and the interactive login tree stay untouched.
class EntryGlassMark extends StatefulWidget {
  const EntryGlassMark({required this.size, this.animate = false, super.key});
  final double size;
  final bool animate;

  @override
  State<EntryGlassMark> createState() => _EntryGlassMarkState();
}

class _EntryGlassMarkState extends State<EntryGlassMark>
    with SingleTickerProviderStateMixin {
  late final _motion = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 3600),
  );
  bool _foreground = true;
  bool _visible = false;
  bool _reduced = false;
  AppLifecycleListener? _lifecycle;

  @override
  void initState() {
    super.initState();
    final state = WidgetsBinding.instance.lifecycleState;
    _foreground = state == null || state == AppLifecycleState.resumed;
    if (widget.animate) {
      _lifecycle = AppLifecycleListener(
        onStateChange: (state) {
          _foreground = state == AppLifecycleState.resumed;
          _sync();
        },
      );
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final wasVisible = _visible;
    _visible =
        TickerMode.valuesOf(context).enabled &&
        (ModalRoute.isCurrentOf(context) ?? true);
    _reduced = MediaQuery.disableAnimationsOf(context);
    if (widget.animate) {
      if (_visible && !wasVisible && _motion.isCompleted) _motion.reset();
      _sync();
    }
  }

  void _sync() {
    if (_foreground && _visible && !_reduced) {
      if (!_motion.isAnimating && !_motion.isCompleted) _motion.forward();
    } else {
      _motion.stop();
      if (_reduced) _motion.value = 0;
    }
  }

  @override
  void dispose() {
    _lifecycle?.dispose();
    if (widget.animate) _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = widget.size;
    final pixels = (size * MediaQuery.devicePixelRatioOf(context))
        .round()
        .clamp(96, 1024);
    final artwork = RepaintBoundary(
      child: Image.asset(
        'assets/branding/welcome/glass-m.png',
        width: size,
        height: size,
        cacheWidth: pixels,
        fit: BoxFit.contain,
        excludeFromSemantics: true,
      ),
    );
    if (!widget.animate || _reduced) return artwork;
    return AnimatedBuilder(
      animation: _motion,
      child: artwork,
      builder: (context, child) {
        final phase = _motion.value * 2 * math.pi;
        final position = math.sin(phase);
        final lift = 3.5 * position;
        return Transform.translate(
          key: const ValueKey('welcome-glass-mark-motion'),
          offset: Offset(0, lift),
          child: ShaderMask(
            blendMode: BlendMode.srcATop,
            shaderCallback: (bounds) => LinearGradient(
              begin: Alignment(-1 + position * .65, -1),
              end: Alignment(1 + position * .65, 1),
              colors: const [
                Color(0x00FFFFFF),
                Color(0x22FFFFFF),
                Color(0x00FFFFFF),
              ],
              stops: const [0, .50, .80],
            ).createShader(bounds),
            child: child,
          ),
        );
      },
    );
  }
}
