import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart';

/// A driver written before [SendsRequests] existed: [NetworkDriver] and
/// nothing else, which is what sibling packages and apps declare.
class _OldDriver implements NetworkDriver {
  final List<String> calls = <String>[];

  Future<MagicResponse> _answer(String call) async {
    calls.add(call);

    return MagicResponse(data: null, statusCode: 200);
  }

  @override
  void addInterceptor(MagicNetworkInterceptor interceptor) {}

  @override
  Future<MagicResponse> index(
    String resource, {
    Map<String, dynamic>? filters,
    Map<String, String>? headers,
  }) => _answer('index $resource');

  @override
  Future<MagicResponse> show(
    String resource,
    String id, {
    Map<String, String>? headers,
  }) => _answer('show $resource $id');

  @override
  Future<MagicResponse> store(
    String resource,
    Map<String, dynamic> data, {
    Map<String, String>? headers,
  }) => _answer('store $resource');

  @override
  Future<MagicResponse> update(
    String resource,
    String id,
    Map<String, dynamic> data, {
    Map<String, String>? headers,
  }) => _answer('update $resource $id');

  @override
  Future<MagicResponse> destroy(
    String resource,
    String id, {
    Map<String, String>? headers,
  }) => _answer('destroy $resource $id');

  @override
  Future<MagicResponse> get(
    String url, {
    Map<String, dynamic>? query,
    Map<String, String>? headers,
  }) => _answer('get $url');

  @override
  Future<MagicResponse> post(
    String url, {
    dynamic data,
    Map<String, String>? headers,
  }) => _answer('post $url');

  @override
  Future<MagicResponse> put(
    String url, {
    dynamic data,
    Map<String, String>? headers,
  }) => _answer('put $url');

  @override
  Future<MagicResponse> delete(String url, {Map<String, String>? headers}) =>
      _answer('delete $url');

  @override
  Future<MagicResponse> upload(
    String url, {
    required Map<String, dynamic> data,
    required Map<String, dynamic> files,
    Map<String, String>? headers,
  }) => _answer('upload $url');
}

/// A driver written for [SendsRequests] before `Http.withoutSession` existed.
class _SendingDriver extends _OldDriver implements SendsRequests {
  @override
  Future<MagicResponse> send(
    MagicRequest request,
    MagicRequestOptions options,
  ) => _answer('send ${request.method} ${request.url}');
}

