import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart' show Dio, ResponseType;
import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart';

/// Records what the bridge hands an interceptor, adds a token, and can answer
/// an error itself the way an auth interceptor does after a refresh.
class _Recorder extends MagicNetworkInterceptor {
  final List<MagicRequest> requests = <MagicRequest>[];

  final List<MagicResponse> responses = <MagicResponse>[];

  final List<MagicError> errors = <MagicError>[];

  Future<MagicResponse> Function(MagicError error)? replay;

  @override
  dynamic onRequest(MagicRequest request) {
    requests.add(request);
    request.headers['Authorization'] = 'Bearer secret';

    return request;
  }

  @override
  dynamic onResponse(MagicResponse response) {
    responses.add(response);

    return response;
  }

  @override
  dynamic onError(MagicError error) async {
    errors.add(error);

    return await replay?.call(error) ?? error;
  }
}

/// A driver that sends with options of its own and knows nothing of bytes.
class _UnawareDriver implements SendsRequests, NetworkDriver {
  int sent = 0;

  @override
  Future<MagicResponse> send(
    MagicRequest request,
    MagicRequestOptions options,
  ) async {
    sent++;

    return Http.response('text');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// What this pins: `Http.bytes` against a real socket.
void main() {
  // Not valid UTF-8, so a text decode anywhere on the way would lose it.
  final Uint8List binary = Uint8List.fromList(<int>[
    0x50,
    0x4B,
    0x00,
    0xFF,
    0xFE,
    0x80,
    0xC3,
  ]);

  late HttpServer server;
  late DioNetworkDriver driver;
  late _Recorder recorder;
  late List<String> served;

  /// Answers in order; a 200 with [binary] once they run out.
  late List<(int, String?, List<int>)> answers;

  setUp(() async {
    MagicApp.reset();
    Magic.flush();

    served = <String>[];
    answers = <(int, String?, List<int>)>[];
    recorder = _Recorder();

    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((HttpRequest request) async {
      served.add(
        '${request.method} ${request.uri} '
        '${request.headers.value('authorization')} '
        '${request.headers.value('x-probe')}',
      );

      if (request.uri.path == '/slow') {
        await Future<void>.delayed(const Duration(milliseconds: 400));
        await request.response.close();
        return;
      }

      final (int status, String? type, List<int> body) = answers.isEmpty
          ? (200, 'application/zip', binary)
          : answers.removeAt(0);
      request.response.statusCode = status;
      if (type != null) {
        request.response.headers.set(HttpHeaders.contentTypeHeader, type);
      }
      request.response.add(body);
      await request.response.close();
    });

    driver = DioNetworkDriver(baseUrl: 'http://127.0.0.1:${server.port}')
      ..addInterceptor(recorder);
    Magic.app.setInstance('network', driver);
  });

  tearDown(() async {
    await server.close(force: true);
  });

  group('a successful answer', () {
    test('is the bytes the server sent, with query and headers', () async {
      final MagicResponse response = await Http.bytes(
        '/exports/1',
        query: <String, dynamic>{'full': 1},
        headers: <String, String>{'X-Probe': 'yes'},
      );

      expect(response.statusCode, 200);
      expect(response.data, isA<Uint8List>());
      expect(response.bytes, binary);
      expect(served, <String>['GET /exports/1?full=1 Bearer secret yes']);
      expect(recorder.requests.single.wantsBytes, isTrue);
      expect(response.id, recorder.requests.single.id);
    });

    test('stays bytes when it is labelled as broken JSON', () async {
      answers.add((200, 'application/json', binary));

      final MagicResponse response = await Http.bytes('/exports/1');

      expect(response.statusCode, 200);
      expect(response.bytes, binary);
    });

    test('with no body is empty bytes', () async {
      answers.add((204, null, <int>[]));

      final MagicResponse response = await Http.bytes('/exports/1');

      expect(response.bytes, isEmpty);
    });

    test('is not printed, and not handed to an interceptor', () async {
      final MagicResponse response = await Http.bytes('/exports/1');

      expect('$response', contains('<7 bytes>'));
      expect('$response', isNot(contains('80')));
      expect(recorder.responses.single.data, '<7 bytes>');
      expect(recorder.responses.single.bytes, isNull);
    });

    test('an app that reads every body as bytes still sees them', () async {
      driver.configureDriver(
        (Dio client) => client.options.responseType = ResponseType.bytes,
      );

      final MagicResponse response = await Http.get('/a');

      expect(response.bytes, binary);
      expect(recorder.responses.single.data, binary);
    });

    test('leaves a plain GET decoding as before', () async {
      answers.add((200, 'application/json', utf8.encode('{"a":1}')));

      final MagicResponse response = await Http.get('/a');

      expect(response.data, <String, dynamic>{'a': 1});
      expect(response.bytes, isNull);
      expect(recorder.requests.single.wantsBytes, isFalse);
    });
  });

  group('an error answer', () {
    test('is decoded as JSON, for the caller and the interceptor', () async {
      answers.add((
        422,
        'application/json',
        utf8.encode(
          '{"message":"Too big.","code":"too_big","errors":{"n":["No."]}}',
        ),
      ));

      final MagicResponse response = await Http.bytes('/exports/1');

      expect(response.statusCode, 422);
      expect(response.bytes, isNull);
      expect(response.errorMessage, 'Too big.');
      expect(response['code'], 'too_big');
      expect(response.errors, <String, List<String>>{
        'n': <String>['No.'],
      });
      expect(recorder.errors.single.response?['code'], 'too_big');
      expect(recorder.errors.single.request?.wantsBytes, isTrue);
    });

    test('keeps its status when its JSON body is empty', () async {
      answers.add((500, 'application/json', <int>[]));

      final MagicResponse response = await Http.bytes('/exports/1');

      expect(response.statusCode, 500);
      expect(response.failure, isNull);
      expect(response.data, isNull);
    });

    test('keeps its status when its JSON body is broken', () async {
      answers.add((401, 'application/json', utf8.encode('<html>')));

      final MagicResponse response = await Http.bytes('/exports/1');

      expect(response.statusCode, 401);
      expect(response.data, '<html>');
    });

    test('that is not labelled JSON is its text', () async {
      answers.add((404, 'text/plain', utf8.encode('gone')));

      final MagicResponse response = await Http.bytes('/exports/1');

      expect(response.data, 'gone');
    });

    test('answered again by an interceptor hands over the bytes', () async {
      answers.add((401, 'application/json', utf8.encode('{}')));
      recorder.replay = (MagicError error) => Http.bytes('/exports/again');

      final MagicResponse response = await Http.bytes('/exports/1');

      expect(response.statusCode, 200);
      expect(response.bytes, binary);
    });
  });

  group('with options of its own', () {
    test('is retried like any read', () async {
      answers.add((503, 'application/json', utf8.encode('{}')));

      final MagicResponse response = await Http.retry(
        2,
        delay: const Duration(milliseconds: 1),
      ).bytes('/exports/1');

      expect(response.bytes, binary);
      expect(served, hasLength(2));
      expect(recorder.responses.single.data, '<7 bytes>');
    });

    test('is cut short by its timeout', () async {
      final MagicResponse response = await Http.timeout(
        const Duration(milliseconds: 80),
      ).bytes('/slow');

      expect(response.failure, MagicNetworkFailure.timeout);
      expect(response.bytes, isNull);
    });

    test('can leave the session out', () async {
      final MagicResponse response = await Http.withoutSession.bytes('/a');

      expect(response.bytes, binary);
      expect(recorder.requests.single.withoutSession, isTrue);
      expect(recorder.requests.single.wantsBytes, isTrue);
    });
  });

  group('another driver', () {
    test('that does not read bytes is refused by name', () async {
      final _UnawareDriver unaware = _UnawareDriver();
      Magic.app.setInstance('network', unaware);

      await expectLater(
        Http.bytes('/a'),
        throwsA(
          isA<UnsupportedError>().having(
            (UnsupportedError error) => error.message,
            'message',
            allOf(contains('ReadsBytes'), contains('_UnawareDriver')),
          ),
        ),
      );
      expect(unaware.sent, 0);
    });

    test('the fake answers with the stubbed bytes', () async {
      final FakeNetworkDriver fake = Http.fake(<String, MagicResponse>{
        'exports/*': Http.response(binary),
      });

      final MagicResponse stubbed = await Http.bytes('/exports/1');
      final MagicResponse other = await Http.bytes('/other');

      expect(stubbed.bytes, binary);
      expect(other.bytes, isEmpty);
      fake.assertSent(
        (MagicRequest r) => r.wantsBytes && r.url == '/exports/1',
      );
    });
  });
}
