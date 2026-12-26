import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import '../contracts/magic_network_interceptor.dart';
import '../contracts/network_driver.dart';
import '../contracts/sends_requests.dart';
import '../magic_request_options.dart';
import '../magic_response.dart';

/// Callback signature for dynamic request handling.
///
/// [FutureOr] rather than a bare [MagicResponse] so a stub may answer
/// asynchronously. A synchronous stub is still the common case and still
/// compiles unchanged; what the Future admits is a test that needs a request
/// to stay OUTSTANDING while it does something else, which is the only way to
/// script a concurrency case ("a sign-out arrives while the handshake is still
/// in the air"). A stub that must answer before it returns cannot open that
/// window at all.
typedef FakeRequestHandler = FutureOr<MagicResponse> Function(
  MagicRequest request,
);

/// Thrown when a stray request is made while [FakeNetworkDriver.preventStrayRequests] is enabled.
///
/// Extends [StateError] for compatibility with tests asserting [StateError],
/// and implements [Exception] for compatibility with tests asserting [Exception].
class StrayRequestException extends StateError implements Exception {
  StrayRequestException(super.message);
}

/// A fake network driver for testing.
///
/// Records all requests and allows stubbing responses via URL patterns,
/// maps, or callback handlers. Inspired by Laravel's `Http::fake()`.
///
/// ```dart
/// final fake = FakeNetworkDriver();
/// fake.stub('users/*', MagicResponse(data: {'id': 1}, statusCode: 200));
///
/// final response = await fake.get('/users/42');
/// fake.assertSent((r) => r.url.contains('users'));
/// ```
class FakeNetworkDriver implements NetworkDriver, LeavesSessionOut, ReadsBytes {
  /// Recorded request/response pairs.
  final List<(MagicRequest, MagicResponse)> recorded = [];

  final List<_Stub> _stubs = [];
  bool _preventStrayRequests = false;

  /// Creates a [FakeNetworkDriver].
  ///
  /// [stubs] accepts:
  /// - `null` — all requests return 200 with empty data
  /// - `Map<String, MagicResponse>` — URL pattern to response mapping
  /// - `FakeRequestHandler` — callback receiving [MagicRequest], returning
  ///   [MagicResponse] or `Future<MagicResponse>`
  ///
  /// Throws an [ArgumentError] for anything else. The easy one to hit is a
  /// callback with a branch that answers null: its type is
  /// `Future<MagicResponse?> Function(MagicRequest)`.
  FakeNetworkDriver({dynamic stubs}) {
    if (stubs is Map<String, MagicResponse>) {
      for (final entry in stubs.entries) {
        _stubs.add(_Stub.pattern(entry.key, entry.value));
      }
    } else if (stubs is FakeRequestHandler) {
      _stubs.add(_Stub.callback(stubs));
    } else if (stubs != null && !(stubs is Map && stubs.isEmpty)) {
      // A bare `{}` is a Map<dynamic, dynamic>, and holds no stub to lose.
      throw ArgumentError(
        'expected a Map<String, MagicResponse> or a '
            'FutureOr<MagicResponse> Function(MagicRequest), '
            'got ${stubs.runtimeType}',
        'stubs',
      );
    }
  }

  /// Register a URL pattern stub.
  ///
  /// Later calls take priority over earlier ones (inserted at index 0).
  FakeNetworkDriver stub(String urlPattern, MagicResponse response) {
    _stubs.insert(0, _Stub.pattern(urlPattern, response));
    return this;
  }

  /// Register a URL pattern stub that answers with [responses] in order, then
  /// keeps repeating the last one.
  ///
  /// Each attempt of a retried request takes the next answer:
  ///
  /// ```dart
  /// fake.stubSequence('orders', [
  ///   Http.failure(MagicNetworkFailure.timeout),
  ///   Http.response({'data': []}),
  /// ]);
  /// ```
  FakeNetworkDriver stubSequence(
    String urlPattern,
    List<MagicResponse> responses,
  ) {
    _stubs.insert(0, _Stub.sequence(urlPattern, responses));
    return this;
  }

