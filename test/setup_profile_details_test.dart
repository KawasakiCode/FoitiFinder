//Setup asks for the whole profile, not four fields of it.
//
//THE BUG THIS COMES FROM. Setup asked for photos, a birthday, a bio and a
//gender preference and then dropped the user into the deck. Hobbies, traits,
//religion, political view, alcohol, smoking, dating intention, kids,
//education, occupation, pronouns, orientation and languages - every one of
//them a field the profile page renders and the feed ranks on - were reachable
//only by finding Edit Profile afterwards. Most accounts therefore never had
//any of them, and a deck of profiles with nothing but a bio is a deck nobody
//swipes on.
//
//WHY THE TEST IS A LIST OF LABELS. The fix is that both screens build their
//rows from one function (profileFieldSections), so they cannot disagree - but
//"cannot disagree" is a property of today's wiring, and a later refactor that
//gives setup its own copy would restore the old bug while every other test
//still passed. Naming each field here means the screen has to keep offering
//them however it is built.
//
//NOTHING HERE IS MANDATORY. Every column behind these rows is nullable and
//nothing validates, so the test that matters most is the last one: Continue
//works on a profile where not a single question has been answered.

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foitifinder/constants/interest_catalogue.dart';
import 'package:foitifinder/constants/profile_options.dart';
import 'package:foitifinder/l10n/app_localizations.dart';
import 'package:foitifinder/l10n/catalogue_labels.dart';
import 'package:foitifinder/models/user_model.dart';
import 'package:foitifinder/pages/profile_pages/date_preferences/date_preferences_page.dart';
import 'package:foitifinder/pages/sign_up_set_up/profile_details_page.dart';
import 'package:foitifinder/providers/profile_provider.dart';
import 'package:foitifinder/providers/settings_providers.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

late AppLocalizations en;

//NONE OF THIS SCREEN'S QUESTIONS ANSWERED, which is the state every account is
//in when it reaches it - a populated fixture would hide the empty state of
//every row. But the steps BEFORE it are done, because that is the only way to
//arrive here: the handle, the photos, the notifications question and the age.
//Moving on goes through the same rule the next launch uses, and that rule
//would rightly send an account without an age back to the age step.
final UserModel blankUser = UserModel(
  uid: 'uid-me',
  name: 'Me',
  hasFinishedSetUp: false,
  hasPhotos: true,
  instagramHandle: 'my.handle',
  birthday: DateTime(2003, 5, 1),
);

//The real providers with their cache pre-seeded - ProfileProvider reaches for
//FirebaseAuth when the cache is empty, and there is no Firebase in a test.
Future<void> pumpSetupDetails(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues({
    'user_data': jsonEncode(blankUser.toMap()),
    //asked straight after the photos, so long before this screen
    'notifications_asked': true,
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
        home: const SetupProfileDetails(),
      ),
    ),
  );
  await tester.pump();
}

