import 'package:flutter/widgets.dart';

class PlayerMenuAction {
  const PlayerMenuAction(
    this.value,
    this.label,
    this.icon, {
    this.selected = false,
  });
  final String value, label;
  final IconData icon;
  final bool selected;
}

/// Presentation-only disclosure; the caller still owns persistence and actions.
class PlayerMenuDisclosure {
  const PlayerMenuDisclosure({
    required this.title,
    required this.current,
    required this.actions,
  });
  final String title, current;
  final List<PlayerMenuAction> actions;
}
