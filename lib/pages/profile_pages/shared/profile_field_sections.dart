//The rows that edit "what other people see": personality, beliefs, habits,
//what you want, background, who you are.
//
//SHARED BY TWO SCREENS, which is the reason this is its own file. Edit Profile
//and the setup step ask exactly the same questions, and a setup screen with
//its own hand-written subset is a screen that silently falls behind the day a
//field is added to the other one. There is one list of rows now; adding a
//field here adds it to both places at once.
//
//EVERY ROW SAVES ITSELF the moment its dialog or page returns, through
//PATCH /users/me (saveProfileField), and reverts with a snackbar if the
//backend refuses. Nothing is held in local state, so there is no save step and
//no way to lose an answer by leaving the screen - which is exactly what makes
//these safe to put in setup, where backing out half way is normal.
//
//THEY ARE ALL OPTIONAL. Every column behind them is nullable, nothing
//validates, and an empty answer is a legitimate answer. Setup can therefore
//show the whole list and let somebody walk past all of it.
//
//PHOTOS ARE NOT HERE. They are a batch upload with drag-to-reorder and a
//save-on-exit, so they only work on a page that owns that state - and setup
//asks for them on a screen of their own, before this one.

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:foitifinder/constants/interest_catalogue.dart';
import 'package:foitifinder/constants/profile_options.dart';
import 'package:foitifinder/l10n/app_localizations.dart';
import 'package:foitifinder/l10n/catalogue_labels.dart';
import 'package:foitifinder/models/user_model.dart';
import 'package:foitifinder/pages/profile_pages/edit_profile/personality/bio_page.dart';
import 'package:foitifinder/pages/profile_pages/edit_profile/personality/interest_group_page.dart';
import 'package:foitifinder/pages/profile_pages/education_page.dart';
import 'package:foitifinder/pages/profile_pages/languages_page.dart';
import 'package:foitifinder/pages/profile_pages/occupation_page.dart';
import 'package:foitifinder/pages/profile_pages/pronouns_page.dart';
import 'package:foitifinder/pages/profile_pages/shared/choice_dialog.dart';
import 'package:foitifinder/pages/profile_pages/shared/choice_page.dart';
import 'package:foitifinder/pages/profile_pages/shared/save_profile_field.dart';
import 'package:foitifinder/providers/profile_provider.dart';
import 'package:foitifinder/services/api_services.dart';
import 'package:foitifinder/widgets/nav_row.dart';
import 'package:foitifinder/widgets/polish.dart';
import 'package:provider/provider.dart';

//the signed-in user, read fresh on every call so a save that has just landed
//(or just been reverted) is what the rows show
UserModel _user(BuildContext context) =>
    Provider.of<ProfileProvider>(context, listen: false).currentUser!;

List<String> _tagsFor(BuildContext context, String groupTitle) =>
    kGroupColumns[groupTitle] == 'trait_tags'
    ? _user(context).traitTags
    : _user(context).interestTags;

int _pickCount(BuildContext context, String groupTitle) =>
    _tagsFor(context, groupTitle).length;

//what a row shows on the right: the answer itself when there is one, a count
//when there are several, nothing when empty
String _choiceSummary(BuildContext context, ProfileChoice choice) {
  final picks = _user(context).choice(choice.key);
  if (picks.isEmpty) return '';
  if (picks.length == 1) {
    return catalogueLabel(AppLocalizations.of(context)!, picks.first);
  }
  return '${picks.length}';
}

//Save one choice answer. Skipped when nothing changed, so opening a dialog and
//closing it again never reaches the backend.
Future<void> _saveChoice(
  BuildContext context,
  ProfileChoice choice,
  List<String> picks,
) async {
  if (listEquals(picks, _user(context).choice(choice.key))) return;
  await saveProfileField<List<String>>(
    context,
    read: (u) => u.choice(choice.key),
    write: (u, value) => u.withChoice(choice.key, value),
    value: picks,
    send: (_) =>
        ApiService.patchUser({choice.key: choiceToJson(choice, picks)}),
  );
}

