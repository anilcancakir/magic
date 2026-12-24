import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart';

void main() {
  group('FakeNetworkDriver with an asynchronous stub', () {
    test('awaits a handler that returns a Future', () async {
      final driver = FakeNetworkDriver(
        stubs: (MagicRequest request) async {
          await Future<void>.delayed(Duration.zero);
          return MagicResponse(data: {'ok': true}, statusCode: 200);
        },
      );

      final response = await driver.get('/ping');

      expect(response.statusCode, 200);
      expect(response.data, {'ok': true});
    });

    test('a synchronous handler still works unchanged', () async {
      // The widening is source-compatible: every stub written against the old
      // `MagicResponse Function(MagicRequest)` keeps compiling and keeps
      // behaving, which is what makes this additive rather than breaking.
      final driver = FakeNetworkDriver(
        stubs: (MagicRequest request) =>
            MagicResponse(data: {'ok': true}, statusCode: 201),
      );

      expect((await driver.get('/ping')).statusCode, 201);
    });

    test('a handler can hold a request in flight while the caller acts', () async {
      // This is the capability the sync-only typedef made impossible, and the
      // reason for the change. A concurrency test needs a window in which a
      // request is outstanding: "a sign-out arrives while the panel handshake
      // is still in the air" cannot be scripted at all when every stub answers
      // before returning.
      final gate = Completer<void>();
      var released = false;

      final driver = FakeNetworkDriver(
        stubs: (MagicRequest request) async {
          await gate.future;
          return MagicResponse(data: {'released': released}, statusCode: 200);
        },
      );

      final inFlight = driver.get('/slow');

      // The request is outstanding here, which is the whole point: the caller
      // gets to change the world before the response lands.
      released = true;
      gate.complete();

      expect((await inFlight).data, {'released': true});
    });

    test('records the awaited response, not the Future', () async {
      final driver = FakeNetworkDriver(
        stubs: (MagicRequest request) async =>
            MagicResponse(data: {'n': 1}, statusCode: 200),
      );

      await driver.get('/ping');

      expect(driver.recorded, hasLength(1));
      expect(driver.recorded.single.$2.data, {'n': 1});
    });
  });

  group('FakeNetworkDriver.stubUsing', () {
    MagicResponse named(String name) =>
        MagicResponse(data: {'name': name}, statusCode: 200);

    test(
      'answers with the handler Future, in flight until it completes',
      () async {
        final held = Completer<MagicResponse>();
        final driver = FakeNetworkDriver()
          ..stubUsing('orders/*', (request) => held.future);

        var answered = false;
        final inFlight = driver.get('/orders/1').whenComplete(() {
          answered = true;
        });
        await pumpEventQueue();

        expect(answered, isFalse);

        held.complete(named('held'));

        expect((await inFlight).data, {'name': 'held'});
      },
    );

    test('the other stubs keep answering while one request is held', () async {
      final held = Completer<MagicResponse>();
      final driver = FakeNetworkDriver()
        ..stub('orders', named('list'))
        ..stubUsing('orders/*', (request) => held.future);

      final inFlight = driver.get('/orders/1');

      expect((await driver.get('/orders')).data, {'name': 'list'});

      held.complete(named('held'));

      expect((await inFlight).data, {'name': 'held'});
    });

    test('a later stub wins, whichever kind it is', () async {
      final driver = FakeNetworkDriver()
        ..stub('a', named('pattern'))
        ..stubUsing('a', (request) => named('handler'))
        ..stubSequence('b', [named('sequence')])
        ..stubUsing('b', (request) => named('handler'))
        ..stubUsing('c', (request) => named('handler'))
        ..stub('c', named('pattern'))
        ..stubUsing('d', (request) => named('handler'))
        ..stubSequence('d', [named('sequence')]);

      expect((await driver.get('/a')).data, {'name': 'handler'});
      expect((await driver.get('/b')).data, {'name': 'handler'});
      expect((await driver.get('/c')).data, {'name': 'pattern'});
      expect((await driver.get('/d')).data, {'name': 'sequence'});
    });

    test('a URL outside the pattern never reaches the handler', () async {
      final seen = <String>[];
      final driver = FakeNetworkDriver()
        ..stubUsing('orders/*', (request) {
          seen.add(request.url);
          return named('handler');
        })
        ..preventStrayRequests();

      await driver.get('/orders/1');

      await expectLater(
        driver.get('/users'),
        throwsA(isA<StrayRequestException>()),
      );
      expect(seen, ['/orders/1']);
    });

    test(
      'a stub added while a request is in flight does not break it',
      () async {
        final driver = FakeNetworkDriver()
          ..stub('orders', named('list'))
          ..stub('users', named('users'));

        final inFlight = driver.get('/orders');
        driver.stubUsing('teams', (request) => named('teams'));

        expect((await inFlight).data, {'name': 'list'});
        expect((await driver.get('/teams')).data, {'name': 'teams'});
      },
    );

    test('records the response the handler gave, once it is given', () async {
      final held = Completer<MagicResponse>();
      final driver = FakeNetworkDriver()
        ..stub('orders', named('list'))
        ..stubUsing('orders/*', (request) => held.future);

      final inFlight = driver.get('/orders/1');
      await driver.get('/orders');

      expect(driver.recorded.map((entry) => entry.$1.url), ['/orders']);

      held.complete(named('held'));
      await inFlight;

      expect(driver.recorded.map((entry) => entry.$1.url), [
        '/orders',
        '/orders/1',
      ]);
      expect(driver.recorded.last.$2.data, {'name': 'held'});
    });
  });
}
