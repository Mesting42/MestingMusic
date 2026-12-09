import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/persistence/app_preferences.dart';
import 'desktop_exit_dialog.dart';

enum DesktopCaptionStyle { macOS, windows }

final desktopCaptionStyleProvider =
    NotifierProvider<DesktopCaptionStyleController, DesktopCaptionStyle>(
      DesktopCaptionStyleController.new,
    );

class DesktopCaptionStyleController extends Notifier<DesktopCaptionStyle> {
  static const _key = 'desktop.window.captionStyle';

  @override
  DesktopCaptionStyle build() =>
      ref.watch(sharedPreferencesProvider).getString(_key) == 'windows'
      ? DesktopCaptionStyle.windows
      : DesktopCaptionStyle.macOS;

  Future<void> select(DesktopCaptionStyle style) async {
    if (state == style) return;
    state = style;
    await ref.read(sharedPreferencesProvider).setString(_key, style.name);
  }
}

/// The frame places Windows controls over the sidebar or the player toolbar.
/// The native runner still handles dragging, scaling and snapping.
class DesktopWindowChrome extends StatefulWidget {
  const DesktopWindowChrome({
    required this.child,
    required this.integrated,
    this.navigatorKey,
    this.preferences,
    this.style = DesktopCaptionStyle.macOS,
    this.overPlayer = const AlwaysStoppedAnimation(false),
    super.key,
  });

  final Widget child;
  final bool integrated;
  final GlobalKey<NavigatorState>? navigatorKey;
  final SharedPreferences? preferences;
  final DesktopCaptionStyle style;
  final ValueListenable<bool> overPlayer;

  // The Win32 drag strip ends immediately above these client controls.
  static const _left = 16.0;
  static const _top = 14.0;
  static const _buttonWidth = 22.0;
  static const _buttonHeight = 30.0;
  static const _titleBarHeight = 48.0;
  static const _macSidebarInset = 34.0;
  static const _windowsButtonWidth = 40.0;
  static const _windowsButtonHeight = 32.0;
  static const _windowsRight = 12.0;

  static bool usesWindowsButtons(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_DesktopTitleBar>()?.style ==
      DesktopCaptionStyle.windows;

  static double sidebarInsetOf(BuildContext context) =>
      usesWindowsButtons(context) ? 0 : _macSidebarInset;

  /// Reserve the space actually covered by the left-side window controls.
  static double toolbarLeadingInsetOf(BuildContext context) {
    final titleBar = context
        .dependOnInheritedWidgetOfExactType<_DesktopTitleBar>();
    return titleBar?.overlaysContent == true &&
            titleBar?.style == DesktopCaptionStyle.macOS
        ? _left + _buttonWidth * 3
        : 0;
  }

  static double toolbarTrailingInsetOf(BuildContext context) =>
      usesWindowsButtons(context) ? _windowsButtonWidth * 3 + _windowsRight : 0;

  /// Root player routes cover the sidebar even while their route observer is
  /// switching states. Reserve the actual caption footprint throughout that
  /// transition, including an empty/recovering together room.
  static double playerToolbarLeadingInsetOf(BuildContext context) =>
      usesWindowsButtons(context) ? 0 : _left + _buttonWidth * 3;

  static double cornerBottomOf(BuildContext context) =>
      usesWindowsButtons(context) ? _top + _windowsButtonHeight : 0;

  @override
  State<DesktopWindowChrome> createState() => _DesktopWindowChromeState();
}

class _DesktopWindowChromeState extends State<DesktopWindowChrome> {
  static const _channel = MethodChannel('com.mesting.music/window_chrome');
  static const _skipExitPrompt = 'desktop.window.skipExitPrompt';
  bool _maximized = false;
  bool _closePending = false;

