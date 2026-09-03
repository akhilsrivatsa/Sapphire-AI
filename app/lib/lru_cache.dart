import 'dart:collection';

/// A fixed-capacity least-recently-used cache: reading or writing a key
/// marks it as most recently used; when a write would exceed [capacity],
/// the least recently used entry is evicted first.
///
/// Backed by a [LinkedHashMap], which already preserves insertion order
/// and lets an existing key be moved to the end in O(1) by removing and
/// re-inserting it -- no separate linked list needed.
class LruCache<K, V> {
  final int capacity;
  final LinkedHashMap<K, V> _entries = LinkedHashMap<K, V>();

  /// Every key evicted so far, in eviction order -- kept only so callers
  /// (tests, or a reviewer poking at this file) can observe eviction
  /// behavior without reaching into private state.
  final List<K> evictedKeys = [];

  LruCache(this.capacity) {
    if (capacity <= 0) {
      throw ArgumentError.value(capacity, 'capacity', 'must be positive');
    }
  }

  /// Reads [key]'s value, marking it most recently used. Returns null if
  /// [key] isn't present.
  V? get(K key) {
    final value = _entries.remove(key);
    if (value == null) return null;
    _entries[key] = value; // re-insert at the end == most recently used
    return value;
  }

  /// Writes [key] = [value], marking it most recently used. If the cache
  /// is already at [capacity] and [key] is new, evicts the least recently
  /// used entry first.
  void put(K key, V value) {
    final isNewKey = !_entries.containsKey(key);
    _entries.remove(key);
    if (isNewKey && _entries.length >= capacity) {
      final oldestKey = _entries.keys.first;
      _entries.remove(oldestKey);
      evictedKeys.add(oldestKey);
    }
    _entries[key] = value;
  }

  int get length => _entries.length;

  bool containsKey(K key) => _entries.containsKey(key);
}
