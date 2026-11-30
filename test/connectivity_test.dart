//isOffline decides whether a photo save is refused up front; watchReconnect
//decides when a queued like and a deck that failed to load are retried.

import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foitifinder/services/connectivity.dart';

void main() {
  group('isOffline', () {
    test('no connection at all is offline', () {
      expect(isOffline([ConnectivityResult.none]), isTrue);
      expect(isOffline(const []), isTrue);
    });

    test('any real connection is not', () {
      expect(isOffline([ConnectivityResult.wifi]), isFalse);
      expect(isOffline([ConnectivityResult.mobile]), isFalse);
      expect(
        isOffline([ConnectivityResult.vpn, ConnectivityResult.mobile]),
        isFalse,
      );
    });
  });

  group('watchReconnect', () {
    late StreamController<List<ConnectivityResult>> changes;
    late int reconnects;
    late ReconnectWatch watch;

    setUp(() {
      changes = StreamController<List<ConnectivityResult>>();
      reconnects = 0;
      watch = watchReconnect(
        () => reconnects++,
        changes: changes.stream,
        settle: const Duration(milliseconds: 10),
      );
    });

    tearDown(() {
      watch.cancel();
      changes.close();
    });

    Future<void> emit(ConnectivityResult result) async {
      changes.add([result]);
      await Future<void>.delayed(const Duration(milliseconds: 30));
    }

    test('coming back online fires once', () async {
      await emit(ConnectivityResult.wifi);
      await emit(ConnectivityResult.none);
      await emit(ConnectivityResult.wifi);
      expect(reconnects, 1);
    });

    test('switching networks without dropping out does not fire', () async {
      await emit(ConnectivityResult.wifi);
      await emit(ConnectivityResult.mobile);
      expect(reconnects, 0);
    });

    test('dropping out again before it settles cancels the retry', () async {
      await emit(ConnectivityResult.none);
      changes.add([ConnectivityResult.wifi]);
      changes.add([ConnectivityResult.none]);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(reconnects, 0);
    });

    test('cancelling drops a retry that is still waiting', () async {
      await emit(ConnectivityResult.none);
      changes.add([ConnectivityResult.wifi]);
      await Future<void>.delayed(Duration.zero);
      watch.cancel();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(reconnects, 0);
    });
  });
}