  @override
  void initState() {
    super.initState();
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'maximized' && call.arguments is bool) {
        _accept(call.arguments as bool);
      } else if (call.method == 'requestClose') {
        unawaited(_requestClose());
      }
    });
    unawaited(_command('maximized'));
    unawaited(_command('enableCloseConfirmation'));
  }

  void _accept(bool value) {
    if (mounted && value != _maximized) setState(() => _maximized = value);
  }

  Future<void> _command(String name) async {
    try {
      final value = await _channel.invokeMethod<bool>(name);
      if (value != null) _accept(value);
    } on MissingPluginException {
      // Widget tests still render the controls without the Win32 runner.
    }
  }

  Future<void> _requestClose() async {
    if (!mounted || _closePending) return;
    _closePending = true;
    try {
      final preferences = widget.preferences;
      if (preferences?.getBool(_skipExitPrompt) != true) {
        final overlay = widget.navigatorKey?.currentState?.overlay;
        if (overlay == null) {
          await _command('close');
          return;
        }
        final remember = await showDesktopExitDialog(overlay.context);
        if (remember == null || !mounted) return;
        if (remember) await preferences?.setBool(_skipExitPrompt, true);
      }
      if (mounted) await _command('close');
    } finally {
      _closePending = false;
    }
  }

  @override
  void dispose() {
    _channel.setMethodCallHandler(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final windows = widget.style == DesktopCaptionStyle.windows;
    final body = _DesktopTitleBar(
      overlaysContent: widget.integrated,
      style: widget.style,
      child: widget.child,
    );
    return Stack(
      fit: StackFit.expand,
      children: [
        if (widget.integrated)
          body
        else
          ColoredBox(
            color: Theme.of(context).colorScheme.surface,
            child: Padding(
              padding: const EdgeInsets.only(
                top: DesktopWindowChrome._titleBarHeight,
              ),
              child: body,
            ),
          ),
        Positioned(
          left: windows ? null : DesktopWindowChrome._left,
          right: windows ? DesktopWindowChrome._windowsRight : null,
          top: DesktopWindowChrome._top,
          child: Material(
            type: MaterialType.transparency,
            child: ValueListenableBuilder<bool>(
              valueListenable: widget.overPlayer,
              builder: (context, overPlayer, _) => Row(
                key: const ValueKey('desktop-window-controls'),
                mainAxisSize: MainAxisSize.min,
                children: windows
                    ? [
                        _CaptionButton(
                          label: '最小化',
                          icon: Icons.remove,
                          overPlayer: overPlayer,
                          onPressed: () => _command('minimize'),
                        ),
                        _CaptionButton(
                          label: _maximized ? '还原窗口' : '最大化',
                          icon: _maximized
                              ? Icons.filter_none
                              : Icons.crop_square,
                          overPlayer: overPlayer,
                          onPressed: () => _command('toggleMaximize'),
                        ),
                        _CaptionButton(
                          label: '关闭窗口',
                          icon: Icons.close,
                          overPlayer: overPlayer,
                          close: true,
                          onPressed: _requestClose,
                        ),
                      ]
                    : [
                        _WindowButton(
                          label: '关闭窗口',
                          color: const Color(0xFFFF625E),
                          icon: Icons.close_rounded,
                          onPressed: _requestClose,
                        ),
                        _WindowButton(
                          label: '最小化',
                          color: const Color(0xFFF5BF4D),
                          icon: Icons.remove_rounded,
                          onPressed: () => _command('minimize'),
                        ),
                        _WindowButton(
                          label: _maximized ? '还原窗口' : '最大化',
                          color: const Color(0xFF41CB6B),
                          icon: _maximized
                              ? Icons.filter_none_rounded
                              : Icons.open_in_full_rounded,
                          onPressed: () => _command('toggleMaximize'),
                        ),
                      ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _DesktopTitleBar extends InheritedWidget {
  const _DesktopTitleBar({
    required this.overlaysContent,
    required this.style,
    required super.child,
  });

  final bool overlaysContent;
  final DesktopCaptionStyle style;

  @override
  bool updateShouldNotify(_DesktopTitleBar oldWidget) =>
      overlaysContent != oldWidget.overlaysContent || style != oldWidget.style;
}

/// Full-window content on the root navigator needs its own top clearance when
/// the window buttons are shared with the sidebar of the page underneath.
/// Pages in the sidebar's content navigator already clear the controls.
class DesktopTitleBarInset extends StatelessWidget {
  const DesktopTitleBarInset({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final titleBar = context
        .dependOnInheritedWidgetOfExactType<_DesktopTitleBar>();
    if (titleBar?.overlaysContent != true ||
        context
                .dependOnInheritedWidgetOfExactType<
                  _DesktopTitleBarClearance
                >() !=
            null ||
        Navigator.maybeOf(context) !=
            Navigator.maybeOf(context, rootNavigator: true)) {
      return child;
    }
    return Padding(
      padding: const EdgeInsets.only(top: DesktopWindowChrome._titleBarHeight),
      child: _DesktopTitleBarClearance(child: child),
    );
  }
}

// A shared route transition and a feature's own frame can both request
// clearance. Apply it once so the header does not gain a second empty strip.
class _DesktopTitleBarClearance extends InheritedWidget {
  const _DesktopTitleBarClearance({required super.child});

  @override
  bool updateShouldNotify(_DesktopTitleBarClearance oldWidget) => false;
}

class _CaptionButton extends StatelessWidget {
  const _CaptionButton({
    required this.label,
    required this.icon,
    required this.onPressed,
    required this.overPlayer,
    this.close = false,
  });

  final String label;
  final IconData icon;
  final VoidCallback onPressed;
  final bool overPlayer;
  final bool close;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final ink = overPlayer ? Colors.white : colors.onSurface;
    // The caption sits outside MaterialApp's navigator overlay.
    // Expose the label directly so the control remains keyboard accessible.
    return Semantics(
      label: label,
      button: true,
      onTap: onPressed,
      child: ExcludeSemantics(
        child: SizedBox(
          width: DesktopWindowChrome._windowsButtonWidth,
          height: DesktopWindowChrome._windowsButtonHeight,
          child: IconButton(
            onPressed: onPressed,
            style: IconButton.styleFrom(
              // The app's glass icon theme paints a resting fill by default.
              // Window controls show only their glyphs until interaction.
              backgroundColor: Colors.transparent,
              foregroundColor: ink,
              overlayColor: close ? const Color(0xFFEE4646) : ink,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(7),
              ),
              minimumSize: Size.zero,
              padding: EdgeInsets.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            // A subtle opposite-tone edge keeps the glyphs legible over
            // light or dark album art in the integrated player.
            icon: Icon(
              icon,
              size: 17,
              shadows: [
                Shadow(
                  color: overPlayer ? Colors.black54 : colors.surface,
                  blurRadius: 3,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _WindowButton extends StatefulWidget {
  const _WindowButton({
    required this.label,
    required this.color,
    required this.icon,
    required this.onPressed,
  });

  final String label;
  final Color color;
  final IconData icon;
  final VoidCallback onPressed;

  @override
  State<_WindowButton> createState() => _WindowButtonState();
}

class _WindowButtonState extends State<_WindowButton> {
  // A pointer entering a neighboring button only rebuilds the two affected
  // glyphs. The native target, keyboard focus and semantics stay in place.
  bool _hovered = false;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: widget.label,
    onTap: widget.onPressed,
    child: SizedBox(
      width: DesktopWindowChrome._buttonWidth,
      height: DesktopWindowChrome._buttonHeight,
      child: TextButton(
        onPressed: widget.onPressed,
        onHover: (value) => setState(() => _hovered = value),
        style: ButtonStyle(
          padding: const WidgetStatePropertyAll(EdgeInsets.zero),
          minimumSize: const WidgetStatePropertyAll(Size.zero),
          overlayColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.focused)
                ? widget.color.withValues(alpha: .24)
                : Colors.transparent,
          ),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          mouseCursor: const WidgetStatePropertyAll(SystemMouseCursors.click),
        ),
        child: Center(
          child: Container(
            width: 15,
            height: 15,
            decoration: BoxDecoration(
              color: widget.color,
              shape: BoxShape.circle,
            ),
            child: _hovered
                ? Icon(widget.icon, size: 10, color: const Color(0xff26221f))
                : null,
          ),
        ),
      ),
    ),
  );
}
