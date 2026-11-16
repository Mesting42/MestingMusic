import 'package:flutter/widgets.dart';
import 'qishui_qr_login_page.dart';
import '../../../shared/widgets/beta_control_material.dart';
import '../../../shared/widgets/beta_entry_transition_cache.dart';

/// Keep welcome/account/navigation callers on one stable entry route.
/// Only official-app QR login is offered. This wrapper never constructs the
/// retired phone client, reads a phone number or sends a verification code.
class QishuiLoginPage extends StatelessWidget {
  const QishuiLoginPage({super.key});

  @override
  Widget build(BuildContext context) => const BetaControlMaterial.uniform(
    child: BetaEntryTransitionCache(child: QishuiQrLoginPage()),
  );
}
