import '../../../core/platform/windows_desktop.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/persistence/app_preferences.dart';
import '../../../core/platform/distribution_channel.dart';
import '../../auth/beta_entry_flow.dart';
import '../../auth/presentation/first_launch_auth_coordinator.dart';
import '../../legal/presentation/disclaimer_dialog.dart';
import '../app_update_providers.dart';
import '../data/release_notes_receipt.dart';
import '../data/upgrade_celebration_receipt.dart';
import '../domain/app_update_models.dart';
import '../domain/release_history.dart';
import 'app_update_sheet.dart';
import 'release_notes_sheet.dart';
import 'upgrade_celebration.dart';

class AppUpdateCoordinator extends ConsumerStatefulWidget {
  const AppUpdateCoordinator({
    required this.child,
    this.navigatorKey,
    super.key,
  });
  final Widget child;
  final GlobalKey<NavigatorState>? navigatorKey;
  @override
  ConsumerState<AppUpdateCoordinator> createState() =>
      _AppUpdateCoordinatorState();
}

/// Checks only after entry is complete. Foreground probes are throttled and
/// never replace the active controller/download. Public updates need no login.
class _AppUpdateCoordinatorState extends ConsumerState<AppUpdateCoordinator>
    with WidgetsBindingObserver {
  bool _scheduled = false;
  bool _presenting = false;
  bool _notesChecked = false;
  bool _celebratedThisLaunch = false;
  AppVersionInfo? _celebration;
  bool _foreground = true;
  DateTime? _lastCheck;

  @override
  void initState() {
    super.initState();
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _foreground = lifecycle == null || lifecycle == AppLifecycleState.resumed;
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _scheduleCheck());
  }

  bool _eligible() {
    // Entry keeps the routed app mounted offstage while credentials restore.
    // Its TickerMode is the visible-state boundary, even when the saved entry
    // flag is already true. A timer alone cannot prove that a HUD was seen.
    if (!_foreground || !TickerMode.valuesOf(context).enabled) return false;
    if (DistributionChannel.isBeta) {
      final stage = ref.read(betaEntryFlowProvider);
      return stage == BetaEntryStage.idle || stage == BetaEntryStage.app;
    }
    final preferences = ref.read(sharedPreferencesProvider);
    return preferences.getBool(firstLaunchAuthCompletedPreferenceKey) == true &&
        hasAcceptedLegalDocuments(preferences);
  }

  void _scheduleCheck() {
    if (!mounted ||
        _scheduled ||
        _presenting ||
        _celebration != null ||
        !_eligible()) {
      return;
    }
    final notesPending =
        ref.read(autoInstalledReleaseNotesEnabledProvider) && !_notesChecked;
    if (!notesPending &&
        (!ref.read(autoAppUpdateChecksEnabledProvider) || _checkThrottled)) {
      return;
    }
    _scheduled = true;
    unawaited(_checkAfterLaunch());
  }

  bool get _checkThrottled =>
      _lastCheck != null &&
      DateTime.now().difference(_lastCheck!) < const Duration(minutes: 15);

  // MaterialApp.builder is above its Router's Navigator. Resolve the injected
  // root overlay instead of attempting to present from that ancestor context.
  BuildContext? get _presentationContext =>
      widget.navigatorKey?.currentState?.overlay?.context ??
      (Navigator.maybeOf(context) != null ? context : null);

  Future<void> _showInstalledNotes() async {
    if (_notesChecked || !ref.read(autoInstalledReleaseNotesEnabledProvider)) {
      return;
    }
    try {
      final installed = await ref.read(appVersionProvider.future);
      if (!mounted || !_eligible()) return;
      final notes = notesForMusicVersion(installed.versionName);
      final receipt = ReleaseNotesReceipt(ref.read(sharedPreferencesProvider));
      // An installed upgrade already has its own success HUD. Recording this
      // build also keeps the notes from surfacing on a later foreground entry.
      if (installed.isUpgradedInstall && !isWindowsDesktop) {
        if (!receipt.hasSeen(installed)) await receipt.acknowledge(installed);
        _notesChecked = true;
        return;
      }
      if (notes.isEmpty || receipt.hasSeen(installed)) {
        _notesChecked = true;
        return;
      }
      final presentation = _presentationContext;
      if (presentation == null || !presentation.mounted) return;
      _presenting = true;
      try {
        await showMusicReleaseNotes(
          presentation,
          version: installed.versionName,
          notes: notes,
        );
        if (!mounted) return;
        await receipt.acknowledge(installed);
        _notesChecked = true;
      } finally {
        _presenting = false;
      }
    } catch (_) {
      // Reading or saving local metadata can be retried on a later foreground
      // launch. It must never block playback or remote update discovery.
    }
  }

  Future<void> _acknowledgeUpgrade(
    AppVersionInfo installed, {
    bool celebrated = false,
  }) async {
    try {
      final preferences = ref.read(sharedPreferencesProvider);
      await UpgradeCelebrationReceipt(preferences).acknowledge(installed);
      // Windows shows the installed release notes after its success message.
      if (!isWindowsDesktop &&
          (celebrated || installed.isUpgradedInstall) &&
          mounted &&
          ref.read(autoInstalledReleaseNotesEnabledProvider)) {
        final notes = ReleaseNotesReceipt(preferences);
        if (!notes.hasSeen(installed)) await notes.acknowledge(installed);
        _notesChecked = true;
      }
    } catch (_) {
      // A failed receipt write leaves the next launch eligible to retry.
    }
  }

  void _finishCelebration() {
    if (!mounted) return;
    final installed = _celebration;
    final visible = _eligible();
    setState(() {
      _celebration = null;
      if (!visible) _celebratedThisLaunch = false;
    });
    // Persist only after the visible HUD finishes. An offstage or interrupted
    // launch retains the opportunity to show the whole success and burst.
    if (visible && installed != null) {
      unawaited(_acknowledgeUpgrade(installed, celebrated: true));
    }
    _scheduleCheck();
  }

  void _considerCelebration(
    AppVersionInfo installed, {
    bool duringBuild = false,
  }) {
    if (_celebratedThisLaunch || !_eligible()) return;
    _celebratedThisLaunch = true;
    final preferences = ref.read(sharedPreferencesProvider);
    final receipt = UpgradeCelebrationReceipt(preferences);
    if (receipt.shouldCelebrate(installed)) {
      if (duringBuild) {
        _celebration = installed;
      } else if (mounted) {
        setState(() => _celebration = installed);
      }
    } else {
      // Fresh installs establish the version baseline without a celebration.
      unawaited(_acknowledgeUpgrade(installed));
    }
  }

  Future<void> _checkAfterLaunch() async {
    try {
      await Future<void>.delayed(const Duration(milliseconds: 1800));
      if (!mounted || !_eligible() || _celebration != null) return;
      final installed = await ref.read(appVersionProvider.future);
      if (!mounted || !_eligible() || _celebration != null) return;
      _considerCelebration(installed);
      if (_celebration != null) return;
      await _showInstalledNotes();
      if (!mounted ||
          !_eligible() ||
          _celebration != null ||
          !ref.read(autoAppUpdateChecksEnabledProvider) ||
          _checkThrottled) {
        return;
      }
      _lastCheck = DateTime.now();
      final result = await ref
          .read(appUpdateControllerProvider.notifier)
          .check();
      if (!mounted ||
          !_eligible() ||
          _celebration != null ||
          result == null ||
          !result.updateAvailable ||
          _presenting) {
        return;
      }
      _presenting = true;
      try {
        final presentation = _presentationContext;
        if (presentation != null && presentation.mounted) {
          await showAppUpdateSheet(presentation);
        }
      } finally {
        _presenting = false;
      }
    } finally {
      _scheduled = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    // Remove an interrupted animation immediately so its wall-time dismissal
    // cannot consume an unseen success while the process is in background.
    setState(() {
      if (!_foreground && _celebration != null) {
        _celebration = null;
        _celebratedThisLaunch = false;
      }
    });
    if (_foreground) {
      _scheduleCheck();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (DistributionChannel.isBeta) {
      ref.watch(betaEntryFlowProvider);
      ref.listen(betaEntryFlowProvider, (_, next) {
        if (next == BetaEntryStage.app) _scheduleCheck();
      });
    }
    final installed = ref.watch(
      appVersionProvider.select((value) => value.value),
    );
    if (_celebration != null && !_eligible()) {
      _celebration = null;
      _celebratedThisLaunch = false;
    }
    if (!_celebratedThisLaunch && installed != null && _eligible()) {
      _considerCelebration(installed, duringBuild: true);
    }
    // Keep the same child slot before, during and after the upgrade animation.
    // The routed discovery surface and its live glass retain their state.
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        if (_celebration != null)
          UpgradeCelebration(onComplete: _finishCelebration),
      ],
    );
  }
}
