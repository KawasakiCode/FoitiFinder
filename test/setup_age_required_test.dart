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
import 'package:foitifinder/utils/height.dart';
import 'package:foitifinder/widgets/primary_button.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

late AppLocalizations en;

UserModel userWith({DateTime? birthday, int? heightCm}) => UserModel(
  uid: 'uid-me',
  name: 'Me',
  hasFinishedSetUp: false,
  hasPhotos: true,
  instagramHandle: 'my.handle',
  birthday: birthday,
  heightCm: heightCm,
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
    //ASKED BEFORE THIS SCREEN: the notifications question comes straight
    //after the photos now, so anybody on the age step has answered it - and
    //moving on goes through the same rule as the next launch, which would
    //otherwise send them to that question first.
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
        home: const SetUpPage(),
      ),
    ),
  );
  await tester.pump();
}

PrimaryButton confirmButton(WidgetTester tester) =>
    tester.widget<PrimaryButton>(find.byType(PrimaryButton));

//The two decorated fields on this screen, told apart by their labels - the
//birthday row's helper and error text, and the height box's error.
InputDecoration _decorationLabelled(WidgetTester tester, String label) => tester
    .widget<InputDecorator>(
      find.byWidgetPredicate(
        (w) => w is InputDecorator && w.decoration.labelText == label,
      ),
    )
    .decoration;

InputDecoration ageField(WidgetTester tester) =>
    _decorationLabelled(tester, en.birthday);

InputDecoration heightField(WidgetTester tester) =>
    _decorationLabelled(tester, en.height);

void main() {
  setUpAll(() async {
    en = await AppLocalizations.delegate.load(const Locale('en'));
  });

  group('with no age yet', () {
    testWidgets('Confirm looks unready but can still be pressed', (
      tester,
    ) async {
      //A TRULY DISABLED BUTTON CANNOT SAY WHY IT IS DISABLED, and the tap is
      //the one gesture that would have asked. So it dims and stays live.
      await pumpSetUp(tester, userWith());

      expect(confirmButton(tester).dimmed, isTrue);
      expect(confirmButton(tester).onPressed, isNotNull);
    });

    testWidgets('the field asks calmly before anything is tapped', (
      tester,
    ) async {
      await pumpSetUp(tester, userWith());

      expect(ageField(tester).helperText, en.ageRequired);
      //not shouting yet: nobody has done anything wrong
      expect(ageField(tester).errorText, isNull);
    });

    testWidgets('pressing Confirm lights the field up', (tester) async {
      //THE WHOLE POINT. The answer has to appear where the problem is, not as
      //a message somewhere else and not as silence.
      await pumpSetUp(tester, userWith());

      await tester.tap(find.text(en.confirm));
      await tester.pump();

      expect(ageField(tester).errorText, en.ageRequired);
      expect(find.byType(SetupProfileDetails), findsNothing);
    });

    testWidgets('and so does pressing Skip', (tester) async {
      //A SKIP THAT SILENTLY REFUSES cannot be told apart from a broken one,
      //so it points at the same field rather than doing nothing.
      await pumpSetUp(tester, userWith());

      await tester.tap(find.text(en.skip));
      await tester.pump();

      expect(ageField(tester).errorText, en.ageRequired);
      expect(
        find.byType(SetupProfileDetails),
        findsNothing,
        reason: 'Skip must not get past the age',
      );
    });
  });

  group('once an age is there', () {
    final born = DateTime(2003, 5, 1);

    testWidgets('Confirm stops looking unready', (tester) async {
      await pumpSetUp(tester, userWith(birthday: born));
      expect(confirmButton(tester).dimmed, isFalse);
      expect(confirmButton(tester).onPressed, isNotNull);
    });

    testWidgets('and the field stops asking', (tester) async {
      await pumpSetUp(tester, userWith(birthday: born));
      expect(ageField(tester).helperText, isNull);
      expect(ageField(tester).errorText, isNull);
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

  group('the height', () {
    final born = DateTime(2003, 5, 1);

    testWidgets('is asked right after the age', (tester) async {
      //ONE OF THE FOUR THINGS THE FEED FILTERS ON, beside age, gender and
      //language - and it used to be reachable only from Account Settings,
      //after setup, which most people never open
      await pumpSetUp(tester, userWith(birthday: born));

      final age = tester.getTopLeft(find.text(en.addAge)).dy;
      final height = tester.getTopLeft(find.text(en.addHeight)).dy;
      final gender = tester.getTopLeft(find.text(en.addGender)).dy;
      expect(age < height && height < gender, isTrue);
    });

    testWidgets('one already given is in the box', (tester) async {
      //somebody coming Back from the next step must not find it emptied
      await pumpSetUp(tester, userWith(birthday: born, heightCm: 182));
      expect(find.widgetWithText(TextField, '182'), findsOneWidget);
    });

    testWidgets('a height that cannot be one is refused at the field', (
      tester,
    ) async {
      //THE SAME BOUNDS AS ACCOUNT SETTINGS (utils/height.dart), so a height
      //accepted here is never refused when edited later. Refused BEFORE any
      //request, which is why this needs no backend.
      await pumpSetUp(tester, userWith(birthday: born));

      await tester.enterText(find.byType(TextField), '30');
      await tester.tap(find.text(en.confirm));
      await tester.pump();

      expect(
        heightField(tester).errorText,
        en.invalidHeight(kMinHeightCm, kMaxHeightCm),
      );
      expect(find.byType(SetupProfileDetails), findsNothing);
    });

    testWidgets('and the complaint goes once they start fixing it', (
      tester,
    ) async {
      await pumpSetUp(tester, userWith(birthday: born));
      await tester.enterText(find.byType(TextField), '30');
      await tester.tap(find.text(en.confirm));
      await tester.pump();

      await tester.enterText(find.byType(TextField), '180');
      await tester.pump();

      expect(heightField(tester).errorText, isNull);
    });

    testWidgets('is optional - Confirm is not held back by an empty box', (
      tester,
    ) async {
      //only the age dims the button; an empty height is a fine answer
      await pumpSetUp(tester, userWith(birthday: born));
      expect(confirmButton(tester).dimmed, isFalse);
    });
  });
}
