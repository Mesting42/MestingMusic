import 'package:flutter/widgets.dart';

import '../../../app/windows/desktop_window_chrome.dart';
import '../../../shared/widgets/beta_page_motion.dart';

/// Reuses the settings transition and reserves title-bar space only for
/// settings pages that take over the Windows viewport.
Route<T> settingsPageRoute<T>(Widget page) =>
    betaContentRoute<T>(DesktopTitleBarInset(child: page));