void main() {
  setUp(() {
    MagicApp.reset();
    Magic.flush();
  });

  group('a driver that only implements NetworkDriver', () {
    late _OldDriver driver;

    setUp(() {
      driver = _OldDriver();
      Magic.app.setInstance('network', driver);
    });

    test('keeps answering every verb it has', () async {
      await Http.index('users');
      await Http.show('users', '1');
      await Http.store('users', <String, dynamic>{});
      await Http.update('users', '1', <String, dynamic>{});
      await Http.destroy('users', '1');
      await Http.get('/a');
      await Http.post('/b');
      await Http.put('/c');
      await Http.delete('/d');
      await Http.upload(
        '/e',
        data: <String, dynamic>{},
        files: <String, dynamic>{},
      );

      expect(driver.calls, <String>[
        'index users',
        'show users 1',
        'store users',
        'update users 1',
        'destroy users 1',
        'get /a',
        'post /b',
        'put /c',
        'delete /d',
        'upload /e',
      ]);
    });

    test('still gets a delete whose query is empty', () async {
      // An interceptor that repeats a request passes on the map the driver
      // handed it, which is empty rather than null.
      await Http.delete('/d', query: <String, dynamic>{});

      expect(driver.calls, <String>['delete /d']);
    });

    test('is refused by name for what only SendsRequests can send', () async {
      final Matcher refused = throwsA(
        isA<UnsupportedError>().having(
          (UnsupportedError error) => error.message,
          'message',
          allOf(contains('SendsRequests'), contains('_OldDriver')),
        ),
      );

      await expectLater(Http.patch('/a'), refused);
      await expectLater(
        Http.delete('/a', data: <String, dynamic>{'password': 'x'}),
        refused,
      );
      await expectLater(
        Http.delete('/a', query: <String, dynamic>{'force': 1}),
        refused,
      );
      await expectLater(
        Http.timeout(const Duration(seconds: 1)).get('/a'),
        refused,
      );
      await expectLater(Http.retry(2).get('/a'), refused);
      expect(driver.calls, isEmpty);
    });

    test('is refused by name for a request without the session', () async {
      final _SendingDriver sending = _SendingDriver();

      for (final _OldDriver bound in <_OldDriver>[driver, sending]) {
        Magic.app.setInstance('network', bound);

        await expectLater(
          Http.withoutSession.post('/a'),
          throwsA(
            isA<UnsupportedError>().having(
              (UnsupportedError error) => error.message,
              'message',
              allOf(
                contains('LeavesSessionOut'),
                contains('${bound.runtimeType}'),
              ),
            ),
          ),
        );
        expect(bound.calls, isEmpty);
      }

      // Everything else SendsRequests stands for still goes out.
      await Http.patch('/a');
      expect(sending.calls, <String>['send PATCH /a']);
    });
  });

  group('PendingRequest', () {
    test('is not changed by the calls that build on it', () async {
      final FakeNetworkDriver fake = Http.fake(
        (MagicRequest request) => Http.response(null, 503),
      );
      final PendingRequest base = Http.timeout(const Duration(seconds: 1));

      await base.retry(2).get('/retried');
      await base.get('/once');
      await base.post('/written');

      expect(
        fake.recorded.map(((MagicRequest, MagicResponse) e) => e.$1.url),
        <String>['/retried', '/retried', '/once', '/written'],
      );
    });

    test('keeps the retry when the timeout comes after it', () async {
      final FakeNetworkDriver fake = Http.fake(
        (MagicRequest request) => Http.response(null, 503),
      );

      await Http.retry(3).timeout(const Duration(seconds: 1)).get('/items');

      fake.assertSentCount(3);
    });

    test('leaves the session out of the requests it was asked for', () async {
      final FakeNetworkDriver fake = Http.fake();
      final PendingRequest base = Http.timeout(const Duration(seconds: 1));

      await base.withoutSession.get('/marked');
      await base.get('/plain');

      expect(
        fake.recorded.map(
          ((MagicRequest, MagicResponse) e) => (e.$1.url, e.$1.withoutSession),
        ),
        <(String, bool)>[('/marked', true), ('/plain', false)],
      );
    });

    test('refuses to retry a write, and sends nothing', () async {
      final FakeNetworkDriver fake = Http.fake();
      final PendingRequest request = Http.retry(2);
      final Matcher refused = throwsA(
        isA<StateError>().having(
          (StateError error) => error.message,
          'message',
          contains('twice'),
        ),
      );

      await expectLater(request.post('/a'), refused);
      await expectLater(request.put('/a'), refused);
      await expectLater(request.patch('/a'), refused);
      await expectLater(request.delete('/a'), refused);
      fake.assertNothingSent();
    });
  });

  group('MagicRequestOptions.delayBeforeRetry', () {
    const MagicRequestOptions options = MagicRequestOptions(
      attempts: 4,
      retryDelay: Duration(milliseconds: 100),
    );

    MagicResponse answer(int status, [String? retryAfter]) => MagicResponse(
      data: null,
      statusCode: status,
      headers: <String, dynamic>{'retry-after': ?retryAfter},
    );

    test('doubles per attempt, plus at most half as jitter', () {
      for (final (int attempt, int base) in <(int, int)>[
        (1, 100),
        (2, 200),
        (3, 400),
      ]) {
        for (int i = 0; i < 50; i++) {
          final Duration wait = options.delayBeforeRetry(
            answer(503),
            attempt: attempt,
          )!;

          expect(wait.inMicroseconds, greaterThanOrEqualTo(base * 1000));
          expect(wait.inMicroseconds, lessThanOrEqualTo(base * 1500));
        }
      }
    });

    test('defaults to 200 ms', () {
      expect(
        const MagicRequestOptions().retryDelay,
        const Duration(milliseconds: 200),
      );
    });

    test('is null once the attempts are spent, or when none were asked', () {
      expect(options.delayBeforeRetry(answer(503), attempt: 4), isNull);
      expect(
        const MagicRequestOptions().delayBeforeRetry(answer(503), attempt: 1),
        isNull,
      );
    });

    test('honours a Retry-After of up to ten seconds', () {
      expect(
        options.delayBeforeRetry(answer(503, '0'), attempt: 1),
        Duration.zero,
      );
      expect(
        options.delayBeforeRetry(answer(503, '10'), attempt: 1),
        const Duration(seconds: 10),
      );
      expect(options.delayBeforeRetry(answer(503, '11'), attempt: 1), isNull);
    });

    test('reads Retry-After however the header is cased', () {
      final MagicResponse stubbed = MagicResponse(
        data: null,
        statusCode: 503,
        headers: <String, dynamic>{'Retry-After': '7'},
      );

      expect(
        options.delayBeforeRetry(stubbed, attempt: 1),
        const Duration(seconds: 7),
      );
    });

    test('backs off as usual on a Retry-After that is not seconds', () {
      for (final String value in <String>[
        'Wed, 21 Oct 2026 07:28:00 GMT',
        '-5',
      ]) {
        final Duration wait = options.delayBeforeRetry(
          answer(503, value),
          attempt: 1,
        )!;

        expect(wait.inMilliseconds, inInclusiveRange(100, 150));
      }
    });

    test('retries only what a second try can cure', () {
      bool retries(MagicResponse response) =>
          options.delayBeforeRetry(response, attempt: 1) != null;

      expect(<int>[502, 503, 504].map(answer).every(retries), isTrue);
      expect(
        <int>[200, 401, 404, 408, 429, 500, 501].map(answer).any(retries),
        isFalse,
      );
      expect(
        MagicNetworkFailure.values.where((MagicNetworkFailure kind) {
          return retries(Http.failure(kind));
        }),
        <MagicNetworkFailure>[
          MagicNetworkFailure.connection,
          MagicNetworkFailure.timeout,
        ],
      );
    });
  });

  group('MagicResponse.failure', () {
    test('is null for an answer and unknown for a bare status 0', () {
      expect(MagicResponse(data: null, statusCode: 500).failure, isNull);
      expect(
        MagicResponse(data: null, statusCode: 0).failure,
        MagicNetworkFailure.unknown,
      );
    });

    test('a MagicError built from a response reads the kind from it', () {
      expect(
        MagicError(response: Http.failure(MagicNetworkFailure.timeout)).failure,
        MagicNetworkFailure.timeout,
      );
      expect(MagicError(response: Http.response(null, 500)).failure, isNull);
    });
  });

  group('FakeNetworkDriver', () {
    test('records and stubs patch', () async {
      final FakeNetworkDriver fake = Http.fake(<String, MagicResponse>{
        'users/*': Http.response(<String, dynamic>{'id': 1}),
      });

      final MagicResponse response = await Http.patch(
        '/users/1',
        data: <String, dynamic>{'name': 'Ada'},
        headers: <String, String>{'X-Probe': 'yes'},
      );

      expect(response['id'], 1);
      fake.assertSent(
        (MagicRequest request) =>
            request.method == 'PATCH' &&
            request.url == '/users/1' &&
            request.data['name'] == 'Ada' &&
            request.headers['X-Probe'] == 'yes',
      );
    });

    test('stubs and records a request without the session', () async {
      final FakeNetworkDriver fake = Http.fake(<String, MagicResponse>{
        'auth/*': Http.response(<String, dynamic>{'token': 'new'}),
      }).preventStrayRequests();

      final MagicResponse response = await Http.withoutSession.post(
        '/auth/login',
        data: <String, dynamic>{'email': 'ada@example.com'},
      );

      expect(response['token'], 'new');
      fake.assertSentCount(1);
      fake.assertSent(
        (MagicRequest request) =>
            request.method == 'POST' &&
            request.url == '/auth/login' &&
            request.data['email'] == 'ada@example.com' &&
            request.withoutSession,
      );
    });

    test('records the body and the query of a delete', () async {
      final FakeNetworkDriver fake = Http.fake();

      await Http.delete(
        '/user',
        data: <String, dynamic>{'password': 'secret'},
        query: <String, dynamic>{'force': 1},
        headers: <String, String>{'X-Probe': 'yes'},
      );

      final MagicRequest request = fake.recorded.single.$1;
      expect(request.method, 'DELETE');
      expect(request.data, <String, dynamic>{'password': 'secret'});
      expect(request.queryParameters, <String, dynamic>{'force': 1});
      expect(request.headers['X-Probe'], 'yes');
    });

    test('Http.failure stubs a transport failure of a kind', () async {
      Http.fake(<String, MagicResponse>{
        'items': Http.failure(MagicNetworkFailure.connection),
      });

      final MagicResponse response = await Http.get('/items');

      expect(response.statusCode, 0);
      expect(response.failed, isTrue);
      expect(response.data, isNull);
      expect(response.failure, MagicNetworkFailure.connection);
    });

    test('a sequence answers a failure first and a success next, without '
        'waiting', () async {
      final FakeNetworkDriver fake = Http.fake()
        ..stubSequence('items', <MagicResponse>[
          Http.failure(MagicNetworkFailure.timeout),
          Http.response(<String, dynamic>{'ok': true}),
        ]);

      final MagicResponse response = await Http.retry(
        3,
        delay: const Duration(hours: 1),
      ).get('/items');

      expect(response['ok'], isTrue);
      fake.assertSentCount(2);
      expect(fake.recorded.first.$2.failure, MagicNetworkFailure.timeout);
    });

    test('a sequence repeats its last answer', () async {
      Http.fake().stubSequence('items', <MagicResponse>[
        Http.response(null, 503),
        Http.response(null, 404),
      ]);

      final List<int> statuses = <int>[
        for (int i = 0; i < 3; i++) (await Http.get('/items')).statusCode,
      ];

      expect(statuses, <int>[503, 404, 404]);
    });

    test('a callback can script the same', () async {
      int calls = 0;
      Http.fake(
        (MagicRequest request) => ++calls == 1
            ? Http.failure(MagicNetworkFailure.connection)
            : Http.response(null, 200),
      );

      final MagicResponse response = await Http.retry(2).get('/items');

      expect(response.statusCode, 200);
      expect(calls, 2);
    });
  });
}
