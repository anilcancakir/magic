/// Why an image could not be had: a status other than 200, a body that is not
/// a picture, one past the size cap, a timeout, or a connection that failed.
///
/// The message never carries the address. An image URL can hold a token, and
/// an error travels into logs and crash reports.
final class MagicImageException implements Exception {
  /// An exception that says [message], temporary when [retryIn] is given.
  const MagicImageException(this.message, {this.retryIn});

  /// What went wrong, free of the address that was asked for.
  final String message;

  /// Set when the failure is temporary and says nothing about the picture: a
  /// timeout, a connection that failed, a 408, 429 or 5xx.
  ///
  /// From `MagicImageCache` it is how long the address is left alone before it
  /// is asked again. `MagicImageWire` counts no failures and gives zero. Null
  /// for a failure that keeps the cache's `retryAfter`.
  final Duration? retryIn;

  @override
  String toString() => 'MagicImageException: $message';
}
