import 'package:flutter/material.dart';
import '../../../shared/widgets/beta_success_feedback.dart';
import '../../../shared/widgets/success_confetti.dart';

/// Existing update presentation callers still refer to the same painter.
typedef UpgradeConfetti = SuccessConfetti;

/// Mounted with the discovery surface so the first app frame owns the burst.
/// The router keeps its child slot and pointers pass through the celebration.
class UpgradeCelebration extends StatelessWidget {
  const UpgradeCelebration({required this.onComplete, super.key});

  final VoidCallback onComplete;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    key: const ValueKey('upgrade-celebration-overlay'),
    child: Stack(
      children: [
        const Positioned.fill(child: SafeArea(child: SuccessConfetti())),
        BetaLoginSuccess(message: '更新成功', onComplete: onComplete),
      ],
    ),
  );
}
