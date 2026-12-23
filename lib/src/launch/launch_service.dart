import 'package:flutter/services.dart' show PlatformException;
import 'package:url_launcher/url_launcher.dart';

import '../facades/log.dart';
import 'launch_adapter.dart';

/// Service for launching URLs, emails, phone calls, and SMS.
///
/// This service provides a clean, testable API over the `url_launcher` package,
/// automatically handling URI parsing, error catching, and logging.
class LaunchService {
  final LaunchAdapter _adapter;

  /// Creates a new launch service instance.
  ///
  /// Defaults to using [DefaultLaunchAdapter] if no adapter is provided.
  LaunchService({LaunchAdapter? adapter})
    : _adapter = adapter ?? DefaultLaunchAdapter();

  /// Launches a URL using the specified mode.
  ///
  /// Returns `true` if the URL was successfully launched, `false` otherwise.
  /// Any errors during URI parsing or launching are caught and logged, without
  /// the path, query or user info of the URL.
  ///
  /// [mode] determines how the URL is opened. Defaults to [LaunchMode.externalApplication].
  /// [webOnlyWindowName] is the browsing context on the web, ignored elsewhere.
  Future<bool> url(
    String url, {
    LaunchMode mode = LaunchMode.externalApplication,
    String? webOnlyWindowName,
  }) async {
    if (url.trim().isEmpty) {
      return false;
    }

    final uri = _parse(url);
    if (uri == null) return false;

    return _guard(
      uri,
      () => _adapter.launch(
        uri,
        mode: mode,
        webOnlyWindowName: webOnlyWindowName,
      ),
    );
  }

  /// Launches an email client to send an email.
  ///
  /// Returns `true` if the email client was successfully opened, `false` otherwise.
  ///
  /// [address] is the recipient's email address.
  /// [subject] and [body] are optional and will be pre-filled in the email.
  Future<bool> email(String address, {String? subject, String? body}) async {
    if (address.trim().isEmpty) {
      return false;
    }

    final queryParameters = <String, String>{
      'subject': ?subject,
      'body': ?body,
    };

    final uri = Uri(
      scheme: 'mailto',
      path: address,
      queryParameters: queryParameters.isEmpty ? null : queryParameters,
    );

    return _guard(uri, () => _adapter.launch(uri));
  }

  /// Launches the device's phone dialer.
  ///
  /// Returns `true` if the dialer was successfully opened, `false` otherwise.
  ///
  /// [number] is the phone number to dial.
  Future<bool> phone(String number) async {
    if (number.trim().isEmpty) {
      return false;
    }

    final uri = Uri(scheme: 'tel', path: number);

    return _guard(uri, () => _adapter.launch(uri));
  }

  /// Launches the device's SMS messaging app.
  ///
  /// Returns `true` if the SMS app was successfully opened, `false` otherwise.
  ///
  /// [number] is the recipient's phone number.
  /// [body] is optional and will be pre-filled in the message.
  Future<bool> sms(String number, {String? body}) async {
    if (number.trim().isEmpty) {
      return false;
    }

    final uri = Uri(
      scheme: 'sms',
      path: number,
      queryParameters: body != null ? <String, String>{'body': body} : null,
    );

    return _guard(uri, () => _adapter.launch(uri));
  }

  /// Checks if a URL can be launched.
  ///
  /// Returns `true` if the URL can be handled by the device, `false` otherwise.
  Future<bool> canLaunch(String url) async {
    if (url.trim().isEmpty) {
      return false;
    }

    final uri = _parse(url);
    if (uri == null) return false;

    return _guard(uri, () => _adapter.canLaunch(uri));
  }

  Uri? _parse(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) Log.error('Invalid URL format');

    return uri;
  }

  /// Run [launch], answering false and logging when it throws.
  ///
  /// The log names the scheme, the host of a web link and the kind of error
  /// only. The path and query of a signed link let whoever reads them use it, a
  /// `mailto:`, `tel:` or `sms:` holds a person's address or number (as the
  /// host in `tel://+1234567890`), and the message of a platform exception may
  /// repeat any of it, as may its code: older `url_launcher_android` releases
  /// send the whole native error there.
  Future<bool> _guard(Uri uri, Future<bool> Function() launch) async {
    try {
      return await launch();
    } catch (e) {
      final isWeb = uri.isScheme('http') || uri.isScheme('https');
      final target = isWeb ? '${uri.scheme}://${uri.host}' : '${uri.scheme}:';
      final kind = switch (e) {
        PlatformException(:final code) when RegExp(r'^\w+$').hasMatch(code) =>
          'PlatformException $code',
        _ => '${e.runtimeType}',
      };
      Log.error('Launch failed: $target ($kind)');

      return false;
    }
  }
}
