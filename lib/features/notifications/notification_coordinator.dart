import 'dart:async';
import 'music_entry_dispatcher.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/router/app_router.dart';
import '../../core/persistence/app_preferences.dart';
import '../../core/platform/windows_desktop.dart';
import '../../shared/widgets/beta_page_motion.dart';
import '../auth/beta_entry_back_state.dart';
import '../auth/beta_entry_flow.dart';
import '../kugou_together/kugou_friend_listen_controller.dart';
import '../kugou_together/kugou_friend_listen_page.dart';
import '../kugou_together/kugou_friend_listen_repository.dart';
import '../legal/presentation/disclaimer_dialog.dart';
import '../music_platform/domain/platform_session.dart';
import '../music_platform/music_platform_providers.dart';
import '../music_platform/netease/messages/netease_messages_repository.dart';
import '../music_platform/netease/together/netease_together_page.dart';
import '../music_platform/netease/together/desktop_netease_together_room.dart';
import '../music_platform/netease/together/together_invitation.dart';
import '../music_platform/presentation/together_invitation_card.dart';
import '../music_platform/data/kugou_message_center_store.dart';
import '../music_platform/retained_kugou_scope.dart';
import 'notification_bridge.dart';
import 'notification_models.dart';
import 'notification_runner.dart';
import 'notification_sources.dart';
import 'notification_target.dart';
import 'kugou_foreground_push.dart';

final musicNoticeRevision = ValueNotifier<int>(0);

/// The shell owns foreground lifetime; the native scheduler owns background
/// lifetime. Entry requests remain queued through account restore and onboarding
/// and are acknowledged only after their actual destination has been selected.
class MusicNotificationCoordinator extends ConsumerStatefulWidget {
  const MusicNotificationCoordinator({
    required this.child,
    this.bridge = const MusicNotificationBridge(),
    this.invitationFeed = readKugouInvitationFeed,
    this.messageFeed = readKugouForegroundMessages,
    this.enableForegroundPush = true,
    this.pushFactory = KugouForegroundPush.new,
    super.key,
  });
  final Widget child;
  final MusicNotificationBridge bridge;
  final Future<NoticeFeed> Function(NoticeAccount account) invitationFeed;
  final Future<NoticeFeed> Function(NoticeAccount account, String cursor)
  messageFeed;
  final bool enableForegroundPush;
  final KugouForegroundPush Function({
    required PlatformSession owner,
    required Future<Map<String, dynamic>> Function() device,
    required bool Function() isCurrent,
    required Future<void> Function(List<Map<String, dynamic>> rows) deliver,
  })
  pushFactory;
  @override
  ConsumerState<MusicNotificationCoordinator> createState() =>
      _NoticeCoordinatorState();
}

