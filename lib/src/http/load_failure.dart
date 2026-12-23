import '../facades/lang.dart';
import '../network/magic_response.dart';

/// The catalogue key of the message a failed load shows when the response
/// carries none for a person (see [MagicResponse.userMessage]).
const String loadFailedKey = 'magic.load_failed';

/// `magic.load_failed` in the current locale, or the English `Failed to load`
/// while no loaded catalogue has the key, so an app without localization reads
/// what it always did.
String loadFailedMessage() => _translated(loadFailedKey, 'Failed to load');

/// What a refused [response] says when neither the server nor the caller has a
/// sentence for the person: one catalogue key per kind of failure, each with
/// an English default while no loaded catalogue has it.
///
/// No default says "try again" where the write may already have landed.
String requestFailedMessage(MagicResponse response) {
  final (String key, String english) = switch (response) {
    MagicResponse(failure: MagicNetworkFailure.connection) => (
      'magic.connection_failed',
      'Could not reach the server. Check your internet connection.',
    ),
    MagicResponse(failure: MagicNetworkFailure.timeout) => (
      'magic.timed_out',
      'The server took too long to answer.',
    ),
    MagicResponse(statusCode: 429) => (
      'magic.too_many_requests',
      'Too many attempts. Please wait a moment and try again.',
    ),
    MagicResponse(statusCode: 503) => (
      'magic.unavailable',
      'The service is temporarily unavailable. Please try again later.',
    ),
    MagicResponse(serverError: true) => (
      'magic.server_error',
      'Something went wrong on our side. Please try again later.',
    ),
    _ => ('magic.request_failed', 'An error occurred'),
  };

  return _translated(key, english);
}

String _translated(String key, String english) =>
    Lang.has(key) ? Lang.get(key) : english;
