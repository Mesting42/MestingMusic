import 'package:flutter/material.dart';
import '../../../app/windows/desktop_page_motion.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/windows_desktop.dart';
import '../../../shared/widgets/beta_entrance_readiness.dart';
import '../../../shared/widgets/beta_root_tab_viewport.dart';
import '../../../shared/widgets/browse_presentation_activity.dart';
import '../discovery_startup_cache.dart';

/// The opaque platform selector owns this short presentation transaction.
/// Account publication still happens normally (including playback isolation),
/// while covered catalog roots wait for their cache and final visit identity.
/// Without the gate they mount for the new owner and then mount again when the
/// visit increments, starting duplicate layout/image/provider work offscreen.
class PlatformPresentationSwitch extends Notifier<bool> {
  final _holds = <Object>{};
  @override
  bool build() => false;

  void hold() => state = true;
  void release() => state = false;

  /// Each covered transition releases only its own hold, including when an
  /// earlier route completes after a later account transition has started.
  VoidCallback holdUntilReleased() {
    final token = Object();
    _holds.add(token);
    hold();
    return () {
      if (_holds.remove(token) && _holds.isEmpty) release();
    };
  }
}

final platformPresentationSwitchProvider =
    NotifierProvider<PlatformPresentationSwitch, bool>(
      PlatformPresentationSwitch.new,
    );

/// A visit is requested only by an explicit platform selection. Ordinary Tab
/// navigation retains its scroll state and never restarts this entrance.
class PlatformHomeVisit extends Notifier<int> {
  DiscoveryStartupCache? _lease;
  bool _pending = false;
  Animation<double>? _handoff;
  bool get pending => _pending;
  Animation<double>? get handoff => _handoff;

  @override
  int build() {
    ref.onDispose(() => _lease?.dispose());
    return 0;
  }

  void begin(DiscoveryStartupCache lease, {Animation<double>? handoff}) {
    _lease?.dispose();
    _lease = lease;
    _handoff = handoff;
    _pending = true;
    state++;
  }

  void complete(int visit, {void Function(void Function())? schedule}) {
    if (state != visit || !_pending) return;
    _pending = false;
    _handoff = null;
    // Existing frames are already available. Start optional refresh and cold
    // image preparation only after the destination's live entrance settles.
    _lease?.resume(schedule: schedule);
  }
}

final platformHomeVisitProvider = NotifierProvider<PlatformHomeVisit, int>(
  PlatformHomeVisit.new,
);

/// Presentation preparation is injectable separately from authentication and
/// navigation. Hosts exercise the real switch route without a device keystore
/// or disk/HTTP clients; production reuses its existing cache-only hydration.
final platformHomePreparationProvider =
    Provider<Future<DiscoveryStartupCache> Function(ProviderContainer)>(
      (ref) => (container) async {
        if (isWindowsDesktop) {
          // Cache hydration can outlive the account change. Always remove the
          // covered selector and let the destination own any outstanding reads.
          return await DiscoveryStartupCache.prepareForLaunch(
                container,
                storageReady: Future<void>.value(),
                prepareArtwork: false,
              ) ??
              DiscoveryStartupCache();
        }
        return DiscoveryStartupCache.prepare(
          container,
          includePlayback: false,
          prepareArtwork: false,
        );
      },
    );

/// One transform-driven entrance on the destination home. No opacity group or
/// screenshot surrounds live glass; hidden roots cannot start/finish the visit.
/// Its fresh PageStorage bucket also gives an explicit platform return the
/// requested default top, while Tab changes inside that visit stay retained.
class PlatformRootSurface extends ConsumerStatefulWidget {
  const PlatformRootSurface({
    required this.home,
    required this.child,
    super.key,
  });
  final bool home;
  final Widget child;
  @override
  ConsumerState<PlatformRootSurface> createState() =>
      _PlatformRootSurfaceState();
}

class _PlatformRootSurfaceState extends ConsumerState<PlatformRootSurface>
    with SingleTickerProviderStateMixin {
  final _storage = PageStorageBucket();
  final _activity = BrowsePresentationActivity();
  late final _visit = ref.read(platformHomeVisitProvider);
  late final _visits = ref.read(platformHomeVisitProvider.notifier);
  late final _entering = widget.home && _visits.pending;
  late final _handoff = _entering ? _visits.handoff : null;
  bool _handoffSettled = false;
  late final _motion = AnimationController(
    vsync: this,
    duration: Duration(milliseconds: isWindowsDesktop ? 240 : 360),
    value: _entering ? 0 : 1,
  )..addStatusListener(_status);
  bool _scheduled = false;

  void _status(AnimationStatus status) {
    if (status == AnimationStatus.completed && mounted) {
      _visits.complete(_visit, schedule: _activity.enqueue);
      setState(() {});
    }
  }

  void _handoffStatus(AnimationStatus status) {
    if (status == AnimationStatus.dismissed && mounted) {
      // Let the selector finish its last paint and overlay removal before
      // starting network revalidation, which may publish new shelf data.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _visits.complete(_visit, schedule: _activity.enqueue);
        setState(() => _handoffSettled = true);
      });
      WidgetsBinding.instance.ensureVisualUpdate();
    }
  }

  @override
  void initState() {
    super.initState();
    _handoff?.addStatusListener(_handoffStatus);
    if (_handoff?.isDismissed == true) {
      _handoffStatus(AnimationStatus.dismissed);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_entering ||
        _handoff != null ||
        _motion.value == 1 ||
        _scheduled ||
        !BetaTabVisibility.of(context) ||
        ModalRoute.isCurrentOf(context) == false) {
      return;
    }
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (!mounted || !BetaTabVisibility.of(context)) return;
      if (MediaQuery.disableAnimationsOf(context)) {
        _motion.value = 1;
      } else {
        _motion.forward();
      }
    });
  }

  @override
  void dispose() {
    _handoff?.removeStatusListener(_handoffStatus);
    // The shared-route path never reads the lazy controller. Creating it from
    // dispose would try to resolve TickerMode after the element deactivates.
    if (_handoff == null) _motion.dispose();
    _activity.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final handoff = _handoff;
    // When the platform selector supplies its own reverse animation, the
    // parent route already slides the whole destination back into place.
    // The root only gates optional work on that animation's actual endpoint.
    if (handoff != null) {
      return PageStorage(
        bucket: _storage,
        child: BetaEntranceReadiness(
          ready: _handoffSettled,
          child: BrowsePresentationBoundary(
            activity: _activity,
            child: RepaintBoundary(child: widget.child),
          ),
        ),
      );
    }
    final content = BrowsePresentationBoundary(
      activity: _activity,
      child: RepaintBoundary(child: widget.child),
    );
    return PageStorage(
      bucket: _storage,
      child: BetaEntranceReadiness(
        ready: _motion.value == 1,
        child: isWindowsDesktop
            ? DesktopPageMotion(animation: _motion, lift: 18, child: content)
            : ClipRect(
                child: SlideTransition(
                  position: _motion.drive(
                    Tween<Offset>(
                      begin: const Offset(.06, 0),
                      end: Offset.zero,
                    ).chain(CurveTween(curve: Curves.easeInOutCubic)),
                  ),
                  child: content,
                ),
              ),
      ),
    );
  }
}
