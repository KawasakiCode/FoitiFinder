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

  resetStackTo(navigator, (_) => const AuthWrapper(), () {
    //the next account must not inherit this one's profile, settings or bell
    context.read<SettingsProvider>().clearData();
    context.read<ProfileProvider>().clearData();
    context.read<NotificationsProvider>().clear();
  });
}

/// Replace the whole stack with [home], fading it in, and call [clearAccount]
/// once the pages it replaced are gone.
///
/// ONCE THEY ARE GONE, NOT ONE FRAME LATER. The old pages are not unmounted
/// when pushAndRemoveUntil returns: Flutter keeps a removed route alive until
/// the route above it has finished its transition, so the fade has something
/// to fade over. They are still mounted and still listening to the providers
/// for the whole fade. Clearing after a single frame rebuilt them with no
/// user, and the Profile tab's `currentUser!` threw on every logout - unseen,
/// under the page fading in, but reported to Sentry by every demo visitor,
/// since logging out is how the demo resets.
@visibleForTesting
void resetStackTo(
  NavigatorState navigator,
  WidgetBuilder home,
  VoidCallback clearAccount,
) {
  final route = PageRouteBuilder<void>(
    pageBuilder: (context, _, _) => home(context),
    transitionsBuilder: (_, animation, _, child) =>
        FadeTransition(opacity: animation, child: child),
  );
  navigator.pushAndRemoveUntil(route, (_) => false);

  var cleared = false;
  //and still one frame after that: the transition finishing is what lets the
  //navigator drop the old routes, and the frame after it is when they leave
  //the tree
  void clearAfterFrame() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (cleared) return;
    cleared = true;
    clearAccount();
  });

  //THE STATUS IS READ A FRAME LATER, NOT NOW. Straight after the push, the
  //route's animation is a placeholder that reports itself complete; the
  //navigator swaps in the real fade when it installs the route. Read now, it
  //says the fade is already over - which is how the first version of this
  //fix still cleared one frame in.
  WidgetsBinding.instance.addPostFrameCallback((_) {
    final animation = route.animation;
    if (animation == null || animation.isCompleted) {
      clearAfterFrame();
      return;
    }
    void onStatus(AnimationStatus status) {
      //dismissed too: a fade that never completes must still clear, or the
      //next login would start with this account's profile
      if (status != AnimationStatus.completed &&
          status != AnimationStatus.dismissed) {
        return;
      }
      animation.removeStatusListener(onStatus);
      clearAfterFrame();
    }

    animation.addStatusListener(onStatus);
  });
}
