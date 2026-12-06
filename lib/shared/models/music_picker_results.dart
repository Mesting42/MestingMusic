/// Short-lived display results scoped to the current account and settings.
/// Cache only display values, such as supported tiers or source availability.
class MusicPickerResults<T> {
  MusicPickerResults({this.capacity = 64});

  static const _lifetime = Duration(minutes: 5);
  final int capacity;
  final _entries = <Object, ({T value, DateTime expires})>{};

  T? read(Object key) {
    final entry = _entries.remove(key);
    if (entry == null || !entry.expires.isAfter(DateTime.now())) return null;
    _entries[key] = entry;
    return entry.value;
  }

  void write(Object key, T value) {
    _entries.remove(key);
    _entries[key] = (value: value, expires: DateTime.now().add(_lifetime));
    while (_entries.length > capacity) {
      _entries.remove(_entries.keys.first);
    }
  }

  void remove(Object key) => _entries.remove(key);
}