  /// Register a URL pattern stub that answers through [handler], with the
  /// priority rules of [stub].
  ///
  /// A handler that returns a Future holds its request in flight while the
  /// other stubs keep answering:
  ///
  /// ```dart
  /// final held = Completer<MagicResponse>();
  /// fake.stubUsing('orders/*', (request) => held.future);
  /// ```
  ///
  /// The request enters [recorded] when the handler answers, so a held one is
  /// not there yet and follows the requests answered in the meantime.
  FakeNetworkDriver stubUsing(String urlPattern, FakeRequestHandler handler) {
    _stubs.insert(0, _Stub.handler(urlPattern, handler));
    return this;
  }

  /// Enable strict mode — unmatched requests throw [StrayRequestException].
  FakeNetworkDriver preventStrayRequests() {
    _preventStrayRequests = true;
    return this;
  }

  // ---------------------------------------------------------------------------
  // Assertions
  // ---------------------------------------------------------------------------

  /// Assert that at least one recorded request matches [predicate].
  void assertSent(bool Function(MagicRequest request) predicate) {
    if (!recorded.any((entry) => predicate(entry.$1))) {
      throw AssertionError('Expected a matching request but none was found.');
    }
  }

  /// Assert that no recorded request matches [predicate].
  void assertNotSent(bool Function(MagicRequest request) predicate) {
    if (recorded.any((entry) => predicate(entry.$1))) {
      throw AssertionError('Expected no matching request but one was found.');
    }
  }

  /// Assert that no requests were recorded at all.
  void assertNothingSent() {
    if (recorded.isNotEmpty) {
      throw AssertionError(
        'Expected no requests but ${recorded.length} were recorded.',
      );
    }
  }

  /// Assert that exactly [expected] requests were recorded.
  void assertSentCount(int expected) {
    if (recorded.length != expected) {
      throw AssertionError(
        'Expected $expected requests but ${recorded.length} were recorded.',
      );
    }
  }

  /// Reset all recorded requests for reuse.
  void reset() {
    recorded.clear();
    _stubs.clear();
    _preventStrayRequests = false;
  }

  // ---------------------------------------------------------------------------
  // NetworkDriver — Raw HTTP Methods
  // ---------------------------------------------------------------------------

  @override
  Future<MagicResponse> get(
    String url, {
    Map<String, dynamic>? query,
    Map<String, String>? headers,
  }) async {
    return _handle(
      MagicRequest(
        url: url,
        method: 'GET',
        headers: headers ?? const {},
        queryParameters: query,
      ),
    );
  }

  @override
  Future<MagicResponse> post(
    String url, {
    dynamic data,
    Map<String, String>? headers,
  }) async {
    return _handle(
      MagicRequest(
        url: url,
        method: 'POST',
        headers: headers ?? const {},
        data: data,
      ),
    );
  }

  @override
  Future<MagicResponse> put(
    String url, {
    dynamic data,
    Map<String, String>? headers,
  }) async {
    return _handle(
      MagicRequest(
        url: url,
        method: 'PUT',
        headers: headers ?? const {},
        data: data,
      ),
    );
  }

  @override
  Future<MagicResponse> delete(
    String url, {
    Map<String, String>? headers,
  }) async {
    return _handle(
      MagicRequest(url: url, method: 'DELETE', headers: headers ?? const {}),
    );
  }

