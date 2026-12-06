import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:video_player/video_player.dart';

import '../../../shared/widgets/artwork_image.dart';
import '../../../shared/widgets/beta_page_route_observer.dart';
import '../domain/kugou_profile_background.dart';

/// Profile videos are decoration. Their controller owns no music audio focus,
/// stays muted, and pauses when another page covers the profile or the app
/// leaves the foreground. The still image remains underneath while loading.
class KugouProfileBackgroundView extends StatefulWidget {
  const KugouProfileBackgroundView({
    required this.media,
    required this.fallback,
    required this.owner,
    super.key,
  });

  final KugouProfileBackground media;
  final String fallback;
  final String owner;

  @override
  State<KugouProfileBackgroundView> createState() =>
      _KugouProfileBackgroundViewState();
}

class _KugouProfileBackgroundViewState extends State<KugouProfileBackgroundView>
    with WidgetsBindingObserver {
  VideoPlayerController? _video;
  BetaPageRouteObserver? _routes;
  bool _foreground = true;
  bool _visible = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _foreground =
        WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    unawaited(_loadVideo());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final routes = BetaPageRouteObserver.maybeOf(context);
    if (_routes != routes) {
      _routes?.removeListener(_syncPlayback);
      _routes = routes;
      _routes?.addListener(_syncPlayback);
    }
    _visible = TickerMode.valuesOf(context).enabled;
    _syncPlayback();
  }

  @override
  void didUpdateWidget(covariant KugouProfileBackgroundView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.media.video != widget.media.video) {
      unawaited(_loadVideo());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _syncPlayback();
  }

  void _syncPlayback() {
    final controller = _video;
    if (!mounted || controller == null || !controller.value.isInitialized) {
      return;
    }
    final play =
        _foreground && _visible && (ModalRoute.of(context)?.isCurrent ?? true);
    unawaited(_setPlayback(controller, play));
  }

  Future<void> _setPlayback(VideoPlayerController controller, bool play) async {
    try {
      await (play ? controller.play() : controller.pause());
    } on Object {
      // A decoder may disappear while the page or app changes visibility.
      // The music session continues independently of decorative media.
    }
  }

  Future<void> _loadVideo() async {
    final previous = _video;
    _video = null;
    unawaited(previous?.dispose() ?? Future<void>.value());
    final uri = Uri.tryParse(widget.media.video);
    if (uri == null || !uri.hasAuthority || uri.path.isEmpty) return;
    final controller = VideoPlayerController.networkUrl(
      uri,
      videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
    );
    _video = controller;
    try {
      // Set the value before initialize so video_player's initial platform
      // volume application is also muted, before any frame can start playing.
      await controller.setVolume(0);
      await controller.initialize();
      if (!mounted || _video != controller) return;
      await controller.setVolume(0);
      await controller.setLooping(true);
      if (!mounted || _video != controller) return;
      setState(() {});
      _syncPlayback();
    } on Object {
      // CDN/network/decoder errors keep the profile's existing still cover.
      if (_video == controller) {
        _video = null;
        await controller.dispose();
        if (mounted) setState(() {});
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _routes?.removeListener(_syncPlayback);
    final controller = _video;
    _video = null;
    unawaited(controller?.dispose() ?? Future<void>.value());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final image = widget.media.image.isEmpty
        ? widget.fallback
        : widget.media.image;
    final controller = _video;
    return Stack(
      fit: StackFit.expand,
      children: [
        if (image.isNotEmpty)
          ArtworkImage(uri: image, frameOwner: 'kugou-profile:${widget.owner}'),
        if (controller != null && controller.value.isInitialized)
          ClipRect(
            child: FittedBox(
              fit: BoxFit.cover,
              child: SizedBox(
                width: controller.value.size.width,
                height: controller.value.size.height,
                child: VideoPlayer(controller),
              ),
            ),
          ),
      ],
    );
  }
}
