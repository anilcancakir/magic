import 'package:flutter/foundation.dart' show ValueListenable;

import '../foundation/magic.dart';
import '../network/connectivity_signal.dart';
import '../network/contracts/network_driver.dart';
import '../network/drivers/fake_network_driver.dart';
import '../network/magic_response.dart';
import '../network/pending_request.dart';

const Object _omitted = _Omitted();

class _Omitted {
  const _Omitted();
}

/// The HTTP Facade.
///
/// Provides static access to the network driver for making HTTP requests.
///
/// ```dart
/// final response = await Http.get('/users');
/// if (response.successful) {
///   print(response.data);
/// }
/// ```
class Http {
  static NetworkDriver get _driver => Magic.make<NetworkDriver>('network');

  // ---------------------------------------------------------------------------
  // Connectivity
  // ---------------------------------------------------------------------------

  /// False from a request nobody answered until the next one somebody did.
  ///
  /// It starts as true. A [MagicNetworkFailure.connection] or
  /// [MagicNetworkFailure.timeout] turns it false, and any answer turns it
  /// true again, whatever its status; a retried request counts once, by its
  /// last attempt. A cancelled request and a refused certificate leave it.
  /// Listeners hear of a change only.
  ///
  /// It is not a check of the network and not a promise that the next request
  /// succeeds: nothing is sent to find out, and only the requests of this
  /// facade are seen, not those made on the driver itself.
  ///
  /// ```dart
  /// ValueListenableBuilder<bool>(
  ///   valueListenable: Http.online,
  ///   builder: (context, online, child) =>
  ///       online ? child! : const OfflineBanner(),
  ///   child: const Orders(),
  /// );
  /// ```
  static ValueListenable<bool> get online => ConnectivitySignal.online;

  // ---------------------------------------------------------------------------
  // RESTful Resource Methods
  // ---------------------------------------------------------------------------

  /// Fetch all resources (GET /resource).
  static Future<MagicResponse> index(
    String resource, {
    Map<String, dynamic>? filters,
    Map<String, String>? headers,
  }) {
    return ConnectivitySignal.observe(
      _driver.index(resource, filters: filters, headers: headers),
    );
  }

  /// Fetch a single resource (GET /resource/{id}).
  static Future<MagicResponse> show(
    String resource,
    String id, {
    Map<String, String>? headers,
  }) {
    return ConnectivitySignal.observe(
      _driver.show(resource, id, headers: headers),
    );
  }

  /// Create a new resource (POST /resource).
  static Future<MagicResponse> store(
    String resource,
    Map<String, dynamic> data, {
    Map<String, String>? headers,
  }) {
    return ConnectivitySignal.observe(
      _driver.store(resource, data, headers: headers),
    );
  }

  /// Update a resource (PUT /resource/{id}).
  static Future<MagicResponse> update(
    String resource,
    String id,
    Map<String, dynamic> data, {
    Map<String, String>? headers,
  }) {
    return ConnectivitySignal.observe(
      _driver.update(resource, id, data, headers: headers),
    );
  }

  /// Delete a resource (DELETE /resource/{id}).
  static Future<MagicResponse> destroy(
    String resource,
    String id, {
    Map<String, String>? headers,
  }) {
    return ConnectivitySignal.observe(
      _driver.destroy(resource, id, headers: headers),
    );
  }

  // ---------------------------------------------------------------------------
  // Raw HTTP Methods
  // ---------------------------------------------------------------------------

  /// Perform a GET request.
  static Future<MagicResponse> get(
    String url, {
    Map<String, dynamic>? query,
    Map<String, String>? headers,
  }) {
    return ConnectivitySignal.observe(
      _driver.get(url, query: query, headers: headers),
    );
  }

  /// Perform a GET whose answer is read as bytes; see [PendingRequest.bytes].
  static Future<MagicResponse> bytes(
    String url, {
    Map<String, dynamic>? query,
    Map<String, String>? headers,
  }) {
    return const PendingRequest().bytes(url, query: query, headers: headers);
  }

  /// Perform a POST request.
  static Future<MagicResponse> post(
    String url, {
    dynamic data,
    Map<String, String>? headers,
  }) {
    return ConnectivitySignal.observe(
      _driver.post(url, data: data, headers: headers),
    );
  }

