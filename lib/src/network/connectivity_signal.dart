import 'package:flutter/foundation.dart';

import 'magic_response.dart';

/// Holds what `Http.online` answers, fed by the requests the facade sends.
@internal
abstract final class ConnectivitySignal {
  static final ValueNotifier<bool> _online = ValueNotifier<bool>(true);

  /// Counts the resets, so that a request sent before one says nothing after.
  static int _generation = 0;

  static ValueListenable<bool> get online => _online;

  /// Hand [answer] on, noting on the way whether anybody answered.
  static Future<MagicResponse> observe(Future<MagicResponse> answer) async {
    final int generation = _generation;
    final MagicResponse response = await answer;
    if (generation != _generation) return response;

    // A cancelled request and a refused certificate say nothing about the
    // link, so they leave the value as it is.
    switch (response.failure) {
      case null:
        _online.value = true;
      case MagicNetworkFailure.connection || MagicNetworkFailure.timeout:
        _online.value = false;
      case MagicNetworkFailure.certificate || MagicNetworkFailure.unknown:
        break;
    }

    return response;
  }

  static void reset() {
    _generation++;
    _online.value = true;
  }
}
