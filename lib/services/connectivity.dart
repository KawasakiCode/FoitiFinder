//Two questions about the network, asked in more than one place: is there one
//at all, and has it just come back.

import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';

/// Whether a connectivity reading means there is no network at all.
///
/// Only "none" counts: wifi with no internet behind it reads as wifi. That
/// case is a request that fails, which the callers already handle.
bool isOffline(List<ConnectivityResult> results) =>
    results.isEmpty || results.every((r) => r == ConnectivityResult.none);

/// Calls [onReconnect] each time the network comes back after being gone.
///
/// ONLY ON THE WAY BACK. Connectivity reports every change, wifi to mobile
/// included, and those are not a reason to retry anything.
///
/// [settle] is how long to wait first: the interface is reported up a moment
/// before requests through it succeed, and a retry that fails in that moment
/// waits for the next reconnect.
ReconnectWatch watchReconnect(
  void Function() onReconnect, {
  Stream<List<ConnectivityResult>>? changes,
  Duration settle = const Duration(seconds: 2),
}) {
  final watch = ReconnectWatch._();
  var wasOffline = false;
  watch._subscription = (changes ?? Connectivity().onConnectivityChanged)
      .listen((results) {
        final offline = isOffline(results);
        watch._pending?.cancel();
        if (!offline && wasOffline) {
          watch._pending = Timer(settle, onReconnect);
        }
        wasOffline = offline;
      });
  return watch;
}

/// A running [watchReconnect]. Cancel it in dispose.
class ReconnectWatch {
  ReconnectWatch._();

  late final StreamSubscription<List<ConnectivityResult>> _subscription;
  Timer? _pending;

  /// Stops watching, and drops a retry that was waiting for [settle] to pass
  /// - one firing after its page is gone would act on a disposed State.
  void cancel() {
    _pending?.cancel();
    _subscription.cancel();
  }
}