class _NoticeCoordinatorState
    extends ConsumerState<MusicNotificationCoordinator>
    with WidgetsBindingObserver {
  MusicNotificationBridge get bridge => widget.bridge;
  bool get _supportsForeground => bridge.supported || isWindowsDesktop;
  Timer? timer, invitationTimer;
  bool checkingInvitations = false, invitationOpen = false;
  bool _readingWindowsInbox = false;
  VoidCallback? _dismissInvitation;
  String _messageScope = '', _messageCursor = '';
  KugouForegroundPush? _push;
  KugouForegroundPush? _conceptPush;
  PlatformSession? _pushOwner;
  bool _invitationRerun = false;
  bool polling = false, rerun = false, loginOpened = false;
  late final entries = MusicEntryDispatcher(
    peek: () async {
      final raw = await bridge.call<String>('entry');
      return raw == null ? null : noticeMap(raw);
    },
    prepare: _prepareEntry,
    navigate: appRouter.go,
    acknowledge: (id) => bridge.call<void>('acknowledge', {'id': id}),
    active: () => mounted,
  );

  @override
  void initState() {
    super.initState();
    if (!_supportsForeground) return;
    WidgetsBinding.instance.addObserver(this);
    if (bridge.supported) {
      MusicNoticeRunner.installCredentialGuard();
      MusicNotificationBridge.channel.setMethodCallHandler((call) async {
        if (call.method == 'entryAvailable') await _entry();
      });
      timer = Timer.periodic(const Duration(seconds: 30), (_) => _wake());
    }
    invitationTimer = Timer.periodic(const Duration(seconds: 8), (_) {
      unawaited(_checkInvitations());
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _wake();
      unawaited(_checkInvitations());
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (appWindowCanAnimate(state)) {
      _wake();
      unawaited(_checkInvitations());
    } else {
      _dismissInvitation?.call();
    }
    // Keep the same authenticated connection while the process remains alive
    // in the background. Closing it for inactive/paused discarded messages
    // while the notification shade or another application was on screen.
    _updatePush();
  }

  void _wake() {
    if (!mounted || !_supportsForeground) return;
    if (bridge.supported) unawaited(_entry());
    if (WidgetsBinding.instance.lifecycleState != null &&
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    if (polling) {
      rerun = true;
      return;
    }
    final prefs = ref.read(sharedPreferencesProvider);
    if (prefs.getBool(disclaimerAcceptedPreferenceKey) != true) return;
    if (_canPresentInvitation) {
      // Warm the account-scoped room controller at startup even when there are
      // no invitation events. A retained room must not depend on opening inbox.
      ref.read(kugouFriendListenControllerProvider);
    }
    if (bridge.supported) unawaited(_poll());
  }

  Future<void> _poll() async {
    polling = true;
    try {
      // Permission is requested once, after a real retained account exists.
      // A rejection remains a system choice; settings exposes a manual action.
      final prefs = ref.read(sharedPreferencesProvider);
      if (prefs.getBool('mesting_notice_permission_prompted_v1') != true) {
        var account = false;
        for (final platform in noticePlatforms) {
          try {
            account |= await readNoticeAccount(platform) != null;
          } on Object {
            /* Unknown storage stays unknown. */
          }
        }
        if (account &&
            mounted &&
            ref.read(betaEntryBackStateProvider).canHandlePop == null) {
          await prefs.setBool('mesting_notice_permission_prompted_v1', true);
          await bridge.call<bool>('permission');
        }
      }
      // Suppress the system invitation banner only while this selected
      // account can present the in-app dialog. Other retained platforms keep
      // their existing Android notification route.
      await MusicNoticeRunner(
        bridge: bridge,
        foreground:
            ref.read(platformAccountProvider).value?.platform ==
            MusicPlatform.kugou,
      ).poll();
      musicNoticeRevision.value++;
    } on Object {
      /* Native status remains available from notification settings. */
    } finally {
      polling = false;
      if (rerun && mounted) {
        rerun = false;
        _wake();
      }
    }
  }

  bool get _canReceiveMessages =>
      mounted &&
      !const {
        BetaEntryStage.welcome,
        BetaEntryStage.guide,
        BetaEntryStage.success,
      }.contains(ref.read(betaEntryFlowProvider)) &&
      // Restored users can already be inside the app while an old completion
      // flag is false. The visible entry stage owns presentation eligibility.
      ref.read(betaEntryBackStateProvider).canHandlePop == null &&
      ref
              .read(sharedPreferencesProvider)
              .getBool(disclaimerAcceptedPreferenceKey) ==
          true;

  // Windows reports inactive for a visible window when another window has
  // keyboard focus. Only a hidden or paused window should suppress the card.
  bool get _canPresentInvitation =>
      _canReceiveMessages &&
      appWindowCanAnimate(WidgetsBinding.instance.lifecycleState);

  Future<void> _publishPrivateMessages(
    NoticeAccount account,
    List<Map<String, dynamic>> rows,
  ) async {
    // Desktop persists these rows in its message-center store before delivery.
    // Only Android has a second delivery path via its native scheduler.
    if (!bridge.supported) return;
    final accepted = await MusicNoticeRunner(bridge: bridge).receiveKugouRows(
      account,
      rows,
      isCurrent: () =>
          _canReceiveMessages && _invitationAccountIsCurrent(account),
    );
    if (!accepted && _invitationAccountIsCurrent(account)) {
      throw const FormatException('Message notification persistence failed');
    }
  }

  // Private messages must keep syncing while an invitation is visible or
  // when Windows reports an inactive window. The dialog owns only navigation.
  Future<void> _keepWindowsInboxCurrent() async {
    if (_readingWindowsInbox || !_canReceiveMessages) return;
    final owner = ref.read(platformAccountProvider).value;
    if (owner == null || owner.platform != MusicPlatform.kugou) return;
    _readingWindowsInbox = true;
    final account = NoticeAccount(owner);
    try {
      if (_messageScope != account.scope) {
        _messageScope = account.scope;
        _messageCursor = '';
      }
      final history = ref.read(kugouMessageCenterStoreProvider(owner.ownerId));
      await Future.wait([
        history.synchronize(maxPages: 1),
        _readLiveMessages(account, history),
      ]);
    } finally {
      _readingWindowsInbox = false;
    }
  }

  Future<void> _readLiveMessages(
    NoticeAccount account,
    KugouMessageCenterStore history,
  ) async {
    try {
      final feed = await widget.messageFeed(account, _messageCursor);
      if (!_invitationAccountIsCurrent(account)) return;
      await history.mergeReceived(feed.kugouRows);
      if (!_invitationAccountIsCurrent(account) ||
          history.storageError.isNotEmpty) {
        return;
      }
      await _publishPrivateMessages(account, feed.kugouRows);
      if (!_invitationAccountIsCurrent(account)) return;
      _messageCursor = feed.cursor;
    } on Object {
      // Keep the last committed position until the next successful poll.
    }
  }

  Future<void> _checkInvitations() async {
    if (!mounted) return;
    _updatePush();
    if (isWindowsDesktop) unawaited(_keepWindowsInboxCurrent());
    if (!_canPresentInvitation || checkingInvitations || invitationOpen) return;
    final owner = ref.read(platformAccountProvider).value;
    if (owner?.platform == MusicPlatform.netease) {
      await _checkNeteaseInvitations(owner!);
      return;
    }
    if (owner == null || owner.platform != MusicPlatform.kugou) return;
    final account = NoticeAccount(owner);
    final preferences = ref.read(sharedPreferencesProvider);
    final seenKey = 'kugou-together-seen:${account.scope}';
    final seen = preferences.getStringList(seenKey);
    // Preferences store newest first; the set keeps insertion order while new
    // receipts are appended, so trimming below always retains the newest IDs.
    final seenIds = (seen ?? const <String>[]).reversed.toSet();
    checkingInvitations = true;
    try {
      if (_messageScope != account.scope) {
        _messageScope = account.scope;
        _messageCursor = '';
      }
      final history = ref.read(kugouMessageCenterStoreProvider(owner.ownerId));
      final events = parseKugouInvitationFeed({
        'list': await history.togetherRoomHints(),
      }, owner.userId).events.toList();

      Future<void> tagHistory() async {
        try {
          final feed = await widget.invitationFeed(account);
          if (!_invitationAccountIsCurrent(account)) return;
          await history.mergeReceived(feed.kugouRows);
          events.addAll(feed.events);
        } on Object {
          // Accepted pull/poll rows remain available when tag history fails.
        }
      }

      // A just-persisted realtime invitation can be presented immediately.
      // Recovery reads may take a full network timeout and run on the next
      // periodic pass once these candidates have been consumed.
      if (!events.any((event) => !seenIds.contains(event.id))) {
        await Future.wait([
          if (!isWindowsDesktop) history.synchronize(maxPages: 1),
          if (!isWindowsDesktop) _readLiveMessages(account, history),
          tagHistory(),
        ]);
      }
      events.addAll(
        parseKugouInvitationFeed({
          'list': await history.togetherRoomHints(),
        }, owner.userId).events,
      );
      if (!_canPresentInvitation) return;
      if (!_invitationAccountIsCurrent(account)) return;
      final unique = <String, MusicNotice>{
        for (final event in events)
          if (!seenIds.contains(event.id)) event.id: event,
      };
      final ordered = unique.values.toList()
        ..sort((a, b) => b.time.compareTo(a.time));
      final controller = ref.read(kugouFriendListenControllerProvider);
      if (controller == null) return;
      final rawInvitations = await history.togetherRoomHints();
      for (final event in ordered) {
        final target = event.target;
        if (target == null) continue;
        // Navigation extras keep only room identity. Display metadata is read
        // from the account's accepted 3011 record, never from a public URL.
        final matching = rawInvitations.where(
          (row) => event.id.endsWith(':${row['msgid']}'),
        );
        final invitation =
            matching
                .map(KugouFriendInvitation.decode)
                .nonNulls
                .where(
                  (invite) =>
                      '${invite.roomId}' == target.roomId &&
                      invite.eventId == target.eventId,
                )
                .firstOrNull ??
            KugouFriendInvitation.fromTarget(target);
        if (invitation == null) continue;
        final host = await controller.repository.invitationHost(invitation);
        if (!_canPresentInvitation ||
            !_invitationAccountIsCurrent(account) ||
            !identical(
              controller,
              ref.read(kugouFriendListenControllerProvider),
            )) {
          return;
        }
        Future<void> remember() async {
          seenIds.add(event.id);
          await preferences.setStringList(
            seenKey,
            seenIds.toList().reversed.take(120).toList(),
          );
        }

        if (host == null) {
          // An explicitly closed/replaced room cannot be joined. Retire only
          // this record so an older stale entry cannot starve another invite.
          await remember();
          continue;
        }
        await _showInvitation(
          account,
          invitation,
          event.title,
          onPresented: remember,
        );
        break;
      }
    } on Object {
      // The next active poll retries. History remains available in the inbox.
    } finally {
      checkingInvitations = false;
      if (_invitationRerun && mounted) {
        _invitationRerun = false;
        unawaited(_checkInvitations());
      }
    }
  }

  bool _invitationAccountIsCurrent(NoticeAccount account) {
    if (!mounted) return false;
    final current = ref.read(platformAccountProvider).value;
    return current != null &&
        NoticeAccount(current).scope == account.scope &&
        current.kugouBiCredential == account.identity.kugouBiCredential;
  }

  void _updatePush() {
    final owner = ref.read(platformAccountProvider).value;
    final allowed =
        widget.enableForegroundPush &&
        _supportsForeground &&
        _canReceiveMessages &&
        owner?.platform == MusicPlatform.kugou;
    final previous = _pushOwner;
    if (allowed &&
        previous != null &&
        previous.ownerId == owner!.ownerId &&
        previous.token == owner.token &&
        previous.kugouStandardToken == owner.kugouStandardToken &&
        previous.kugouBiCredential == owner.kugouBiCredential) {
      return;
    }
    _push?.close();
    _conceptPush?.close();
    _push = null;
    _conceptPush = null;
    _pushOwner = null;
    if (!allowed || owner == null) return;
    final account = NoticeAccount(owner);
    final history = ref.read(kugouMessageCenterStoreProvider(owner.ownerId));
    _pushOwner = owner;
    KugouForegroundPush connectionFor(PlatformSession transportOwner) =>
        widget.pushFactory(
          owner: transportOwner,
          device: readKugouNoticeDevice,
          isCurrent: () =>
              _canReceiveMessages && _invitationAccountIsCurrent(account),
          deliver: (rows) async {
            if (!_invitationAccountIsCurrent(account)) return;
            await history.mergeReceived(rows);
            if (history.storageError.isNotEmpty) {
              throw const FormatException(
                'Realtime history persistence failed',
              );
            }
            if (!_invitationAccountIsCurrent(account)) return;
            await _publishPrivateMessages(account, rows);
            if (!_invitationAccountIsCurrent(account)) return;
            musicNoticeRevision.value++;
            if (checkingInvitations) {
              _invitationRerun = true;
            } else {
              unawaited(_checkInvitations());
            }
          },
        );
    _push = connectionFor(owner);
    unawaited(_push!.start());
    if (owner.kugouAppId == 1005) {
      // The process and account guards still refer to the selected owner.
      // Only the wire identity differs; logout closes both sockets together.
      _conceptPush = connectionFor(kugouConceptMessageIdentity(owner));
      unawaited(_conceptPush!.start());
    }
  }

  Future<void> _checkNeteaseInvitations(PlatformSession owner) async {
    final repository = ref.read(neteaseMessagesRepositoryProvider);
    final credential = repository.music.credential;
    if (credential == null) return;
    bool current() {
      if (!_canPresentInvitation) return false;
      final account = ref.read(platformAccountProvider).value;
      return account?.platform == MusicPlatform.netease &&
          account?.ownerId == owner.ownerId &&
          identical(ref.read(neteaseMessagesRepositoryProvider), repository) &&
          repository.music.api.session?.credentialId == credential;
    }

    final preferences = ref.read(sharedPreferencesProvider);
    final seenKey = 'netease-together-seen:${NoticeAccount(owner).scope}';
    final seen = (preferences.getStringList(seenKey) ?? <String>[]).toSet();
    checkingInvitations = true;
    try {
      final conversations = await repository.peekConversations();
      if (!current()) return;
      final cutoff = DateTime.now().subtract(const Duration(minutes: 3));
      final recent = conversations
          .where((row) => row.unread > 0 && row.last.time.isAfter(cutoff))
          .toList();
      final messages = <NeteaseChatMessage>[for (final row in recent) row.last];
      final extra = await Future.wait([
        for (final row
            in recent
                .where(
                  (row) =>
                      row.unread > 1 && row.last.togetherInvitationText == null,
                )
                .take(3))
          repository
              .history(row.peer.id)
              .timeout(const Duration(seconds: 2))
              .catchError((Object _) => <NeteaseChatMessage>[]),
      ]);
      if (!current()) return;
      messages.addAll(extra.expand((rows) => rows));
      messages.sort((left, right) => right.time.compareTo(left.time));
      for (final message in messages) {
        final link = message.togetherInvitationText;
        final invite = NeteaseTogetherInvitation.parse(link ?? '');
        final id =
            '${message.id}:${invite?.room}:${message.time.millisecondsSinceEpoch}';
        if (invite == null ||
            invite.inviter == owner.userId ||
            invite.inviter != message.from.id ||
            seen.contains(id) ||
            !message.time.isAfter(cutoff) ||
            repository.reads.includes(message.from.id, message.time)) {
          continue;
        }
        final context = appRootNavigatorKey.currentState?.overlay?.context;
        if (context == null || !context.mounted) return;
        final track = repository.invitationTrack(invite.songId);
        final joined = await _presentInvitation(
          current: current,
          builder: (close, join) => FutureBuilder(
            future: track,
            builder: (_, snapshot) => TogetherInvitationBanner(
              platform: '网易云音乐',
              title: '${message.from.name}邀请你一起听',
              song: snapshot.data?.title ?? message.togetherSongTitle,
              cover: snapshot.data?.coverAsset ?? '',
              artist: snapshot.data?.artist ?? '',
              onClose: close,
              onJoin: join,
            ),
          ),
          onPresented: () async {
            seen.add(id);
            await preferences.setStringList(
              seenKey,
              seen.toList().reversed.take(120).toList(),
            );
          },
        );
        if (joined && current() && context.mounted) {
          if (isWindowsDesktop) {
            unawaited(
              acceptDesktopNeteaseTogetherInvitation(context, ref, link!),
            );
          } else {
            unawaited(
              Navigator.of(context).push<void>(
                betaContentRoute<void>(NeteaseTogetherPage(invitation: link)),
              ),
            );
          }
        }
        break;
      }
    } on Exception {
      // The inbox remains independently readable and the next poll retries.
    } finally {
      checkingInvitations = false;
    }
  }

  Future<bool> _presentInvitation({
    required bool Function() current,
    required Widget Function(VoidCallback close, VoidCallback join) builder,
    required Future<void> Function() onPresented,
  }) async {
    final overlay = appRootNavigatorKey.currentState?.overlay;
    if (overlay == null || !current() || invitationOpen) return false;
    final result = Completer<bool>();
    late final OverlayEntry entry;
    Timer? timeout;
    var presented = false;
    void markPresented() {
      if (presented || result.isCompleted || !entry.mounted || !current()) {
        return;
      }
      presented = true;
      unawaited(onPresented().catchError((Object _) {}));
    }

    void finish(bool join) {
      if (result.isCompleted) return;
      timeout?.cancel();
      entry.remove();
      entry.dispose();
      result.complete(join);
    }

    void close() => finish(false);
    void respond(bool join) {
      markPresented();
      finish(join);
    }

    entry = OverlayEntry(
      builder: (context) => Positioned(
        top: 0,
        left: 0,
        right: 0,
        child: SafeArea(
          bottom: false,
          child: Padding(
            padding: EdgeInsets.fromLTRB(12, isWindowsDesktop ? 44 : 8, 12, 0),
            child: Align(
              alignment: Alignment.topCenter,
              heightFactor: 1,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440),
                child: TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0, end: 1),
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  onEnd: markPresented,
                  child: builder(() => respond(false), () => respond(true)),
                  builder: (context, progress, child) => Transform.translate(
                    offset: Offset(0, -10 * (1 - progress)),
                    child: Opacity(opacity: progress, child: child),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    invitationOpen = true;
    _dismissInvitation = close;
    overlay.insert(entry);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!entry.mounted || !current()) {
        close();
        return;
      }
      // Reduced-motion mode presents at full opacity on the first frame.
      if (MediaQuery.disableAnimationsOf(overlay.context)) markPresented();
    });
    timeout = Timer(const Duration(seconds: 15), close);
    try {
      return await result.future;
    } finally {
      invitationOpen = false;
      if (identical(_dismissInvitation, close)) _dismissInvitation = null;
    }
  }

  Future<void> _showInvitation(
    NoticeAccount account,
    KugouFriendInvitation invitation,
    String title, {
    required Future<void> Function() onPresented,
  }) async {
    final context = appRootNavigatorKey.currentState?.overlay?.context;
    if (context == null || !context.mounted) return;
    final preview = ref
        .read(kugouFriendListenControllerProvider)
        ?.repository
        .invitationPreview(invitation);
    final join = await _presentInvitation(
      current: () =>
          _canPresentInvitation && _invitationAccountIsCurrent(account),
      onPresented: onPresented,
      builder: (close, join) => FutureBuilder<KugouFriendInvitation>(
        future: preview,
        builder: (context, snapshot) {
          final item = snapshot.data ?? invitation;
          return TogetherInvitationBanner(
            platform: '酷狗音乐',
            title: title,
            song: item.song,
            cover: item.cover,
            artist: item.artist,
            onClose: close,
            onJoin: join,
          );
        },
      ),
    );
    if (!_canPresentInvitation || !join || !context.mounted) return;
    final controller = ref.read(kugouFriendListenControllerProvider);
    if (controller == null ||
        NoticeAccount(controller.repository.owner).scope != account.scope) {
      return;
    }
    await joinKugouFriendInvitation(context, ref, account.identity, invitation);
  }

  Future<void> _entry() async {
    if (!mounted || !bridge.supported) return;
    final stage = ref.read(betaEntryFlowProvider);
    if (ref.read(betaEntryBackStateProvider).canHandlePop != null ||
        stage == BetaEntryStage.welcome ||
        stage == BetaEntryStage.guide ||
        stage == BetaEntryStage.success) {
      return;
    }
    final prefs = ref.read(sharedPreferencesProvider);
    if (prefs.getBool(disclaimerAcceptedPreferenceKey) != true ||
        prefs.getBool(BetaEntryFlow.completedKey) != true &&
            stage != BetaEntryStage.app) {
      return;
    }
    try {
      await entries.dispatch();
    } on Object {
      /* Keep the queued request for recovery. */
    }
  }

  Future<String?> _prepareEntry(Map<String, dynamic> entry) async {
    if (!mounted) return null;
    final route = musicEntryRoute(entry);
    if (route == null) {
      await bridge.call<void>('acknowledge', {'id': entry['id']});
      return null;
    }
    final current = await ref.read(platformAccountProvider.future);
    if (!mounted) return null;
    final currentPlatform = current?.platform;
    final name = entry['action'] == 'notifications'
        ? '${entry['platform']}'
        : currentPlatform == MusicPlatform.netease ||
              currentPlatform == MusicPlatform.kugou
        ? currentPlatform!.name
        : await bridge.call<String>('lastPlatform');
    final platform = name == 'netease'
        ? MusicPlatform.netease
        : MusicPlatform.kugou;
    if (entry['action'] == 'notifications' &&
        (await readNoticeAccount(platform))?.scope != entry['scope']) {
      await bridge.call<void>('acknowledge', {'id': entry['id']});
      return null;
    }
    if (current?.platform != platform) {
      final controller = ref.read(platformAccountProvider.notifier);
      final retained = await controller.retainedIdentity(platform);
      if (retained == null) {
        if (!loginOpened) {
          loginOpened = true;
          appRouter.go(
            Uri(path: '/auth', queryParameters: {'redirect': route}).toString(),
          );
        }
        return null;
      }
      await controller.switchPlatform(platform);
    }
    if (!mounted) return null;
    // A login can change while switching the visible platform. Verify the
    // original notification's retained scope once more before navigation.
    if (entry['action'] == 'notifications' &&
        (await readNoticeAccount(platform))?.scope != entry['scope']) {
      return null;
    }
    loginOpened = false;
    return route;
  }

  @override
  Widget build(BuildContext context) {
    if (!_supportsForeground) return widget.child;
    ref.listen(platformAccountProvider, (previous, next) {
      if (previous?.value?.token != next.value?.token ||
          previous?.value?.ownerId != next.value?.ownerId) {
        _dismissInvitation?.call();
      }
      final platform = next.isLoading ? null : next.value?.platform;
      if (bridge.supported &&
          (platform == MusicPlatform.netease ||
              platform == MusicPlatform.kugou)) {
        unawaited(
          bridge.call<String>('lastPlatform', {'platform': platform!.name}),
        );
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _wake();
        unawaited(_checkInvitations());
      });
    });
    ref.listen(retainedKugouMutationProvider, (_, _) => _wake());
    ref.listen(retainedNeteaseEpochProvider, (_, _) => _wake());
    ref.listen(
      betaEntryFlowProvider,
      (_, _) => WidgetsBinding.instance.addPostFrameCallback((_) {
        _wake();
        unawaited(_checkInvitations());
      }),
    );
    return widget.child;
  }

  @override
  void dispose() {
    _dismissInvitation?.call();
    _push?.close();
    _conceptPush?.close();
    timer?.cancel();
    invitationTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    if (bridge.supported) {
      MusicNotificationBridge.channel.setMethodCallHandler(null);
    }
    super.dispose();
  }
}

/// Pure allowlist, also exercised without Android. Native extras cannot request
/// arbitrary router paths, web URLs, or account-changing commands.
String? musicEntryRoute(Map<String, dynamic> entry) =>
    switch (entry['action']) {
      'favorites' => '/music/library?view=favorites',
      'recognize' => '/music/recognize',
      'search' => '/music/search',
      'notifications' when ['netease', 'kugou'].contains(entry['platform']) =>
        noticeDestinationRoute(entry),
      _ => null,
    };
