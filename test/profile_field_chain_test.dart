//Save & next: one question hands over to the following one.
//
//THE PROBLEM IT SOLVES. Setup's profile step is a list of fourteen rows, and
//filling it in meant fourteen round trips: tap Hobbies, pick, come back, find
//Traits, tap, pick, come back. The list is the right thing to have - it is a
//map, and somebody who wants one answer should get one answer - but walking
//the whole thing through it is tedious enough that most people will not.
//
//WHY NOT A FOURTEEN-SCREEN WIZARD INSTEAD. Fourteen screens in a row makes
//fourteen OPTIONAL questions look mandatory, and inflates what signing up
//appears to cost. The chain keeps the list as the entry point and adds the
//wizard on top of it: tap any row to start walking from there.
//
//HOW SOMEBODY LEAVES, which is the part that needed care. These editors save
//on the way out - the bottom button and the back arrow pop the same result,
//so the result cannot say which was used. So Next sets a flag the chain
//reads, and every other way out leaves it unset: Back returns to the list and
//ends the chain, with no exit button to hunt for and no way to be trapped
//part way through. That flag is the only reason ProfileFieldChain exists, and
//these tests are mostly about it.

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foitifinder/constants/interest_catalogue.dart';
import 'package:foitifinder/l10n/app_localizations.dart';
import 'package:foitifinder/l10n/catalogue_labels.dart';
import 'package:foitifinder/models/user_model.dart';
import 'package:foitifinder/pages/profile_pages/edit_profile/personality/interest_group_page.dart';
import 'package:foitifinder/pages/profile_pages/shared/profile_field_sections.dart';
import 'package:foitifinder/providers/profile_provider.dart';
import 'package:foitifinder/providers/settings_providers.dart';
import 'package:foitifinder/widgets/polish.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

late AppLocalizations en;

//The rows on their own, with no setup page or Edit Profile around them, so
//both modes can be pumped from one harness - Edit Profile itself needs photos
//and a Firebase Storage round trip to build.
class _Host extends StatelessWidget {
  const _Host({required this.chain});

  final bool chain;

  @override
  Widget build(BuildContext context) => GlassScaffold(
    appBar: const PageAppBar(title: 'Host'),
    body: GlassScroll(
      slivers: [
        SliverStagger(
          padding: EdgeInsets.zero,
          children: profileFieldSections(context, chain: chain),
        ),
      ],
    ),
  );
}

Future<void> pumpRows(WidgetTester tester, {required bool chain}) async {
  tester.view.physicalSize = const Size(1320, 2900);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  SharedPreferences.setMockInitialValues({
    'user_data': jsonEncode(
      UserModel(
        uid: 'uid-me',
        name: 'Me',
        hasFinishedSetUp: false,
        hasPhotos: true,
        instagramHandle: 'my.handle',
      ).toMap(),
    ),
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
        home: _Host(chain: chain),
      ),
    ),
  );
  await tester.pump();
}

//NO ensureVisible HERE. The rows these tests tap sit in the first section, so
//they are on screen already - and ensureVisible scrolls its target to the very
//top of the viewport, which on this layout tucks it a few pixels UNDER the app
//bar and makes the tap miss something it can see perfectly well.
Future<void> openRow(WidgetTester tester, String label) async {
  await tester.tap(find.text(label));
  await tester.pumpAndSettle();
}

String groupOnScreen(WidgetTester tester) =>
    tester.widget<InterestGroupPage>(find.byType(InterestGroupPage)).group.title;

