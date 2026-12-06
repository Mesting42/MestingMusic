import 'dart:ffi';

/// The Windows MediaPlayer decks share one app-owned DSP preset.
class WindowsSoundEffects {
  WindowsSoundEffects(this._readPlayingPosition);

  final Future<Duration?> Function() _readPlayingPosition;
  late final _library = DynamicLibrary.open('mesting_desktop_sound.dll');
  late final _apply = _library
      .lookupFunction<Int32 Function(Int32), int Function(int)>(
        'MestingSelectSoundPreset',
      );
  late final _processedFrames = _library
      .lookupFunction<Int64 Function(), int Function()>(
        'MestingProcessedSoundFrames',
      );
  String? _selection;
  int _revision = 0;
  int _lastProcessedFrames = 0;

  Future<Map<String, Object?>> select(String? id) async {
    final preset = id == null
        ? 0
        : id.startsWith('A')
        ? int.tryParse(id.substring(1))
        : null;
    try {
      if (preset == null || _apply(preset) != 1) {
        return const {
          'configured': false,
          'failure': 'desktop_effect_unavailable',
        };
      }
      _selection = id;
      _revision++;
      _lastProcessedFrames = 0;
      return _status(id, 0);
    } on Object {
      return const {
        'configured': false,
        'failure': 'desktop_effect_unavailable',
      };
    }
  }

  Future<Map<String, Object?>> status() async {
    final id = _selection;
    final revision = _revision;
    // A prepared or retired deck cannot report playback by itself. The DSP
    // counter measures changed non-silent frames in the Windows PCM graph.
    if (id == null) return _status(id, 0);
    final playing = await _readPlayingPosition() != null;
    if (revision != _revision) return _status(_selection, 0);
    final total = _processedFrames();
    final newFrames = total - _lastProcessedFrames;
    _lastProcessedFrames = total;
    return _status(id, playing && newFrames > 0 ? newFrames : 0);
  }

  Map<String, Object?> _status(String? id, int frames) {
    return {
      'configured': id != null,
      'effectId': id ?? '',
      'appliedId': frames > 0 ? id : '',
      'processedFrames': frames,
      'failure': '',
    };
  }
}