//THE BUTTON IS BELOW THE FOLD, and that is not incidental - it sits under
//fifteen rows, which is the whole point of the screen. tester.tap on a widget
//outside the viewport computes a location nothing is at and silently does
//nothing, so the first version of these tests "passed the tap" and then found
//no new route. Scroll it into view first.
Future<void> tapContinue(WidgetTester tester) async {
  final button = find.text(en.continueLabel);
  await tester.ensureVisible(button);
  await tester.pumpAndSettle();
  await tester.tap(button);
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() async {
    en = await AppLocalizations.delegate.load(const Locale('en'));
  });

  group('every field Edit Profile offers is offered during setup', () {
    testWidgets('the personality rows', (tester) async {
      await pumpSetupDetails(tester);

      for (final group in const [kGroupHobbies, kGroupTraits, kGroupBio]) {
        expect(
          find.text(catalogueLabel(en, group)),
          findsOneWidget,
          reason: '$group is missing from setup',
        );
      }
    });

    testWidgets('beliefs, habits and what I want', (tester) async {
      await pumpSetupDetails(tester);

      for (final choice in const [
        kChoiceReligion,
        kChoicePoliticalView,
        kChoiceAlcohol,
        kChoiceSmoking,
        kChoiceDatingIntention,
        kChoiceKids,
      ]) {
        expect(
          find.text(catalogueLabel(en, choice.title)),
          findsOneWidget,
          reason: '${choice.title} is missing from setup',
        );
      }
    });

    testWidgets('background and who I am', (tester) async {
      await pumpSetupDetails(tester);

      for (final choice in const [kChoicePronouns, kChoiceSexualOrientation]) {
        expect(
          find.text(catalogueLabel(en, choice.title)),
          findsOneWidget,
          reason: '${choice.title} is missing from setup',
        );
      }
      expect(find.text(en.education), findsOneWidget);
      expect(find.text(en.occupation), findsOneWidget);
      expect(find.text(en.languagesSpoken), findsOneWidget);
    });

    testWidgets('and each one under its own heading', (tester) async {
      //the headings are what make fifteen rows read as six questions
      await pumpSetupDetails(tester);

      for (final heading in [
        en.sectionMyPersonality,
        en.sectionMyBeliefs,
        en.sectionMyHabits,
        en.sectionMyRelationships,
        en.sectionMyBackground,
        en.sectionWhoIAm,
      ]) {
        expect(find.text(heading), findsOneWidget, reason: '$heading missing');
      }
    });
  });

  group('none of it is required', () {
    testWidgets('the screen says so before the first row', (tester) async {
      //FIFTEEN ROWS THAT EACH OPEN A PICKER look like fifteen things somebody
      //must do. One line saying otherwise is the difference between a setup
      //screen and a wall.
      await pumpSetupDetails(tester);
      expect(find.text(en.setupOptionalHint), findsOneWidget);
    });

    testWidgets('Continue works with nothing answered', (tester) async {
      await pumpSetupDetails(tester);

      await tapContinue(tester);

      //DATE PREFERENCES COMES NEXT, AND LAST: these rows are who you are, and
      //that screen is who you want shown. Asking for filters first means
      //choosing them before having thought about yourself at all.
      expect(find.byType(DatePreferencesPage), findsOneWidget);
    });

    testWidgets('and the last step is the one that ends setup', (tester) async {
      await pumpSetupDetails(tester);
      await tapContinue(tester);

      //The same page the profile menu opens, plus the button that finishes.
      //has_finished_set_up is written THERE and nowhere earlier, so closing
      //the app on one of these screens brings the user back to them rather
      //than into a deck they were never asked these questions for.
      expect(find.text(en.datePreferences), findsWidgets);
      expect(find.text(en.continueLabel), findsOneWidget);
    });
  });

  group('the end of the questions', () {
    testWidgets('Next on the last one goes straight to the date preferences', (
      tester,
    ) async {
      //IT USED TO STRAND PEOPLE. Finishing the last question dropped them
      //back on this list, with the Continue button below the fold - so after
      //fourteen Nexts the screen asked them to scroll down and find one more
      //button. The chain now carries on to the next setup step itself.
      await pumpSetupDetails(tester);

      final languages = find.text(en.languagesSpoken);
      await tester.scrollUntilVisible(
        languages,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(languages);
      await tester.pumpAndSettle();

      await tester.tap(find.text(en.next));
      await tester.pumpAndSettle();

      expect(find.byType(DatePreferencesPage), findsOneWidget);
    });

    testWidgets('and the step is remembered, so a restart does not redo it', (
      tester,
    ) async {
      //setup_details_done: the one step whose completion the rest of the
      //profile cannot show, because everything on it is optional
      await pumpSetupDetails(tester);
      final profile = Provider.of<ProfileProvider>(
        tester.element(find.byType(SetupProfileDetails)),
        listen: false,
      );
      expect(profile.currentUser!.setupDetailsDone, isFalse);

      await tapContinue(tester);

      expect(profile.currentUser!.setupDetailsDone, isTrue);
    });
  });

  testWidgets('opened from the profile menu it has no setup button', (
    tester,
  ) async {
    //THE SAME PAGE SERVES BOTH, so the flag is the only thing keeping a
    //"Continue" button out of the screen somebody opened from their profile
    //to change one filter.
    SharedPreferences.setMockInitialValues({
      'user_data': jsonEncode(blankUser.toMap()),
      //asked straight after the photos, so long before this screen
      'notifications_asked': true,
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
          home: const DatePreferencesPage(),
        ),
      ),
    );
    await tester.pump();

    expect(find.text(en.continueLabel), findsNothing);
    expect(find.text(en.setupOptionalHint), findsNothing);
  });
}
