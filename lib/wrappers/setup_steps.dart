//Which setup screen somebody belongs on - decided in exactly one place.
//
//WHY ONE PLACE. Setup used to be decided twice. SetupWrapper picked a screen
//on launch from whatever the cached profile said, and then each screen pushed
//the next one by hand. Those two ways could disagree, and did: the photo step
//saved to the backend, moved on, and never told the cache, so the next launch
//believed the cache and asked for photos again. The final step and the age
//step had the same hole. A user who quit part way was sent to the wrong
//screen, and the wrong screen depended on where they quit.
//
//Now there is one function, [nextSetupStep], that reads the profile and says
//where somebody goes. The wrapper calls it on launch; every step calls
//[continueSetup] after saving, which calls the same function. "Where do I go
//after quitting here" and "where do I go after pressing Continue here" are
//the same question with the same answer, so they cannot drift.
//
//EVERY STEP HAS A WAY TO TELL IT IS DONE, which is what makes resuming work
//wherever somebody stops:
//
//  instagram       the handle column is set
//  photos          has_photos (written by the photo endpoints themselves)
//  notifications   asked on this device (SharedPreferences - see below)
//  basics          birthday is set, since the age is the one required answer
//  details         setup_details_done - the only step with a flag of its
//                  own, because all fourteen of its questions are optional
//                  and skipping them all leaves nothing else behind
//  preferences     has_finished_set_up, written by the last screen
//
//NOTIFICATIONS ARE PER DEVICE ON PURPOSE. The question puts an OS permission
//prompt in front of somebody, and that permission belongs to the phone, not
//the account: a reinstall or a new phone is exactly when it needs asking
//again.

import 'package:flutter/material.dart';
import 'package:foitifinder/main_screen.dart';
import 'package:foitifinder/models/user_model.dart';
import 'package:foitifinder/pages/profile_pages/date_preferences/date_preferences_page.dart';
import 'package:foitifinder/pages/sign_up_set_up/add_photos.dart';
import 'package:foitifinder/pages/sign_up_set_up/instagram_page.dart';
import 'package:foitifinder/pages/sign_up_set_up/notifications_page.dart';
import 'package:foitifinder/pages/sign_up_set_up/profile_details_page.dart';
import 'package:foitifinder/pages/sign_up_set_up/set_up_page.dart';
import 'package:foitifinder/providers/profile_provider.dart';
import 'package:foitifinder/providers/settings_providers.dart';
import 'package:provider/provider.dart';

/// The screens of setup, in order, plus the app itself.
enum SetupStep {
  instagram,
  photos,
  notifications,
  basics,
  details,
  preferences,
  done,
}

/// Where somebody belongs, given their profile and this device.
///
/// PURE, deliberately: no Firebase, no providers, no context. It is the
/// rule, and a rule this load-bearing has to be testable without building
/// the app around it - see test/setup_steps_test.dart.
///
/// Email verification is not here because it is not a setup step: an
/// unverified account has no profile row to read, and SetupWrapper sends it
/// to VerifyEmail before this is ever asked.
SetupStep nextSetupStep({
  required UserModel user,
  required bool askedAboutNotifications,
}) {
  //THE HANDLE COMES FIRST, FOR EVERY ACCOUNT - including ones that finished
  //setup before the column existed, which is why this is checked ahead of
  //has_finished_set_up. It is also the most personal question here, so
  //somebody unwilling to share it finds that out before investing anything.
  if (!user.hasInstagramHandle) return SetupStep.instagram;

  //A FINISHED ACCOUNT never sees setup again, whatever the newer flags say
  //about it - with one exception: a new phone has not been asked about
  //notifications.
  if (user.hasFinishedSetUp) {
    return askedAboutNotifications ? SetupStep.done : SetupStep.notifications;
  }

  if (!user.hasPhotos) return SetupStep.photos;

  //RIGHT AFTER THE PHOTOS. Early enough that it is not lost behind fourteen
  //optional questions; late enough that the person has already committed
  //to the account by putting their face on it.
  if (!askedAboutNotifications) return SetupStep.notifications;

  if (user.birthday == null) return SetupStep.basics;
  if (!user.setupDetailsDone) return SetupStep.details;
  return SetupStep.preferences;
}

/// The screen for [step].
Widget pageForSetupStep(SetupStep step, String uid) => switch (step) {
  SetupStep.instagram => const InstagramPage(),
  SetupStep.photos => const AddPhotos(),
  SetupStep.notifications => const NotificationsPage(),
  SetupStep.basics => const SetUpPage(),
  SetupStep.details => const SetupProfileDetails(),
  SetupStep.preferences => const DatePreferencesPage(isLastSetupStep: true),
  SetupStep.done => MainScreen(uid: uid),
};

/// Leave the current setup screen for whichever comes next.
///
/// CALL IT ONLY AFTER THE STEP'S ANSWER IS SAVED, both to the backend and to
/// ProfileProvider. It reads the provider to decide, so a step that saved to
/// the server and forgot the cache would be sent back to itself - which is
/// the original bug, made visible straight away instead of on the next
/// launch.
///
/// THE STACK IS CLEARED by default: setup screens are a sequence of
/// checkpoints, not a history, and Back from the photo step into the
/// Instagram step it already finished would only be a way to undo progress
/// by accident. [keepThisPage] keeps the current screen underneath for the
/// one place it is worth having - the age step, so Back from the profile
/// questions returns to it with the date still filled in.
void continueSetup(BuildContext context, {bool keepThisPage = false}) {
  final user = context.read<ProfileProvider>().currentUser;
  if (user == null) return;

  final step = nextSetupStep(
    user: user,
    askedAboutNotifications: context
        .read<SettingsProvider>()
        .hasBeenAskedAboutNotifications,
  );
  final route = MaterialPageRoute<void>(
    builder: (_) => pageForSetupStep(step, user.uid),
  );

  if (keepThisPage) {
    Navigator.push(context, route);
  } else {
    Navigator.pushAndRemoveUntil(context, route, (_) => false);
  }
}
