import '../magic_request_options.dart';
import '../magic_response.dart';

/// A network driver that can send a request of any method with its own options.
///
/// Separate from `NetworkDriver` because a member added there breaks every
/// class that implements it. `Http.patch`, `Http.timeout`, `Http.retry` and an
/// `Http.delete` with data or a query need a driver that implements both, and
/// throw an [UnsupportedError] on one that does not. `Http.withoutSession`
/// needs [LeavesSessionOut].
abstract interface class SendsRequests {
  /// Send [request] as [options] say, repeating it for as long as
  /// [MagicRequestOptions.delayBeforeRetry] answers a wait.
  ///
  /// Returns the last answer, a transport failure included, and never throws
  /// for a failed request.
  Future<MagicResponse> send(MagicRequest request, MagicRequestOptions options);
}

/// A driver whose [send] reads the answer to a [MagicRequest.wantsBytes]
/// request as bytes, which `Http.bytes` needs.
///
/// The body of a 2xx answer is a `Uint8List`. Any other is decoded as for any
/// request (JSON by its content type, else text), and keeps its status when it
/// cannot be. A driver that hands its interceptors a [MagicRequest] of its own
/// copies the mark onto it. A contract of its own, so that a [SendsRequests]
/// driver that does not know the mark is refused with an [UnsupportedError]
/// instead of answering with text.
abstract interface class ReadsBytes implements SendsRequests {}

/// A driver that keeps [MagicRequest.withoutSession] on its way to the
/// interceptors, which `Http.withoutSession` needs.
///
/// A driver that hands its interceptors a [MagicRequest] of its own copies the
/// mark onto it, for `onRequest` and `onError` alike. Lost on the way, the
/// request goes out with the open session's credential. A contract of its own,
/// so that a [SendsRequests] driver that does not know the mark is refused with
/// an [UnsupportedError] instead.
abstract interface class LeavesSessionOut implements SendsRequests {}