//Open a tag group (Hobbies & interests, Traits), or the bio page.
Future<void> _openGroup(BuildContext context, String groupTitle) async {
  final group = interestGroupByTitle(groupTitle);

  if (groupTitle == kGroupBio) {
    Navigator.push(context, MaterialPageRoute(builder: (_) => const BioPage()));
    return;
  }
  final column = kGroupColumns[groupTitle]!;
  final current = _tagsFor(context, groupTitle);

  final result = await Navigator.push<Map<String, List<String>>>(
    context,
    MaterialPageRoute(
      builder: (_) => InterestGroupPage(
        group: group,
        //the database has a flat list; the page wants it per section
        initialSelections: selectionsFromTags(group, current),
      ),
    ),
  );
  if (!context.mounted || result == null) return;

  final tags = tagsFromSelections(group, result);
  if (listEquals(tags, current)) return;

  await saveProfileField<List<String>>(
    context,
    read: (u) => column == 'trait_tags' ? u.traitTags : u.interestTags,
    write: (u, value) => column == 'trait_tags'
        ? u.copyWith(traitTags: value)
        : u.copyWith(interestTags: value),
    value: tags,
    send: (_) => ApiService.patchUser({column: tags}),
  );
}

//Long lists (religion, political view) get a full page; a dialog would scroll
//and feel worse than a push.
Future<void> _openChoicePage(BuildContext context, ProfileChoice choice) async {
  final result = await Navigator.push<List<String>>(
    context,
    MaterialPageRoute(
      builder: (_) => ChoicePage(
        choice: choice,
        initialSelected: _user(context).choice(choice.key),
      ),
    ),
  );
  if (!context.mounted || result == null) return;
  await _saveChoice(context, choice, result);
}

//Short lists (alcohol, smoking, dating intention, kids) answer in one tap, so
//they open a dialog instead of pushing a whole screen.
Future<void> _openChoiceDialog(
  BuildContext context,
  ProfileChoice choice,
) async {
  final result = await showChoiceDialog(
    context,
    choice: choice,
    initialSelected: _user(context).choice(choice.key),
  );
  //null means dismissed - leave the answer alone. An empty list means cleared.
  if (!context.mounted || result == null) return;
  await _saveChoice(context, choice, result);
}

//Education and Occupation pop a map of column -> value, which is already a
//PATCH body. Saved as one request so the page's fields land together.
//
//The empty strings matter: '' is how a cleared free-text field is sent, and
//the backend turns it back into NULL. A null would be dropped as "unchanged".
Future<void> _openEducation(BuildContext context) async {
  final user = _user(context);
  final result = await Navigator.push<Map<String, dynamic>>(
    context,
    MaterialPageRoute(
      builder: (_) => EducationPage(
        initialMajor: user.major,
        initialIsCurrentlyStudying: user.isCurrentlyStudying,
      ),
    ),
  );
  if (!context.mounted || result == null) return;

  final major = result['major'] as String;
  final studying = result['is_currently_studying'] as bool;
  if (major == (_user(context).major ?? '') &&
      studying == (_user(context).isCurrentlyStudying ?? false)) {
    return;
  }

  await saveProfileField<UserModel>(
    context,
    read: (u) => u,
    write: (u, _) => u.copyWith(
      major: () => major.isEmpty ? null : major,
      isCurrentlyStudying: () => studying,
    ),
    value: _user(context),
    send: (_) => ApiService.patchUser(result),
  );
}

Future<void> _openOccupation(BuildContext context) async {
  final user = _user(context);
  final result = await Navigator.push<Map<String, dynamic>>(
    context,
    MaterialPageRoute(
      builder: (_) => OccupationPage(
        initialJob: user.job,
        initialVolunteering: user.volunteering,
      ),
    ),
  );
  if (!context.mounted || result == null) return;

  final job = result['job'] as String;
  final volunteering = result['volunteering'] as String;
  if (job == (_user(context).job ?? '') &&
      volunteering == (_user(context).volunteering ?? '')) {
    return;
  }

  await saveProfileField<UserModel>(
    context,
    read: (u) => u,
    write: (u, _) => u.copyWith(
      job: () => job.isEmpty ? null : job,
      volunteering: () => volunteering.isEmpty ? null : volunteering,
    ),
    value: _user(context),
    send: (_) => ApiService.patchUser(result),
  );
}

//Pronouns are one column holding either a picked option or the user's own
//wording, so this goes through the same path as every other single answer.
Future<void> _openPronouns(BuildContext context) async {
  final current = _user(context).choice(kChoicePronouns.key);
  final result = await Navigator.push<String>(
    context,
    MaterialPageRoute(
      builder: (_) =>
          PronounsPage(initialValue: current.isEmpty ? null : current.first),
    ),
  );
  if (!context.mounted || result == null) return;
  await _saveChoice(
    context,
    kChoicePronouns,
    result.isEmpty ? const [] : [result],
  );
}

