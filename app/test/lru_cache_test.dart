import 'package:diffstate/lru_cache.dart';
import 'package:test/test.dart';

void main() {
  group('LruCache', () {
    test('stores and retrieves a value', () {
      final cache = LruCache<String, int>(2);
      cache.put('a', 1);
      expect(cache.get('a'), 1);
    });

    test('returns null for a missing key', () {
      final cache = LruCache<String, int>(2);
      expect(cache.get('missing'), isNull);
    });

    test('evicts the least recently used entry when full', () {
      final cache = LruCache<String, int>(2);
      cache.put('a', 1);
      cache.put('b', 2);
      cache.put('c', 3); // evicts 'a', the least recently used

      expect(cache.containsKey('a'), isFalse);
      expect(cache.evictedKeys, ['a']);
      expect(cache.containsKey('b'), isTrue);
      expect(cache.containsKey('c'), isTrue);
    });

    test('reading a key marks it most recently used', () {
      final cache = LruCache<String, int>(2);
      cache.put('a', 1);
      cache.put('b', 2);
      cache.get('a'); // 'a' is now most recently used
      cache.put('c', 3); // evicts 'b', not 'a'

      expect(cache.evictedKeys, ['b']);
      expect(cache.containsKey('a'), isTrue);
    });

    test('writing an existing key updates its value without evicting', () {
      final cache = LruCache<String, int>(2);
      cache.put('a', 1);
      cache.put('b', 2);
      cache.put('a', 99);

      expect(cache.get('a'), 99);
      expect(cache.evictedKeys, isEmpty);
    });

    test('rejects a non-positive capacity', () {
      expect(() => LruCache<String, int>(0), throwsArgumentError);
    });
  });
}
