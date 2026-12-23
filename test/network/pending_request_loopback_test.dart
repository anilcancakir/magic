import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart' as dio;
import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart';

/// Records what crossed the interceptor bridge, in order, and can answer an
/// error itself the way an auth interceptor does after a refresh.
class _Recorder extends MagicNetworkInterceptor {
  final List<MagicRequest> requests = <MagicRequest>[];

  final List<MagicResponse> responses = <MagicResponse>[];

  final List<MagicError> errors = <MagicError>[];

  Future<MagicResponse> Function(MagicError error)? replay;

  @override
  dynamic onRequest(MagicRequest request) {
    requests.add(request);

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

/// Fails every request with a fixed cause, for a failure a loopback server
/// cannot produce without a certificate in the repository.
class _FailingAdapter implements dio.HttpClientAdapter {
  _FailingAdapter(this.cause);

  final Object cause;

  int calls = 0;

  @override
  Future<dio.ResponseBody> fetch(
    dio.RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    calls++;
    throw cause;
  }

  @override
  void close({bool force = false}) {}
}

/// What this pins: `Http.patch`, `Http.timeout` and `Http.retry` against a
/// real socket, and the kind of transport failure a caller is told about.
void main() {
  const Duration soon = Duration(milliseconds: 1);

  late HttpServer server;
  late DioNetworkDriver driver;
  late _Recorder recorder;

  /// Every request the server saw, as `METHOD path body`.
  late List<String> served;

  /// Statuses answered in order; 200 once they run out.
  late List<int> statuses;

  late Map<String, String> answerHeaders;

  void bind(DioNetworkDriver next) {
    driver = next..addInterceptor(recorder);
    Magic.app.setInstance('network', driver);
  }

  setUp(() async {
    MagicApp.reset();
    Magic.flush();

    served = <String>[];
    statuses = <int>[];
    answerHeaders = <String, String>{};
    recorder = _Recorder();

    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((HttpRequest request) async {
      final String body = await utf8.decoder.bind(request).join();
      served.add('${request.method} ${request.uri} $body'.trim());

      if (request.uri.path == '/slow') {
        // Answers without reading [statuses]: its client has often given up,
        // and by now the list may belong to the next test.
        await Future<void>.delayed(const Duration(milliseconds: 400));
        await request.response.close();
        return;
      }

      if (request.uri.path == '/cut') {
        final Socket socket = await request.response.detachSocket(
          writeHeaders: false,
        );
        socket.write('HTTP/1.1 200 OK\r\nContent-Length: 100\r\n\r\nabc');
        await socket.flush();
        socket.destroy();
        return;
      }

      answerHeaders.forEach(request.response.headers.set);
      request.response
        ..statusCode = statuses.isEmpty ? 200 : statuses.removeAt(0)
        ..headers.contentType = ContentType.json
        ..write('{"served":${served.length}}');
      await request.response.close();
    });

    bind(DioNetworkDriver(baseUrl: 'http://127.0.0.1:${server.port}'));
  });

  tearDown(() async {
    await server.close(force: true);
  });

  /// A base URL nothing listens on.
  Future<String> refusedUrl() async {
    final ServerSocket socket = await ServerSocket.bind(
      InternetAddress.loopbackIPv4,
      0,
    );
    final int port = socket.port;
    await socket.close();

    return 'http://127.0.0.1:$port';
  }

  group('Http.patch', () {
    test('sends PATCH with its body and headers', () async {
      final MagicResponse response = await Http.patch(
        '/users/1',
        data: <String, dynamic>{'name': 'Ada'},
        headers: <String, String>{'X-Probe': 'yes'},
      );

      expect(response.statusCode, 200);
      expect(served, <String>['PATCH /users/1 {"name":"Ada"}']);
      expect(recorder.requests.single.method, 'PATCH');
      expect(recorder.requests.single.headers['X-Probe'], 'yes');
      expect(response.id, recorder.requests.single.id);
    });
  });

  group('Http.delete', () {
    test('sends its body, query and headers', () async {
      final MagicResponse response = await Http.delete(
        '/user',
        data: <String, dynamic>{'password': 'secret'},
        query: <String, dynamic>{'force': 1},
        headers: <String, String>{'X-Probe': 'yes'},
      );

      expect(response.statusCode, 200);
      expect(served, <String>['DELETE /user?force=1 {"password":"secret"}']);
      expect(recorder.requests.single.method, 'DELETE');
      expect(recorder.requests.single.headers['X-Probe'], 'yes');
    });

    test('sends nothing extra when given neither', () async {
      await Http.delete('/user');

      expect(served, <String>['DELETE /user']);
    });

    test('takes both on the driver itself', () async {
      await driver.delete(
        '/user',
        data: <String, dynamic>{'password': 'secret'},
        query: <String, dynamic>{'force': 1},
      );

      expect(served, <String>['DELETE /user?force=1 {"password":"secret"}']);
    });
  });

  group('Http.timeout', () {
    test('cuts one request short and names the failure', () async {
      final MagicResponse response = await Http.timeout(
        const Duration(milliseconds: 80),
      ).get('/slow');

      expect(response.statusCode, 0);
      expect(response.failure, MagicNetworkFailure.timeout);
      expect(response.message, isNotEmpty);
    });

    test('outlasts a shorter driver timeout, for that request only', () async {
      bind(
        DioNetworkDriver(
          baseUrl: 'http://127.0.0.1:${server.port}',
          timeout: 80,
        ),
      );

      final MagicResponse patient = await Http.timeout(
        const Duration(seconds: 5),
      ).get('/slow');
      final MagicResponse plain = await Http.get('/slow');

      expect(patient.statusCode, 200);
      expect(plain.failure, MagicNetworkFailure.timeout);
      expect(served, hasLength(2));
    });

    test('bounds connect, send and receive', () async {
      late dio.RequestOptions sent;
      driver.configureDriver((dio.Dio client) {
        client.interceptors.add(
          dio.InterceptorsWrapper(
            onRequest: (options, handler) {
              sent = options;
              handler.next(options);
            },
          ),
        );
      });

      const Duration limit = Duration(seconds: 4);
      await Http.timeout(limit).post('/users', data: <String, dynamic>{});

      expect(sent.connectTimeout, limit);
      expect(sent.sendTimeout, limit);
      expect(sent.receiveTimeout, limit);
    });

    test('carries every verb', () async {
      final PendingRequest request = Http.timeout(const Duration(seconds: 5));

      await request.get('/a', query: <String, dynamic>{'page': 2});
      await request.post('/b', data: <String, dynamic>{'n': 1});
      await request.put('/c', data: <String, dynamic>{'n': 2});
      await request.patch('/d', data: <String, dynamic>{'n': 3});
      await request.delete(
        '/e',
        data: <String, dynamic>{'n': 4},
        query: <String, dynamic>{'force': 1},
      );

      expect(served, <String>[
        'GET /a?page=2',
        'POST /b {"n":1}',
        'PUT /c {"n":2}',
        'PATCH /d {"n":3}',
        'DELETE /e?force=1 {"n":4}',
      ]);
    });
  });

  group('Http.retry', () {
    // `dart:io` rewraps the text of the operating system when the body breaks
    // off, so the words differ by platform.
    for (final String words in const [
      'Connection closed while receiving data',
      'Software caused connection abort',
      'Read failed',
      'Write failed',
      'Operation timed out',
      'Broken pipe',
      'Bad file descriptor',
    ]) {
      test('tries again after "$words"', () async {
        final _FailingAdapter adapter = _FailingAdapter(HttpException(words));
        driver.configureDriver(
          (dio.Dio client) => client.httpClientAdapter = adapter,
        );

        final MagicResponse response = await Http.retry(
          2,
          delay: soon,
        ).get('/items');

        expect(response.failure, MagicNetworkFailure.connection);
        expect(adapter.calls, 2);
      });
    }

    test('does not try a broken answer again', () async {
      final _FailingAdapter adapter = _FailingAdapter(
        const HttpException('Invalid header field name'),
      );
      driver.configureDriver(
        (dio.Dio client) => client.httpClientAdapter = adapter,
      );

      final MagicResponse response = await Http.retry(
        2,
        delay: soon,
      ).get('/items');

      expect(response.failure, MagicNetworkFailure.unknown);
      expect(adapter.calls, 1);
    });

    test('a 503 and then a 200 answers the 200', () async {
      statuses = <int>[503];

      final MagicResponse response = await Http.retry(
        3,
        delay: soon,
      ).get('/items');

      expect(response.statusCode, 200);
      expect(response.failure, isNull);
      expect(served, hasLength(2));
    });

    test('without it, a 503 is the answer after one request', () async {
      statuses = <int>[503];

      final MagicResponse response = await Http.get('/items');

      expect(response.statusCode, 503);
      expect(served, hasLength(1));
    });

    test('the count is the total, and the last answer comes back', () async {
      statuses = <int>[502, 503, 504, 200];

      final MagicResponse response = await Http.retry(
        3,
        delay: soon,
      ).get('/items');

      expect(response.statusCode, 504);
      expect(response.data, <String, dynamic>{'served': 3});
      expect(served, hasLength(3));
    });

    test('a timed out attempt is tried again, each with the whole '
        'timeout', () async {
      final MagicResponse response = await Http.timeout(
        const Duration(milliseconds: 80),
      ).retry(2, delay: soon).get('/slow');

      expect(response.failure, MagicNetworkFailure.timeout);
      expect(served, hasLength(2));
    });

    test('a 500 and a 404 are not tried again', () async {
      for (final int status in <int>[500, 404]) {
        served.clear();
        statuses = <int>[status];

        final MagicResponse response = await Http.retry(
          3,
          delay: soon,
        ).get('/items');

        expect(response.statusCode, status);
        expect(served, hasLength(1));
      }
    });

    test('a Retry-After over ten seconds ends the retries', () async {
      statuses = <int>[503];
      answerHeaders['Retry-After'] = '11';

      final MagicResponse response = await Http.retry(
        3,
        delay: soon,
      ).get('/items');

      expect(response.statusCode, 503);
      expect(served, hasLength(1));
    });

    test('goes through a replaced adapter', () async {
      final _FailingAdapter adapter = _FailingAdapter(
        const SocketException('Connection reset by peer'),
      );
      driver.configureDriver(
        (dio.Dio client) => client.httpClientAdapter = adapter,
      );

      await Http.retry(3, delay: soon).get('/items');

      expect(adapter.calls, 3);
      expect(served, isEmpty);
    });
  });

  group('what an interceptor hears of a retried request', () {
    test('one request and the final success, under one id', () async {
      statuses = <int>[503, 503];

      final MagicResponse response = await Http.retry(
        3,
        delay: soon,
      ).get('/items');

      expect(served, hasLength(3));
      expect(recorder.requests, hasLength(1));
      expect(recorder.errors, isEmpty);
      expect(recorder.responses.single.statusCode, 200);

      final int? id = recorder.requests.single.id;
      expect(id, isNotNull);
      expect(recorder.responses.single.id, id);
      expect(response.id, id);
    });

    test('one request and only the last failure, under one id', () async {
      statuses = <int>[503, 503, 504];

      final MagicResponse response = await Http.retry(
        3,
        delay: soon,
      ).get('/items');

      expect(served, hasLength(3));
      expect(recorder.requests, hasLength(1));
      expect(recorder.responses, isEmpty);
      expect(recorder.errors.single.statusCode, 504);
      expect(recorder.errors.single.id, recorder.requests.single.id);
      expect(response.id, recorder.requests.single.id);
    });

    test('a 401 met on the way is handed over once, and its replay is the '
        'answer', () async {
      statuses = <int>[503, 401];
      recorder.replay = (MagicError error) => Http.get(error.request!.url);

      final MagicResponse response = await Http.retry(
        3,
        delay: soon,
      ).get('/items');

      expect(response.statusCode, 200);
      expect(recorder.errors.single.isUnauthorized, isTrue);
      expect(served, hasLength(3));
    });
  });

  group('MagicNetworkFailure', () {
    test('a refused connection is `connection`', () async {
      bind(DioNetworkDriver(baseUrl: await refusedUrl()));

      final MagicResponse response = await Http.get('/items');

      expect(response.statusCode, 0);
      expect(response.failure, MagicNetworkFailure.connection);
    });

    test('a connection cut while the body arrives is `connection`', () async {
      final MagicResponse response = await Http.get('/cut');

      expect(response.statusCode, 0);
      expect(response.failure, MagicNetworkFailure.connection);
    });

    test('a refused certificate is `certificate`, and is not tried '
        'again', () async {
      final List<Object> causes = <Object>[
        // What `dart:io` throws for a self-signed certificate, which Dio
        // reports as an unknown failure.
        const HandshakeException(
          'Handshake error in client',
          OSError(
            'CERTIFICATE_VERIFY_FAILED: application verification failure',
          ),
        ),
        // What Dio reports when a pinning callback refuses.
        dio.DioException.badCertificate(requestOptions: dio.RequestOptions()),
      ];

      for (final Object cause in causes) {
        final _FailingAdapter adapter = _FailingAdapter(cause);
        driver.configureDriver(
          (dio.Dio client) => client.httpClientAdapter = adapter,
        );

        final MagicResponse response = await Http.retry(
          3,
          delay: soon,
        ).get('/items');

        expect(response.failure, MagicNetworkFailure.certificate);
        expect(adapter.calls, 1);
      }
    });

    test('anything else is `unknown`, and is not tried again', () async {
      final _FailingAdapter adapter = _FailingAdapter(
        const FormatException('Invalid HTTP header field value'),
      );
      driver.configureDriver(
        (dio.Dio client) => client.httpClientAdapter = adapter,
      );

      final MagicResponse response = await Http.retry(
        3,
        delay: soon,
      ).get('/items');

      expect(response.failure, MagicNetworkFailure.unknown);
      expect(adapter.calls, 1);
    });

    test('an answer of any status has none', () async {
      statuses = <int>[200, 422, 503];

      for (final int status in <int>[200, 422, 503]) {
        final MagicResponse response = await Http.get('/items');

        expect(response.statusCode, status);
        expect(response.failure, isNull);
      }
      expect(
        recorder.errors.map((MagicError error) => error.failure),
        <Object?>[null, null],
      );
    });

    test(
      'an interceptor reads the kind, and still finds no response',
      () async {
        bind(DioNetworkDriver(baseUrl: await refusedUrl()));

        await Http.get('/items');

        expect(recorder.errors.single.failure, MagicNetworkFailure.connection);
        expect(recorder.errors.single.response, isNull);
      },
    );

    test('survives an interceptor that answers with a failed replay', () async {
      statuses = <int>[401];
      // The replay's own failure reaches `onError` too, so answer it as is.
      recorder.replay = (MagicError error) async => error.isUnauthorized
          ? await Http.timeout(const Duration(milliseconds: 80)).get('/slow')
          : MagicResponse(data: null, statusCode: 0, failure: error.failure);

      final MagicResponse response = await Http.get('/items');

      expect(response.statusCode, 0);
      expect(response.failure, MagicNetworkFailure.timeout);
    });
  });
}
