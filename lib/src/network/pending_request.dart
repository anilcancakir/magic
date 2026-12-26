import 'package:flutter/foundation.dart' show immutable;

import '../foundation/magic.dart';
import 'connectivity_signal.dart';
import 'contracts/network_driver.dart';
import 'contracts/sends_requests.dart';
import 'magic_request_options.dart';
import 'magic_response.dart';

/// A request with its own options, waiting for a verb to send it.
///
/// `Http.timeout`, `Http.retry` and `Http.withoutSession` start one. It is
/// immutable, so one instance can be kept and sent from many times; the driver
/// is resolved on each send.
///
/// ```dart
/// final response = await Http.timeout(const Duration(seconds: 4))
///     .retry(3)
///     .get('/orders');
/// ```
///
/// A verb throws an [UnsupportedError] when the bound driver does not
/// implement [SendsRequests], and after [withoutSession] when it does not
/// implement [LeavesSessionOut].
@immutable
class PendingRequest {
  final MagicRequestOptions _options;

  /// Written on the [MagicRequest] each verb builds, which is where the driver
  /// and its interceptors read it.
  final bool _withoutSession;

  const PendingRequest([
    MagicRequestOptions options = const MagicRequestOptions(),
  ]) : this._(options, false);

  const PendingRequest._(this._options, this._withoutSession);

  /// Limit connecting, sending and each wait for data to [duration], on every
  /// attempt. A body that keeps arriving may take longer in all.
  /// [Duration.zero] means no limit.
  PendingRequest timeout(Duration duration) =>
      PendingRequest._(_options.copyWith(timeout: duration), _withoutSession);

  /// Send a [get] or [bytes] up to [times] times in total, while it ends in a
  /// transport failure ([MagicNetworkFailure.connection] or
  /// [MagicNetworkFailure.timeout]) or a 502, 503 or 504.
  ///
  /// [delay] is the wait after the first attempt, 200 ms unless given; see
  /// [MagicRequestOptions.delayBeforeRetry] for how it grows. The last answer
  /// is returned as it is.
  PendingRequest retry(int times, {Duration? delay}) => PendingRequest._(
    _options.copyWith(attempts: times, retryDelay: delay),
    _withoutSession,
  );

  /// Leave the open session out of the request, as a public sign-in sent while
  /// a guest is signed in needs.
  ///
  /// `AuthInterceptor` attaches no credential to it, whatever signs in or out
  /// on the way, and hands its 401 back without a refresh or a sign-out. An
  /// auth header passed to the verb is sent as it is, and a 401 about it is the
  /// caller's to read. Every other interceptor runs as usual and reads
  /// [MagicRequest.withoutSession].
  ///
  /// ```dart
  /// await Http.withoutSession.post('/auth/login', data: payload);
  /// ```
  PendingRequest get withoutSession => PendingRequest._(_options, true);

  /// Perform a GET request.
  Future<MagicResponse> get(
    String url, {
    Map<String, dynamic>? query,
    Map<String, String>? headers,
  }) {
    return _send(
      MagicRequest(
        url: url,
        headers: headers ?? const {},
        queryParameters: query,
        withoutSession: _withoutSession,
      ),
    );
  }

  /// Perform a GET whose answer is read as bytes (a ZIP, a PDF, an image).
  ///
  /// On a 2xx status [MagicResponse.bytes] is the body; any other answer is
  /// decoded as JSON, so its `message` and `errors` can be read. The timeout
  /// and [retry] apply as to [get].
  ///
  /// Throws an [UnsupportedError] when the bound driver does not implement
  /// `ReadsBytes`.
  Future<MagicResponse> bytes(
    String url, {
    Map<String, dynamic>? query,
    Map<String, String>? headers,
  }) {
    return _send(
      MagicRequest(
        url: url,
        headers: headers ?? const {},
        queryParameters: query,
        withoutSession: _withoutSession,
        wantsBytes: true,
      ),
    );
  }

  /// Perform a POST request. Throws a [StateError] after [retry].
  Future<MagicResponse> post(
    String url, {
    dynamic data,
    Map<String, String>? headers,
  }) => _write('POST', url, data: data, headers: headers);

  /// Perform a PUT request. Throws a [StateError] after [retry].
  Future<MagicResponse> put(
    String url, {
    dynamic data,
    Map<String, String>? headers,
  }) => _write('PUT', url, data: data, headers: headers);

  /// Perform a PATCH request. Throws a [StateError] after [retry].
  Future<MagicResponse> patch(
    String url, {
    dynamic data,
    Map<String, String>? headers,
  }) => _write('PATCH', url, data: data, headers: headers);

  /// Perform a DELETE request. Throws a [StateError] after [retry].
  Future<MagicResponse> delete(
    String url, {
    dynamic data,
    Map<String, dynamic>? query,
    Map<String, String>? headers,
  }) => _write('DELETE', url, data: data, query: query, headers: headers);

  Future<MagicResponse> _write(
    String method,
    String url, {
    dynamic data,
    Map<String, dynamic>? query,
    Map<String, String>? headers,
  }) async {
    if (_options.attempts != null) {
      throw StateError(
        'Http.retry() is for GET, not $method $url: a write that timed out may '
        'have reached the server, so sending it again may act twice.',
      );
    }

    return _send(
      MagicRequest(
        url: url,
        method: method,
        headers: headers ?? const {},
        data: data,
        queryParameters: query,
        withoutSession: _withoutSession,
      ),
    );
  }

  Future<MagicResponse> _send(MagicRequest request) async {
    final Object driver = Magic.make<NetworkDriver>('network');

    // First, as sending it unmarked would give the session's token away.
    if (_withoutSession && driver is! LeavesSessionOut) {
      throw UnsupportedError(
        'Http.withoutSession needs a network driver that implements '
        'LeavesSessionOut, and ${driver.runtimeType} does not.',
      );
    }

    if (request.wantsBytes && driver is! ReadsBytes) {
      throw UnsupportedError(
        'Http.bytes needs a network driver that implements ReadsBytes, and '
        '${driver.runtimeType} does not.',
      );
    }

    if (driver is! SendsRequests) {
      throw UnsupportedError(
        'Http.patch, Http.timeout, Http.retry and Http.delete with data or a '
        'query need a network driver that implements SendsRequests, and '
        '${driver.runtimeType} does not.',
      );
    }

    return ConnectivitySignal.observe(driver.send(request, _options));
  }
}