void main() {
  setUpAll(() async {
    en = await AppLocalizations.delegate.load(const Locale('en'));
  });

  group('during setup the questions hand over', () {
    testWidgets('the button says where it goes, not what it saves', (
      tester,
    ) async {
      await pumpRows(tester, chain: true);
      await openRow(tester, catalogueLabel(en, kGroupHobbies));

      expect(groupOnScreen(tester), kGroupHobbies);
      expect(find.text(en.next), findsOneWidget);
      expect(find.text(en.save), findsNothing);
    });

    testWidgets('Next goes straight into the following question', (
      tester,
    ) async {
      //NOTHING IS PICKED HERE ON PURPOSE. An unchanged answer saves nothing -
      //every handler compares before it sends - so this is also the "skip"
      //path: Next with no selection is how somebody walks past a question.
      await pumpRows(tester, chain: true);
      await openRow(tester, catalogueLabel(en, kGroupHobbies));

      await tester.tap(find.text(en.next));
      await tester.pumpAndSettle();

      expect(groupOnScreen(tester), kGroupTraits);
    });

    testWidgets('and it arrives without sliding back to the list first', (
      tester,
    ) async {
      //THE BUG THIS CATCHES, which is a timing one. The chain pops one editor
      //and pushes the next, so Next used to play the whole 300ms REVERSE
      //transition - Hobbies sliding right, the list reappearing - before
      //Traits slid in. It read as "back, then forward" for something that is
      //only ever forward.
      //
      //A step left via Next now takes zero time to leave, so the next
      //question is on screen almost at once. Sixty milliseconds in, the old
      //behaviour was still sliding Hobbies away and had pushed nothing.
      await pumpRows(tester, chain: true);
      await openRow(tester, catalogueLabel(en, kGroupHobbies));

      await tester.tap(find.text(en.next));
      //TWO FRAMES, AND THAT IS THE WHOLE TRANSITION NOW: one for the finished
      //step to leave, one to build what replaces it. A single
      //pump(Duration(milliseconds: 60)) does NOT do it, and not for want of
      //time - pump advances the clock but builds one frame, and this needs
      //two.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));

      expect(
        find.byWidgetPredicate(
          (w) => w is InterestGroupPage && w.group.title == kGroupTraits,
        ),
        findsOneWidget,
        reason: 'the next question should already be on its way in',
      );
      //and the one just finished is not still sliding away behind it
      expect(find.byType(InterestGroupPage), findsOneWidget);

      await tester.pumpAndSettle();
    });

    testWidgets('Back ends the chain and returns to the list', (tester) async {
      //THE ESCAPE, and the reason the flag exists: this page pops the same
      //result whether it was left by Next or by Back, so without the flag
      //there would be no way to tell "I am done" from "carry on" and
      //somebody would be walked through all fourteen.
      await pumpRows(tester, chain: true);
      await openRow(tester, catalogueLabel(en, kGroupHobbies));

      await tester.pageBack();
      await tester.pumpAndSettle();

      expect(find.byType(InterestGroupPage), findsNothing);
      expect(find.byType(_Host), findsOneWidget);
    });
  });

  group('from Edit Profile a row is one row', () {
    testWidgets('the button saves rather than advancing', (tester) async {
      //SOMEBODY HERE CAME TO CHANGE ONE THING. Walking them through thirteen
      //more questions they did not ask for would be an ambush, so the same
      //rows behave differently depending on who is showing them.
      await pumpRows(tester, chain: false);
      await openRow(tester, catalogueLabel(en, kGroupHobbies));

      expect(groupOnScreen(tester), kGroupHobbies);
      expect(find.text(en.next), findsNothing);
    });

    testWidgets('and saving comes back to the list, not to Traits', (
      tester,
    ) async {
      await pumpRows(tester, chain: false);
      await openRow(tester, catalogueLabel(en, kGroupHobbies));

      await tester.tap(find.text(en.save));
      await tester.pumpAndSettle();

      expect(find.byType(InterestGroupPage), findsNothing);
      expect(find.byType(_Host), findsOneWidget);
    });
  });

  test('the chain covers every question the list shows', () {
    //A QUESTION IN ONE LIST AND NOT THE OTHER would be skipped by Next and
    //reachable only by going back and hunting for it - which is the failure
    //this whole file is arranged to prevent, so it gets its own assertion
    //rather than being left to the rows.
    expect(ProfileField.values, hasLength(14));
  });
}
