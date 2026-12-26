import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart';

/// What this pins: [Http.online], the signal that follows whether the last
/// request got an answer.
void main() {
  /// Every value a listener added now is told of.
  List<bool> listen() {
    final List<bool> told = <bool>[];
    void listener() => told.add(Http.online.value);
    Http.online.addListener(listener);
    addTearDown(() => Http.online.removeListener(listener));

    return told;
  }

  MagicResponse lost() => Http.failure(MagicNetworkFailure.connection);

  setUp(() {
    MagicApp.reset();
    Magic.flush();
  });

  test('starts as true', () {
    expect(Http.online.value, isTrue);
  });

  for (final MagicNetworkFailure failure in const [
    MagicNetworkFailure.connection,
    MagicNetworkFailure.timeout,
  ]) {
    test('turns false on a ${failure.name} failure', () async {
      Http.fake((MagicRequest request) => Http.failure(failure));

      await Http.get('/a');

      expect(Http.online.value, isFalse);
    });
  }

  for (final MagicNetworkFailure failure in const [
    MagicNetworkFailure.certificate,
    MagicNetworkFailure.unknown,
  ]) {
    test('is left as it is by a ${failure.name} failure', () async {
      final FakeNetworkDriver fake = Http.fake();
      fake.stub('refused', Http.failure(failure));
      fake.stub('lost', lost());

      await Http.get('/refused');
      expect(Http.online.value, isTrue);

      await Http.get('/lost');
      await Http.get('/refused');
      expect(Http.online.value, isFalse);
    });
  }

  test('turns true on the next answer, whatever its status', () async {
    final FakeNetworkDriver fake = Http.fake();
    fake.stub('lost', lost());
    fake.stub('missing', Http.response(null, 404));
    fake.stub('broken', Http.response(null, 500));
    final List<bool> told = listen();

    for (final String path in const ['/missing', '/lost', '/lost', '/broken']) {
      await Http.get(path);
    }
    await Http.get('/missing');

    expect(told, <bool>[false, true]);
  });

  test('takes a retry that gets through as an answer', () async {
    Http.fake().stubSequence('orders', <MagicResponse>[
      lost(),
      Http.response(null),
    ]);
    final List<bool> told = listen();

    await Http.retry(2).get('orders');

    expect(told, isEmpty);
  });

  test('follows every verb of the facade', () async {
    final Map<String, Future<MagicResponse> Function()> verbs =
        <String, Future<MagicResponse> Function()>{
          'index': () => Http.index('a'),
          'show': () => Http.show('a', '1'),
          'store': () => Http.store('a', <String, dynamic>{}),
          'update': () => Http.update('a', '1', <String, dynamic>{}),
          'destroy': () => Http.destroy('a', '1'),
          'get': () => Http.get('a'),
          'bytes': () => Http.bytes('a'),
          'post': () => Http.post('a'),
          'put': () => Http.put('a'),
          'patch': () => Http.patch('a'),
          'delete': () => Http.delete('a'),
          'delete with data': () => Http.delete('a', data: <String, dynamic>{}),
          'upload': () => Http.upload(
            'a',
            data: <String, dynamic>{},
            files: <String, dynamic>{'f': Uint8List(0)},
          ),
          'timeout': () => Http.timeout(const Duration(seconds: 1)).post('a'),
        };

    for (final MapEntry(key: name, value: send) in verbs.entries) {
      Http.fake((MagicRequest request) => lost());

      await send();

      expect(Http.online.value, isFalse, reason: name);
    }
  });

  test('is true again after fake, unfake and Magic.flush', () async {
    for (final void Function() reset in <void Function()>[
      Http.fake,
      Http.unfake,
      Magic.flush,
    ]) {
      Http.fake((MagicRequest request) => lost());
      await Http.get('/a');
      expect(Http.online.value, isFalse);

      reset();

      expect(Http.online.value, isTrue);
    }
  });

  test('is not moved by a request sent before the last reset', () async {
    for (final void Function() reset in <void Function()>[
      Http.fake,
      Http.unfake,
      Magic.flush,
    ]) {
      final Completer<MagicResponse> held = Completer<MagicResponse>();
      Http.fake((MagicRequest request) => held.future);
      final Future<MagicResponse> late = Http.get('/a');

      reset();
      held.complete(lost());
      await late;

      expect(Http.online.value, isTrue);
    }
  });

  test('follows a real socket', () async {
    final HttpServer server = await HttpServer.bind(
      InternetAddress.loopbackIPv4,
      0,
    );
    final String url = 'http://127.0.0.1:${server.port}';
    await server.close(force: true);
    Magic.app.setInstance('network', DioNetworkDriver(baseUrl: url));

    await Http.get('/a');
    expect(Http.online.value, isFalse);

    final HttpServer back = await HttpServer.bind(
      InternetAddress.loopbackIPv4,
      0,
    );
    addTearDown(() => back.close(force: true));
    back.listen((HttpRequest request) async {
      request.response.statusCode = 503;
      await request.response.close();
    });
    Magic.app.setInstance(
      'network',
      DioNetworkDriver(baseUrl: 'http://127.0.0.1:${back.port}'),
    );

    await Http.get('/a');
    expect(Http.online.value, isTrue);
  });
}