  @override
  Future<MagicResponse> upload(
    String url, {
    required Map<String, dynamic> data,
    required Map<String, dynamic> files,
    Map<String, String>? headers,
  }) async {
    return _handle(
      MagicRequest(
        url: url,
        method: 'POST',
        headers: headers ?? const {},
        data: <String, dynamic>{...data, ...files},
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // SendsRequests
  // ---------------------------------------------------------------------------

  /// Records every attempt and retries as a real driver does, without the
  /// waits. The timeout is ignored: stub `Http.failure` to script one.
  @override
  Future<MagicResponse> send(
    MagicRequest request,
    MagicRequestOptions options,
  ) async {
    for (int attempt = 1; ; attempt++) {
      final answer = await _handle(request);
      if (options.delayBeforeRetry(answer, attempt: attempt) == null) {
        return answer;
      }
    }
  }

  // ---------------------------------------------------------------------------
  // NetworkDriver — RESTful Resource Methods
  // ---------------------------------------------------------------------------

  @override
  Future<MagicResponse> index(
    String resource, {
    Map<String, dynamic>? filters,
    Map<String, String>? headers,
  }) async {
    return get('/$resource', query: filters, headers: headers);
  }

  @override
  Future<MagicResponse> show(
    String resource,
    String id, {
    Map<String, String>? headers,
  }) async {
    return get('/$resource/$id', headers: headers);
  }

  @override
  Future<MagicResponse> store(
    String resource,
    Map<String, dynamic> data, {
    Map<String, String>? headers,
  }) async {
    return post('/$resource', data: data, headers: headers);
  }

  @override
  Future<MagicResponse> update(
    String resource,
    String id,
    Map<String, dynamic> data, {
    Map<String, String>? headers,
  }) async {
    return put('/$resource/$id', data: data, headers: headers);
  }

  @override
  Future<MagicResponse> destroy(
    String resource,
    String id, {
    Map<String, String>? headers,
  }) async {
    return delete('/$resource/$id', headers: headers);
  }

  // ---------------------------------------------------------------------------
  // NetworkDriver — Interceptor (no-op)
  // ---------------------------------------------------------------------------

  @override
  void addInterceptor(MagicNetworkInterceptor interceptor) {
    // No-op for fake driver.
  }

  // ---------------------------------------------------------------------------
  // Internal
  // ---------------------------------------------------------------------------

  Future<MagicResponse> _handle(MagicRequest request) async {
    // A copy, since a test may add a stub while a handler is still awaited.
    for (final stub in List.of(_stubs)) {
      final response = await stub.match(request);
      if (response != null) {
        recorded.add((request, response));
        return response;
      }
    }

    if (_preventStrayRequests) {
      throw StrayRequestException(
        'Unexpected request: ${request.method} ${request.url}. '
        'No matching stub found and stray requests are prevented.',
      );
    }

    final defaultResponse = MagicResponse(
      data: request.wantsBytes ? Uint8List(0) : <String, dynamic>{},
      statusCode: 200,
    );
    recorded.add((request, defaultResponse));
    return defaultResponse;
  }
}

// ---------------------------------------------------------------------------
// Private stub matcher
// ---------------------------------------------------------------------------

class _Stub {
  /// The URLs this stub answers; null answers every request.
  final RegExp? _pattern;
  final List<MagicResponse> _responses;
  final FakeRequestHandler? _handler;
  int _answered = 0;

  _Stub.pattern(String pattern, MagicResponse response)
    : this.sequence(pattern, [response]);

  _Stub.sequence(String pattern, List<MagicResponse> responses)
    : assert(responses.isNotEmpty, 'A sequence needs at least one response.'),
      _pattern = _compile(pattern),
      _responses = responses,
      _handler = null;

  _Stub.handler(String pattern, FakeRequestHandler handler)
    : _pattern = _compile(pattern),
      _responses = const [],
      _handler = handler;

  _Stub.callback(FakeRequestHandler handler)
    : _pattern = null,
      _responses = const [],
      _handler = handler;

  static RegExp _compile(String pattern) =>
      RegExp('^${RegExp.escape(pattern).replaceAll(r'\*', '.*')}\$');

  FutureOr<MagicResponse?> match(MagicRequest request) {
    if (!_covers(request.url)) return null;

    final handler = _handler;
    if (handler != null) return handler(request);

    return _responses[min(_answered++, _responses.length - 1)];
  }

  bool _covers(String url) {
    final pattern = _pattern;
    if (pattern == null) return true;

    // Strip leading slash for matching, try both with and without.
    final normalizedUrl = url.startsWith('/') ? url.substring(1) : url;

    return pattern.hasMatch(url) || pattern.hasMatch(normalizedUrl);
  }
}
