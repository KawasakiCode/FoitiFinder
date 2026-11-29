//The age is the one answer setup will not go on without.
//
//WHY IT IS MANDATORY AND THE REST IS NOT, which is the thing worth writing
//down: a blank birthday does not narrow who somebody is shown to, it takes
//them OUT of the age filter in both directions. backend/visibility.py keeps a
//null birthday against every age range, and skips the reverse check entirely
//for a user who has none - so skipping it means being shown to everybody and
//being shown everybody, the opposite of what skipping it looks like it does.
//It is also the only thing that makes the 18+ column mean anything, because
//is_old_enough(None) passes by design.
//
//AND SKIP STILL HAS TO KEEP IT. Skip means "I would rather not answer the
//rest of this screen", not "discard the date I just picked". Throwing it away
//would send somebody back to this screen on the next launch with nothing to
//tell them what they had done wrong.

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foitifinder/l10n/app_localizations.dart';
import 'package:foitifinder/models/user_model.dart';
import 'package:foitifinder/pages/sign_up_set_up/profile_details_page.dart';
import 'package:foitifinder/pages/sign_up_set_up/set_up_page.dart';
import 'package:foitifinder/providers/profile_provider.dart';
import 'package:foitifinder/providers/settings_providers.dart';
import 'package:foitifinder/widgets/primary_button.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

late AppLocalizations en;

UserModel userWith({DateTime? birthday}) => UserModel(
  uid: 'uid-me',
  name: 'Me',
  hasFinishedSetUp: false,
  hasPhotos: true,
  instagramHandle: 'my.handle',
  birthday: birthday,
);

Future<void> pumpSetUp(WidgetTester tester, UserModel user) async {
  //a widget test loads no app font, so every label measures wider than it
  //does on a device - see notifications_page_test
  tester.view.physicalSize = const Size(1320, 2900);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  SharedPreferences.setMockInitialValues({
    'user_data': jsonEncode(user.toMap()),
  });
  final prefs = await SharedPreferences.getInstance();

  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<ProfileProvider>.value(
          value: ProfileProvider(prefs),
        ),
        ChangeNotifierProvider<SettingsProvider>.value(
          value: SettingsProvider(prefs),
        ),
      ],
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const SetUpPage(),
      ),
    ),
  );
  await tester.pump();
}

VoidCallback? confirmAction(WidgetTester tester) =>
    tester.widget<PrimaryButton>(find.byType(PrimaryButton)).onPressed;

void main() {
  setUpAll(() async {
    en = await AppLocalizations.delegate.load(const Locale('en'));
  });

  group('with no age yet', () {
    testWidgets('Confirm is disabled', (tester) async {
      await pumpSetUp(tester, userWith());
      expect(confirmAction(tester), isNull);
    });

    testWidgets('and the reason is on screen before anything is tapped', (
      tester,
    ) async {
      //A DISABLED BUTTON WITH NO EXPLANATION IS A DEAD END. The hint is what
      //turns "nothing happens" into "pick a date".
      await pumpSetUp(tester, userWith());
      expect(find.text(en.ageRequired), findsOneWidget);
    });

    testWidgets('Skip says so rather than doing nothing', (tester) async {
      //A SKIP THAT SILENTLY REFUSES is indistinguishable from a broken one,
      //which is why this path gets a message where Confirm gets greyed out.
      await pumpSetUp(tester, userWith());

      await tester.tap(find.text(en.skip));
      await tester.pump();

      expect(find.text(en.ageRequired), findsWidgets);
      expect(
        find.byType(SetupProfileDetails),
        findsNothing,
        reason: 'Skip must not get past the age',
      );
    });
  });

  group('once an age is there', () {
    final born = DateTime(2003, 5, 1);

    testWidgets('Confirm is enabled', (tester) async {
      await pumpSetUp(tester, userWith(birthday: born));
      expect(confirmAction(tester), isNotNull);
    });

    testWidgets('the hint is gone', (tester) async {
      await pumpSetUp(tester, userWith(birthday: born));
      expect(find.text(en.ageRequired), findsNothing);
    });

    testWidgets('Skip moves on to the profile questions', (tester) async {
      //THE AGE IS ALREADY SAVED in this fixture, so skipping sends no
      //request - which is the path a user takes when they picked their date,
      //changed nothing else, and pressed Skip.
      await pumpSetUp(tester, userWith(birthday: born));

      await tester.tap(find.text(en.skip));
      await tester.pumpAndSettle();

      expect(find.byType(SetupProfileDetails), findsOneWidget);
    });
  });
}
