//The setup step that asks everything else about you.
//
//WHAT IT FIXES. Setup used to ask for photos, a birthday, a bio and a gender
//preference and then drop you straight into the deck, so a new account arrived
//with no hobbies, no traits, no beliefs, no habits, no education, no pronouns
//and no languages - every one of them a field the profile page is built to
//show and the feed is built to rank on. They were reachable only by finding
//Edit Profile afterwards, which is to say most accounts never had them.
//
//THE ROWS ARE NOT WRITTEN HERE. They are the same list Edit Profile uses, from
//profile_field_sections.dart, so this screen cannot fall behind the day a
//field is added - which is exactly how the old setup page ended up asking for
//four things out of fifteen.
//
//NOTHING IS MANDATORY, and nothing needs saving on the way out: every row
//writes its own answer through PATCH /users/me the moment its dialog closes.
//Continue is therefore the only control this screen needs - it is also the
//skip, because walking past every row is a legitimate way to use it. A
//separate Skip button would have done the identical thing and only raised the
//question of how the two differed.

import 'package:flutter/material.dart';
import 'package:foitifinder/l10n/app_localizations.dart';
import 'package:foitifinder/pages/profile_pages/date_preferences/date_preferences_page.dart';
import 'package:foitifinder/pages/profile_pages/shared/profile_field_sections.dart';
import 'package:foitifinder/widgets/polish.dart';
import 'package:foitifinder/widgets/primary_button.dart';

class SetupProfileDetails extends StatelessWidget {
  const SetupProfileDetails({super.key});

  @override
  Widget build(BuildContext context) {
    final text = AppLocalizations.of(context)!;

    return GlassScaffold(
      appBar: PageAppBar(title: text.aboutYou),
      body: GlassScroll(
        slivers: [
          SliverStagger(
            padding: EdgeInsets.zero,
            children: [
              //SAID ONCE, AT THE TOP. Fifteen rows that each open a picker
              //look like fifteen questions somebody has to answer; one line
              //saying they are optional and reversible is what makes it
              //obvious the Continue button at the bottom is always available.
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Text(text.setupOptionalHint, style: mutedText(context)),
              ),

              //CHAINED HERE AND NOWHERE ELSE: in setup the next question is
              //almost always wanted, so each one hands over to the next.
              //From Edit Profile the person came for one row and walking
              //them through thirteen more would be an ambush.
              ...profileFieldSections(context, chain: true),

              Padding(
                padding: const EdgeInsets.fromLTRB(16, 24, 16, 32),
                child: PrimaryButton(
                  label: text.continueLabel,
                  //DATE PREFERENCES COMES NEXT, and last: these rows describe
                  //who you are, and that screen describes who you want to be
                  //shown. Asking them in the other order means choosing
                  //filters before having thought about yourself at all.
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) =>
                          const DatePreferencesPage(isLastSetupStep: true),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
