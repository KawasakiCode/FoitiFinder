//watchForSignOut decides when the app resets to the login screen. Firing too
//rarely is the bug it exists for (logout and account deletion that left the
//user on the main screen); firing too often would throw away a fresh launch.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:foitifinder/wrappers/sign_out_reset.dart';

void main() {
  late StreamController<String?> users;
  late int resets;

  setUp(() {
    users = StreamController<String?>();
    resets = 0;
    watchForSignOut(users.stream, () => resets++);
  });

  tearDown(() => users.close());

  Future<void> emit(String? user) async {
    users.add(user);
    await Future<void>.delayed(Duration.zero);
  }

  test('signing out after being signed in resets', () async {
    await emit('uid-1');
    await emit(null);
    expect(resets, 1);
  });

  test('a launch with nobody signed in does not reset', () async {
    //authStateChanges opens with the current state, which here is null
    await emit(null);
    expect(resets, 0);
  });

  test('every sign-out resets, not just the first', () async {
    await emit('uid-1');
    await emit(null);
    await emit('uid-2');
    await emit(null);
    expect(resets, 2);
  });

  test('switching straight to another user is not a sign-out', () async {
    await emit('uid-1');
    await emit('uid-2');
    expect(resets, 0);
  });

  test('repeated nulls after a sign-out reset only once', () async {
    await emit('uid-1');
    await emit(null);
    await emit(null);
    expect(resets, 1);
  });
}
