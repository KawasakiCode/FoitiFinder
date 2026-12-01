//What happens when the signed-in user stops being signed in - by logging out,
//deleting the account, or the backend saying the account is gone.
//
//WHY THIS IS NOT LEFT TO AuthWrapper. AuthWrapper is the app's home route and
//does rebuild to LoginPage on sign-out - but only while it is still on the
//navigator's stack. continueSetup clears the stack on every setup step, so a
//user who went through setup in this session has MainScreen at the bottom
//with no AuthWrapper beneath it. Signing out then changed nothing on screen:
//logout had to push a bare LoginPage (which could not log anyone in, having
//no AuthWrapper to hand over to), and deleting an account left the main
//screen up with no user behind it.
//
//So the reset listens to Firebase directly and rebuilds the stack from a
//fresh AuthWrapper, wherever the user happened to be. Every way of signing
//out only has to sign out.

import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'package:foitifinder/providers/notifications_provider.dart';
import 'package:foitifinder/providers/profile_provider.dart';
import 'package:foitifinder/providers/settings_providers.dart';
import 'package:foitifinder/wrappers/auth_wrapper.dart';
import 'package:foitifinder/wrappers/internet_wrapper.dart';

/// The app's one navigator, so the reset can reach it from outside the tree.
final GlobalKey<NavigatorState> rootNavigatorKey = GlobalKey<NavigatorState>();

/// Calls [onSignedOut] each time [users] goes from a user to no user.
///
/// ONLY ON THE TRANSITION. authStateChanges emits the current state as soon
/// as it is listened to, so a launch with nobody signed in starts with a null
/// - and that is not a sign-out, there was never anyone to sign out.
StreamSubscription<T?> watchForSignOut<T>(
  Stream<T?> users,
  void Function() onSignedOut,
) {
  var signedIn = false;
  return users.listen((user) {
    if (user == null && signedIn) onSignedOut();
    signedIn = user != null;
  });
}

/// Sign out because the server has no account for this login, and say so.
///
/// THE SIGN-OUT USED TO BE SILENT. Firebase accepted the password, the
/// backend answered 404 for the profile (account deleted, banned, or never
/// created - the production demo login before its rows existed), and the app
/// signed out without a word: the login form simply blanked itself, which
/// reads as a bug or a typo. The message goes to the app-wide messenger, so
/// it is still on screen after the reset brings up the login page.
Future<void> signOutMissingAccount(String message) async {
  globalMessengerKey.currentState?.showSnackBar(
    SnackBar(content: Text(message), duration: const Duration(seconds: 6)),
  );
  await FirebaseAuth.instance.signOut();
}

/// Start watching Firebase for sign-outs. Called once, from main.
void watchFirebaseSignOut() {
  watchForSignOut(FirebaseAuth.instance.authStateChanges(), _resetToLogin);
}

void _resetToLogin() {
  final navigator = rootNavigatorKey.currentState;
  if (navigator == null) return;
  final context = navigator.context;

  navigator.pushAndRemoveUntil(
    PageRouteBuilder<void>(
      pageBuilder: (_, _, _) => const AuthWrapper(),
      transitionsBuilder: (_, animation, _, child) =>
          FadeTransition(opacity: animation, child: child),
    ),
    (_) => false,
  );

  //AFTER THE FRAME, so the pages being removed are already out of the tree.
  //Clearing first would rebuild them with no user, and a page that reads the
  //user during build throws - the grey box the Profile tab turned into.
  WidgetsBinding.instance.addPostFrameCallback((_) {
    //the next account must not inherit this one's profile, settings or bell
    context.read<SettingsProvider>().clearData();
    context.read<ProfileProvider>().clearData();
    context.read<NotificationsProvider>().clear();
  });
}
