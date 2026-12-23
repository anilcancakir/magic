@TestOn('browser')
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart';
import 'package:web/web.dart' as web;

// Run with `flutter test --platform chrome test/cache/drivers`.
void main() {
  late FileStore store;

  setUp(() async {
    MagicApp.reset();
    Magic.flush();
    Config.set('cache.ttl', 3600);
    store = FileStore(fileName: 'web_cache');
    await store.init();
    await store.flush();
  });

  test(
    'a forever entry is stored with no expiry and outlives a reload',
    () async {
      Config.set('cache.ttl', -1);

      await store.forever('kept', true);
      await store.put('lost', true);

      final stored = jsonDecode(
        web.window.localStorage.getItem('web_cache')!,
      ) as Map<String, dynamic>;
      expect(stored['kept'], {'payload': true});

      final reopened = FileStore(fileName: 'web_cache');
      await reopened.init();
      expect(reopened.get('kept'), isTrue);
      expect(reopened.has('kept'), isTrue);
      expect(reopened.get('lost'), isNull);
    },
  );

  test('forget and flush remove a forever entry', () async {
    await store.forever('a', 1);
    await store.forever('b', 2);

    await store.forget('a');
    expect(store.has('a'), isFalse);
    expect(store.has('b'), isTrue);

    await store.flush();
    expect(store.has('b'), isFalse);
  });
}
