import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../messages/netease_messages_repository.dart';
import '../netease_track_sources.dart';

/// Source choices travel over the authenticated conversation with the active
/// room partner. Only an explicit selection writes a message. A room digest
/// binds it to the room without publishing the invitation's room identifier.
class TogetherSourcePreference {
  const TogetherSourcePreference(this.songId, this.source);

  final String songId;
  final NeteaseTrackSource source;

  static final _songId = RegExp(r'^[1-9][0-9]{0,18}$');
  static final _wire = RegExp(
    r'^一起听选源 · ([^\r\n]+)\nMESTING-TOGETHER-SOURCE/1 ([a-f0-9]{24}) ([1-9][0-9]{0,18}) ([a-zA-Z]+)$',
  );

  static String _roomKey(String room) =>
      sha256.convert(utf8.encode(room)).toString().substring(0, 24);

  static bool validSongId(String value) => _songId.hasMatch(value);

  String encode(String room) =>
      '一起听选源 · ${source.label}\n'
      'MESTING-TOGETHER-SOURCE/1 ${_roomKey(room)} $songId ${source.name}';

  static TogetherSourcePreference? parse(String text, {String? room}) {
    if (text.length > 256) return null;
    final match = _wire.firstMatch(text);
    if (match == null || (room != null && match[2] != _roomKey(room))) {
      return null;
    }
    final source = NeteaseTrackSource.values
        .where((source) => source.name == match[4] && source.label == match[1])
        .firstOrNull;
    return source == null ? null : TogetherSourcePreference(match[3]!, source);
  }
}

class TogetherSourceSync {
  (String room, String peer)? _scope;
  final _choices = <String, _SourceReceipt>{};
  final _unconfirmed = <String, TogetherSourcePreference>{};
  final _pending = <String, TogetherSourcePreference>{};
  DateTime? _lastPoll;
  Object? _poll;

  void bind(String? room, String? peer) {
    final next = room == null || peer == null ? null : (room, peer);
    if (_scope == next) return;
    _scope = next;
    _choices.clear();
    _unconfirmed.clear();
    _pending.clear();
    _lastPoll = null;
    _poll = null;
  }

  NeteaseTrackSource forSong(String songId) =>
      _pending[songId]?.source ??
      _unconfirmed[songId]?.source ??
      _choices[songId]?.preference.source ??
      NeteaseTrackSource.automatic;

  /// The pending intent wins locally until the authenticated send resolves.
  /// Each actual read reconciles receipts by server time and message ID.
  Future<bool> send(
    TogetherSourcePreference preference,
    NeteaseMessagesRepository messages,
  ) async {
    final scope = _scope;
    if (scope == null || _pending.containsKey(preference.songId)) return false;
    _pending[preference.songId] = preference;
    try {
      final receipt = await messages.sendText(
        scope.$2,
        preference.encode(scope.$1),
      );
      if (_scope != scope) return false;
      final before = _choices[preference.songId];
      accept(receipt, messages.self);
      // A successful write without an inline message will normally appear
      // on the next history read. Keep the explicit choice available meanwhile.
      if (identical(before, _choices[preference.songId])) {
        _unconfirmed[preference.songId] = preference;
      }
      _lastPoll = null;
      return true;
    } finally {
      if (identical(_pending[preference.songId], preference)) {
        _pending.remove(preference.songId);
      }
    }
  }

  Future<Set<String>> poll(
    NeteaseMessagesRepository messages,
    bool Function() current,
  ) async {
    final scope = _scope;
    final now = DateTime.now();
    if (scope == null ||
        _poll != null ||
        (_lastPoll != null &&
            now.difference(_lastPoll!) < const Duration(seconds: 5))) {
      return const {};
    }
    final active = Object();
    _poll = active;
    _lastPoll = now;
    try {
      final rows = await messages
          .history(scope.$2)
          .timeout(const Duration(seconds: 4));
      if (_scope != scope || !current()) return const {};
      return accept(rows, messages.self);
    } on Exception {
      // Loss of the preference channel must not interrupt playback or heartbeat.
      return const {};
    } finally {
      if (identical(_poll, active)) _poll = null;
    }
  }

  Set<String> accept(Iterable<NeteaseChatMessage> rows, String self) {
    final scope = _scope;
    if (scope == null || self.isEmpty) return const {};
    final changed = <String, NeteaseTrackSource>{};
    for (final row in rows) {
      final receiver = row.from.id == self ? scope.$2 : self;
      if ((row.from.id != self && row.from.id != scope.$2) ||
          (row.to.id.isNotEmpty && row.to.id != receiver) ||
          row.time.millisecondsSinceEpoch <= 0) {
        continue;
      }
      final value = TogetherSourcePreference.parse(row.text, room: scope.$1);
      if (value == null) continue;
      final receipt = _SourceReceipt(value, row.time, row.id);
      final previous = _choices[value.songId];
      if (previous != null && receipt.compareTo(previous) <= 0) continue;
      changed.putIfAbsent(value.songId, () => forSong(value.songId));
      _choices[value.songId] = receipt;
      _unconfirmed.remove(value.songId);
    }
    if (_choices.length > 40) {
      final oldest = _choices.entries.toList()
        ..sort((a, b) => a.value.compareTo(b.value));
      for (final entry in oldest.take(_choices.length - 40)) {
        _choices.remove(entry.key);
      }
    }
    while (_unconfirmed.length > 40) {
      _unconfirmed.remove(_unconfirmed.keys.first);
    }
    return {
      for (final entry in changed.entries)
        if (forSong(entry.key) != entry.value) entry.key,
    };
  }
}

class _SourceReceipt implements Comparable<_SourceReceipt> {
  const _SourceReceipt(this.preference, this.time, this.id);
  final TogetherSourcePreference preference;
  final DateTime time;
  final String id;

  @override
  int compareTo(_SourceReceipt other) {
    final stamp = time.compareTo(other.time);
    if (stamp != 0) return stamp;
    final a = BigInt.tryParse(id);
    final b = BigInt.tryParse(other.id);
    return a == null || b == null ? id.compareTo(other.id) : a.compareTo(b);
  }
}