  /// Perform a PUT request.
  static Future<MagicResponse> put(
    String url, {
    dynamic data,
    Map<String, String>? headers,
  }) {
    return ConnectivitySignal.observe(
      _driver.put(url, data: data, headers: headers),
    );
  }

  /// Perform a PATCH request.
  ///
  /// Throws an [UnsupportedError] when the bound driver does not implement
  /// `SendsRequests`.
  static Future<MagicResponse> patch(
    String url, {
    dynamic data,
    Map<String, String>? headers,
  }) {
    return const PendingRequest().patch(url, data: data, headers: headers);
  }

  /// Perform a DELETE request.
  ///
  /// Throws an [UnsupportedError] when [data] or a non-empty [query] is given
  /// and the bound driver does not implement `SendsRequests`:
  /// [NetworkDriver.delete] takes neither. A DELETE without them needs no more
  /// than [NetworkDriver].
  static Future<MagicResponse> delete(
    String url, {
    dynamic data,
    Map<String, dynamic>? query,
    Map<String, String>? headers,
  }) {
    if (data == null && (query == null || query.isEmpty)) {
      return ConnectivitySignal.observe(_driver.delete(url, headers: headers));
    }

    return const PendingRequest().delete(
      url,
      data: data,
      query: query,
      headers: headers,
    );
  }

  /// Upload files via multipart form data.
  static Future<MagicResponse> upload(
    String url, {
    required Map<String, dynamic> data,
    required Map<String, dynamic> files,
    Map<String, String>? headers,
  }) {
    return ConnectivitySignal.observe(
      _driver.upload(url, data: data, files: files, headers: headers),
    );
  }

  // ---------------------------------------------------------------------------
  // Per-Request Options
  // ---------------------------------------------------------------------------

  /// Start a request with its own timeout; see [PendingRequest.timeout].
  static PendingRequest timeout(Duration duration) =>
      const PendingRequest().timeout(duration);

  /// Start a GET that is sent up to [times] times in total; see
  /// [PendingRequest.retry].
  static PendingRequest retry(int times, {Duration? delay}) =>
      const PendingRequest().retry(times, delay: delay);

  /// Start a request that leaves the open session out, such as a public
  /// sign-in; see [PendingRequest.withoutSession].
  ///
  /// Its verbs throw an [UnsupportedError], and send nothing, when the bound
  /// driver does not implement `LeavesSessionOut`.
  static PendingRequest get withoutSession =>
      const PendingRequest().withoutSession;

  // ---------------------------------------------------------------------------
  // Testing Utilities
  // ---------------------------------------------------------------------------

  /// Fake all HTTP requests for testing.
  ///
  /// Replaces the real [NetworkDriver] in the IoC container with a
  /// [FakeNetworkDriver] that returns stubbed responses and records
  /// all requests for assertion.
  ///
  /// [stubs] can be:
  /// - `null` → all requests return 200 empty response
  /// - `Map<String, MagicResponse>` → URL pattern to response mapping
  /// - `FakeRequestHandler` → callback invoked for every request; may answer
  ///   synchronously or return a `Future<MagicResponse>`
  ///
  /// Throws an [ArgumentError] for anything else, a callback that may answer
  /// null included.
  static FakeNetworkDriver fake([dynamic stubs]) {
    final driver = FakeNetworkDriver(stubs: stubs);
    Magic.app.setInstance('network', driver);
    ConnectivitySignal.reset();
    return driver;
  }

  /// Create a stubbed [MagicResponse] for use with [fake].
  static MagicResponse response([
    dynamic data = _omitted,
    int statusCode = 200,
  ]) {
    return MagicResponse(
      data: identical(data, _omitted) ? <String, dynamic>{} : data,
      statusCode: statusCode,
    );
  }

  /// Create the [MagicResponse] a transport failure of [kind] produces, for
  /// use with [fake]: status code 0 and no data.
  static MagicResponse failure(MagicNetworkFailure kind) {
    return MagicResponse(
      data: null,
      statusCode: 0,
      message: 'Faked transport failure: ${kind.name}',
      failure: kind,
    );
  }

  /// Restore the real HTTP driver after faking.
  ///
  /// Removes the fake instance so the next `make()` resolves
  /// the original singleton binding.
  static void unfake() {
    Magic.app.removeInstance('network');
    ConnectivitySignal.reset();
  }
}
