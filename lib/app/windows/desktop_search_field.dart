import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'desktop_glass.dart';

/// The standard field owns focus, IME composition and the caret. Keep it in
/// the foreground of the toolbar so a glass-lens capture cannot obscure it.
class DesktopSearchField extends StatelessWidget {
  const DesktopSearchField({
    required this.controller,
    required this.focus,
    required this.hint,
    required this.onSubmitted,
    this.autofocus = false,
    this.onChanged,
    this.onClear,
    this.showShortcut = false,
    this.expanded = false,
    this.capsule = false,
    this.capsuleAccent,
    this.showSubmit = true,
    this.submitLabel = '搜索',
    super.key,
  });

  final TextEditingController controller;
  final FocusNode focus;
  final String hint;
  final ValueChanged<String> onSubmitted;
  final ValueChanged<String>? onChanged;
  final VoidCallback? onClear;
  final bool autofocus, showShortcut, expanded, capsule;
  final bool showSubmit;
  final String submitLabel;
  final Color? capsuleAccent;

  static const shortcut = SingleActivator(
    LogicalKeyboardKey.keyF,
    control: true,
  );

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: BoxConstraints(maxWidth: expanded ? double.infinity : 648),
    child: ListenableBuilder(
      listenable: Listenable.merge([controller, focus]),
      builder: (context, _) {
        final colors = Theme.of(context).colorScheme;
        final hasQuery = controller.text.isNotEmpty;
        final canSubmit = controller.text.trim().isNotEmpty;
        if (capsule) {
          return _buildCapsule(context, hasQuery: hasQuery);
        }
        return AnimatedContainer(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 130),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(17),
            border: Border.all(color: colors.outlineVariant),
          ),
          child: DesktopGlass.playbackDock(
            radius: 16,
            child: LayoutBuilder(
              builder: (context, width) => Row(
                children: [
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 14),
                    child: Icon(CupertinoIcons.search, size: 20),
                  ),
                  Expanded(
                    child: TextField(
                      controller: controller,
                      focusNode: focus,
                      autofocus: autofocus,
                      showCursor: true,
                      cursorWidth: 2,
                      cursorColor: colors.onSurface,
                      textInputAction: TextInputAction.search,
                      onChanged: onChanged,
                      onSubmitted: onSubmitted,
                      decoration: InputDecoration(
                        hintText: hint,
                        hintMaxLines: 1,
                        filled: false,
                        isDense: true,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        contentPadding: const EdgeInsets.symmetric(
                          vertical: 16,
                        ),
                      ),
                    ),
                  ),
                  if (hasQuery && onClear != null)
                    IconButton(
                      tooltip: '清空搜索',
                      onPressed: onClear,
                      icon: const Icon(CupertinoIcons.xmark, size: 16),
                    )
                  else if (showShortcut && width.maxWidth >= 465)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: TextButton(
                        onPressed: focus.requestFocus,
                        style: TextButton.styleFrom(
                          foregroundColor: colors.onSurfaceVariant,
                        ),
                        child: const Text('Ctrl + F'),
                      ),
                    ),
                  if (expanded)
                    Padding(
                      padding: const EdgeInsets.only(left: 6, right: 8),
                      child: FilledButton(
                        onPressed: canSubmit
                            ? () => onSubmitted(controller.text)
                            : focus.requestFocus,
                        style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xffd52831),
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        child: const Text('搜索'),
                      ),
                    )
                  else if (!showShortcut && onClear == null)
                    IconButton(
                      tooltip: '搜索',
                      onPressed: canSubmit
                          ? () => onSubmitted(controller.text)
                          : null,
                      icon: const Icon(CupertinoIcons.arrow_right, size: 18),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    ),
  );

  /// Shared by the global search and the in-page collection filters.
  Widget _buildCapsule(BuildContext context, {required bool hasQuery}) {
    final colors = Theme.of(context).colorScheme;
    final accent = capsuleAccent ?? const Color(0xff005aca);
    final onAccent =
        capsuleAccent != null &&
            ThemeData.estimateBrightnessForColor(accent) == Brightness.light
        ? Colors.black
        : Colors.white;
    void submit() {
      if (controller.text.trim().isEmpty) {
        focus.requestFocus();
      } else {
        onSubmitted(controller.text);
      }
    }

    return Row(
      children: [
        Expanded(
          child: DesktopGlass.playbackDock(
            radius: 22,
            child: SizedBox(
              height: 42,
              child: Row(
                children: [
                  const SizedBox(width: 14),
                  Icon(
                    CupertinoIcons.search,
                    size: 17,
                    color: colors.onSurfaceVariant,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: controller,
                      focusNode: focus,
                      autofocus: autofocus,
                      onChanged: onChanged,
                      onSubmitted: onSubmitted,
                      textInputAction: TextInputAction.search,
                      style: TextStyle(color: colors.onSurface),
                      decoration: InputDecoration(
                        isCollapsed: true,
                        filled: false,
                        hintText: hint,
                        hintMaxLines: 1,
                        hintStyle: TextStyle(color: colors.onSurfaceVariant),
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                      ),
                    ),
                  ),
                  if (hasQuery && onClear != null)
                    IconButton(
                      icon: const Icon(CupertinoIcons.xmark, size: 15),
                      tooltip: '清空搜索',
                      onPressed: onClear,
                    )
                  else
                    const SizedBox(width: 10),
                ],
              ),
            ),
          ),
        ),
        if (showSubmit) const SizedBox(width: 8),
        if (showSubmit)
          IconButton.filled(
            tooltip: submitLabel,
            onPressed: submit,
            style: IconButton.styleFrom(
              backgroundColor: accent,
              foregroundColor: onAccent,
              fixedSize: const Size.square(36),
              minimumSize: const Size.square(36),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            icon: const Icon(CupertinoIcons.search, size: 17),
          ),
      ],
    );
  }
}
