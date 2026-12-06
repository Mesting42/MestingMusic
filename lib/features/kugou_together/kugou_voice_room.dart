import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:record/record.dart';

import '../music_platform/data/kugou_official_api.dart';
import '../notifications/notification_models.dart';

/// Receives only the server configuration of the currently confirmed room.
/// Credentials are transient channel arguments, never stored in preferences.
class KugouVoiceRoom extends ChangeNotifier {
  KugouVoiceRoom() {
    _channel.setMethodCallHandler((call) async {
      if (_disposed || call.method != 'state') return;
      final state = noticeMap(call.arguments);
      connected = state['connected'] == true;
      if (!connected) speaking = false;
      error = noticeText(state['error'], 120);
      notifyListeners();
    });
  }
  static const _channel = MethodChannel('com.mesting.music/kugou_voice_room');
  bool connecting = false, connected = false, speaking = false;
  String error = '';
  int _generation = 0;
  bool _disposed = false;

  Future<bool> connect({
    required Future<Map<String, dynamic>> Function() configuration,
    required int roomId,
    required String userId,
    required String peerId,
    required String nickname,
    required bool host,
    required bool Function() current,
  }) async {
    if (connecting || connected) return connected;
    if (kIsWeb || !Platform.isAndroid) {
      error = '语音对讲需要 Android 设备';
      notifyListeners();
      return false;
    }
    final generation = ++_generation;
    connecting = true;
    error = '';
    notifyListeners();
    final permission = AudioRecorder();
    try {
      if (!await permission.hasPermission()) {
        throw const KugouOfficialException('请允许麦克风权限后开启对讲');
      }
      if (!current() || generation != _generation) return false;
      final response = await configuration();
      if (!current() || generation != _generation) return false;
      final appId = int.tryParse('${response['app_id']}');
      final signature = noticeText(response['app_signature'], 1024);
      if (appId == null ||
          appId <= 0 ||
          !RegExp(
            r'^(?:0x)?[0-9a-fA-F]{1,2}(?:,(?:0x)?[0-9a-fA-F]{1,2}){31}$',
          ).hasMatch(signature)) {
        throw const KugouOfficialException('酷狗暂未返回有效的对讲配置');
      }
      final joined = await _channel
          .invokeMethod<bool>('connect', {
            'room': '$roomId',
            'user': userId,
            'peer': peerId,
            'name': nickname.isEmpty ? userId : nickname,
            'host': host,
            'appid': appId,
            'signature': signature,
          })
          .timeout(const Duration(seconds: 20));
      if (!current() || generation != _generation) {
        await _channel.invokeMethod<void>('disconnect');
        return false;
      }
      if (joined != true) {
        throw const KugouOfficialException('语音房间连接未确认');
      }
      connected = true;
      return true;
    } on Object catch (failure) {
      if (generation == _generation) {
        error = failure is KugouOfficialException
            ? failure.message
            : '语音连接未完成，请重试';
        try {
          await _channel.invokeMethod<void>('disconnect');
        } on Object {
          // The engine may already have detached after route/account disposal.
        }
      }
      return false;
    } finally {
      await permission.dispose();
      if (generation == _generation) {
        connecting = false;
        notifyListeners();
      }
    }
  }

  Future<void> speak(bool enabled) async {
    if (!connected || connecting || _disposed) return;
    final generation = _generation;
    try {
      await _channel.invokeMethod<void>('speak', {'enabled': enabled});
      if (_disposed || generation != _generation) return;
      speaking = enabled;
    } on Object {
      if (_disposed || generation != _generation) return;
      speaking = false;
      error = '麦克风状态未确认，请重新连接';
    }
    if (!_disposed) notifyListeners();
  }

  Future<void> disconnect() async {
    if (_disposed) return;
    ++_generation;
    final active = connected || connecting;
    connected = connecting = speaking = false;
    if (!active) return;
    try {
      await _channel.invokeMethod<void>('disconnect');
    } on Object {
      // Native engine disposal independently releases capture and room login.
    }
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    ++_generation;
    _channel.setMethodCallHandler(null);
    if (connected || connecting) {
      unawaited(
        _channel.invokeMethod<void>('disconnect').catchError((Object _) {}),
      );
    }
    super.dispose();
  }
}
