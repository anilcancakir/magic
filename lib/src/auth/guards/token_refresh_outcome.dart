/// How a token refresh of a `BaseGuard` ended, for whoever decides about the
/// session afterwards.
enum TokenRefreshOutcome {
  /// A new token is held.
  refreshed,

  /// The server refused the refresh token, the guard had none to send, or the
  /// session was over by the end. An override of `refreshToken()` that answers
  /// false for a reason of its own counts as this.
  refused,

  /// Nobody judged the refresh token: no answer came, the server could not
  /// give one, or this device failed to store it. No session ends on it.
  undecided;

  /// The outcome of a refresh the server answered with [statusCode], which is
  /// no success. Only a 4xx is about the refresh token, except a 408 and a 429,
  /// which are about the request.
  factory TokenRefreshOutcome.ofFailure(int statusCode) => switch (statusCode) {
    408 || 429 => undecided,
    >= 400 && < 500 => refused,
    _ => undecided,
  };
}