Future<void> _openLanguages(BuildContext context) async {
  final current = _user(context).languagesSpoken;
  final result = await Navigator.push<List<String>>(
    context,
    MaterialPageRoute(builder: (_) => LanguagesPage(initialSelected: current)),
  );
  if (!context.mounted || result == null || listEquals(result, current)) return;

  await saveProfileField<List<String>>(
    context,
    read: (u) => u.languagesSpoken,
    write: (u, value) => u.copyWith(languagesSpoken: value),
    value: result,
    send: (_) => ApiService.patchUser({'languages_spoken': result}),
  );
}

/// Every profile row Edit Profile shows below the photo grid, in order.
///
/// Returned as a LIST rather than one widget because both callers feed it to
/// [SliverStagger], which animates its children in one at a time - handing it
/// a single Column would make the whole block arrive as one lump.
List<Widget> profileFieldSections(BuildContext context) {
  //SUBSCRIBE HERE, not in each caller. Every row shows a value that its own
  //dialog writes, so a screen that forgot to listen would display stale
  //answers with nothing to indicate it - the kind of bug found months later.
  Provider.of<ProfileProvider>(context);
  final text = AppLocalizations.of(context)!;
  final user = _user(context);

  return [
    //======================= MY PERSONALITY =======================
    SectionHeader(text.sectionMyPersonality),
    CardGroup(
      dividers: true,
      children: [
        for (final title in const [kGroupHobbies, kGroupTraits])
          NavRow(
            label: catalogueLabel(text, title),
            trailing: _pickCount(context, title) == 0
                ? ''
                : '${_pickCount(context, title)}',
            onTap: () => _openGroup(context, title),
          ),
        //Bio saves itself on its own page, so there is nothing to summarise
        //on the row
        NavRow(
          label: catalogueLabel(text, kGroupBio),
          onTap: () => _openGroup(context, kGroupBio),
        ),
      ],
    ),

    //=================== MY BELIEFS AND VALUES ===================
    SectionHeader(text.sectionMyBeliefs),
    CardGroup(
      dividers: true,
      children: [
        for (final choice in const [kChoiceReligion, kChoicePoliticalView])
          NavRow(
            label: catalogueLabel(text, choice.title),
            trailing: _choiceSummary(context, choice),
            //16 and 18 options: too many for a dialog
            onTap: () => _openChoicePage(context, choice),
          ),
      ],
    ),

    //========================= MY HABITS =========================
    SectionHeader(text.sectionMyHabits),
    CardGroup(
      dividers: true,
      children: [
        for (final choice in const [kChoiceAlcohol, kChoiceSmoking])
          NavRow(
            label: catalogueLabel(text, choice.title),
            trailing: _choiceSummary(context, choice),
            onTap: () => _openChoiceDialog(context, choice),
          ),
      ],
    ),

    //=============== WHAT I WANT IN MY RELATIONSHIPS ==============
    SectionHeader(text.sectionMyRelationships),
    CardGroup(
      dividers: true,
      children: [
        for (final choice in const [kChoiceDatingIntention, kChoiceKids])
          NavRow(
            label: catalogueLabel(text, choice.title),
            trailing: _choiceSummary(context, choice),
            onTap: () => _openChoiceDialog(context, choice),
          ),
      ],
    ),

    //======================= MY BACKGROUND =======================
    SectionHeader(text.sectionMyBackground),
    CardGroup(
      dividers: true,
      children: [
        //Location is NOT here: where the user lives is one value, so it gets
        //one home, and that home is the Place of residence row in Account
        //Settings.
        NavRow(
          label: text.education,
          trailing: user.major ?? '',
          onTap: () => _openEducation(context),
        ),
        NavRow(
          label: text.occupation,
          trailing: user.job ?? '',
          onTap: () => _openOccupation(context),
        ),
      ],
    ),

    //========================== WHO I AM ==========================
    SectionHeader(text.sectionWhoIAm),
    CardGroup(
      dividers: true,
      children: [
        NavRow(
          label: catalogueLabel(text, kChoicePronouns.title),
          trailing: _choiceSummary(context, kChoicePronouns),
          onTap: () => _openPronouns(context),
        ),
        //one answer, five options: a dialog like the habits rather than a
        //whole screen
        NavRow(
          label: catalogueLabel(text, kChoiceSexualOrientation.title),
          trailing: _choiceSummary(context, kChoiceSexualOrientation),
          onTap: () => _openChoiceDialog(context, kChoiceSexualOrientation),
        ),
        NavRow(
          label: text.languagesSpoken,
          trailing: user.languagesSpoken.isEmpty
              ? ''
              : '${user.languagesSpoken.length}',
          onTap: () => _openLanguages(context),
        ),
      ],
    ),
  ];
}
