//Wherever somebody quits setup, the next launch puts them back on that step.
//
//THE BUG THIS COMES FROM. Setup was decided in two places that could
//disagree: SetupWrapper picked a screen on launch from the cached profile,
//and each screen pushed the next by hand. The photo step saved to the server
//and never told the cache, so a user who closed the app straight after
//uploading was asked for photos again on the next launch. The age step and
//the last step had the same hole, and the profile-details step left nothing
//behind at all, so quitting there meant redoing the age step.
//
//NOW ONE RULE DECIDES BOTH - nextSetupStep - and these tests are that rule,
//step by step. It is pure on purpose (no Firebase, no providers), so the thing
//that decides where every new user lands can be checked without building the
//app around it.

import 'package:flutter_test/flutter_test.dart';
import 'package:foitifinder/models/user_model.dart';
import 'package:foitifinder/wrappers/setup_steps.dart';

//An account exactly as far through setup as the named arguments say, and no
//further. Each default is the state of a brand-new account.
UserModel account({
  String? handle,
  bool hasPhotos = false,
  DateTime? birthday,
  bool setupDetailsDone = false,
  bool hasFinishedSetUp = false,
}) => UserModel(
  uid: 'uid-me',
  name: 'Me',
  instagramHandle: handle,
  hasPhotos: hasPhotos,
  birthday: birthday,
  setupDetailsDone: setupDetailsDone,
  hasFinishedSetUp: hasFinishedSetUp,
);

final born = DateTime(2003, 5, 1);

void main() {
  group('a brand-new account walks the steps in order', () {
    test('the Instagram handle first', () {
      expect(
        nextSetupStep(user: account(), askedAboutNotifications: false),
        SetupStep.instagram,
      );
    });

    test('then the photos', () {
      expect(
        nextSetupStep(
          user: account(handle: 'me'),
          askedAboutNotifications: false,
        ),
        SetupStep.photos,
      );
    });

    test('then notifications - straight after the photos', () {
      //MOVED HERE FROM THE END OF SETUP. Early enough not to be lost behind
      //fourteen optional questions, late enough that the person has already
      //committed to the account by putting their face on it.
      expect(
        nextSetupStep(
          user: account(handle: 'me', hasPhotos: true),
          askedAboutNotifications: false,
        ),
        SetupStep.notifications,
      );
    });

    test('then the age', () {
      expect(
        nextSetupStep(
          user: account(handle: 'me', hasPhotos: true),
          askedAboutNotifications: true,
        ),
        SetupStep.basics,
      );
    });

    test('then the profile questions', () {
      expect(
        nextSetupStep(
          user: account(handle: 'me', hasPhotos: true, birthday: born),
          askedAboutNotifications: true,
        ),
        SetupStep.details,
      );
    });

    test('then the date preferences', () {
      expect(
        nextSetupStep(
          user: account(
            handle: 'me',
            hasPhotos: true,
            birthday: born,
            setupDetailsDone: true,
          ),
          askedAboutNotifications: true,
        ),
        SetupStep.preferences,
      );
    });

    test('and then the app', () {
      expect(
        nextSetupStep(
          user: account(
            handle: 'me',
            hasPhotos: true,
            birthday: born,
            setupDetailsDone: true,
            hasFinishedSetUp: true,
          ),
          askedAboutNotifications: true,
        ),
        SetupStep.done,
      );
    });
  });

  group('every step leaves something the next launch can read', () {
    //THE ACTUAL QUESTION: for each place somebody could close the app, is
    //there something saved that puts them back on the right screen? The
    //profile-details step is the one that needed a flag of its own, because
    //all fourteen of its questions are optional and skipping them all leaves
    //nothing else behind.
    test('quitting on the profile questions does not redo the age', () {
      expect(
        nextSetupStep(
          user: account(handle: 'me', hasPhotos: true, birthday: born),
          askedAboutNotifications: true,
        ),
        isNot(SetupStep.basics),
      );
    });

    test('quitting after the photos does not ask for them again', () {
      //THE REPORTED BUG. has_photos is set, so the photos step is over no
      //matter what happens next.
      expect(
        nextSetupStep(
          user: account(handle: 'me', hasPhotos: true),
          askedAboutNotifications: false,
        ),
        isNot(SetupStep.photos),
      );
    });
  });

  group('a finished account', () {
    test('never sees setup again', () {
      //even with the newer flags unset, as for an account that finished
      //before setup_details_done existed
      expect(
        nextSetupStep(
          user: account(handle: 'me', hasFinishedSetUp: true),
          askedAboutNotifications: true,
        ),
        SetupStep.done,
      );
    });

    test('is asked about notifications on a new phone', () {
      //the permission belongs to the device, not the account
      expect(
        nextSetupStep(
          user: account(handle: 'me', hasFinishedSetUp: true),
          askedAboutNotifications: false,
        ),
        SetupStep.notifications,
      );
    });

    test('still has to add a missing Instagram handle', () {
      //CHECKED AHEAD OF has_finished_set_up, which is what makes the handle
      //required for every account rather than only new ones: the column
      //arrived after people had already finished
      expect(
        nextSetupStep(
          user: account(hasFinishedSetUp: true),
          askedAboutNotifications: true,
        ),
        SetupStep.instagram,
      );
    });
  });

  test('a profile cached by the previous build resumes safely', () {
    //THE CACHE OUTLIVES AN UPDATE. A profile written to disk before
    //setup_details_done existed has no such key, and must read as "not past
    //the step" rather than failing to parse - which would cost the user their
    //session on the first launch after updating.
    final json = account(handle: 'me', hasPhotos: true).toMap()
      ..remove('setup_details_done');

    expect(UserModel.fromJson(json).setupDetailsDone, isFalse);
  });
}
