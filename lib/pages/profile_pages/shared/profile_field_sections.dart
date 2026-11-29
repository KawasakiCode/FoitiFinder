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
import 'package:foitifinder/pages/profile_pages/shared/profile_field_chain.dart';
import 'package:foitifinder/pages/profile_pages/shared/choice_page.dart';
import 'package:foitifinder/pages/profile_pages/shared/save_profile_field.dart';
import 'package:foitifinder/providers/profile_provider.dart';
import 'package:foitifinder/services/api_services.dart';
import 'package:foitifinder/widgets/nav_row.dart';
import 'package:foitifinder/widgets/polish.dart';
import 'package:provider/provider.dart';

//A CHAIN STEP THAT DOES NOT SLIDE BACKWARDS ON ITS WAY OUT.
//
//THE PROBLEM. The chain pops one editor and pushes the next, so pressing Next
//in Hobbies played the whole back transition - Hobbies sliding right, the list
//reappearing - and only then slid Traits in. It read as "going back, then
//forward again" when what happened was "on to the next question".
//
//THE FIX IS THE EXIT, NOT THE ENTRANCE. Traits already slides in from the
//right, which is correct; what was wrong was the 300ms of reverse animation
//in front of it. So a step leaving via Next takes zero time to leave, and the
//list is on screen for the single frame between the two. Leaving by Back
//keeps the normal reverse slide, because that IS going back and should look
//like it.
//
//UNCONDITIONAL, AND NOT FOR WANT OF TRYING. The obvious version asks for
//zero only while the chain is advancing and keeps the normal slide for Back -
//and it changes nothing at all, because reverseTransitionDuration is read
//ONCE, by createAnimationController as the route is pushed, long before any
//button has been pressed. A getter consulting state set at pop time is never
//asked again.
//
//SO LEAVING A CHAIN STEP BY BACK IS INSTANT TOO. A fair trade: forward is the
//common case and the one that looked wrong, and snapping back to the list is
//a reasonable way to leave something you are abandoning.
class _ChainStepRoute<T> extends MaterialPageRoute<T> {
  _ChainStepRoute({required super.builder});

  @override
  Duration get reverseTransitionDuration => Duration.zero;
}

//Push one editor: an ordinary route for a single edit, a chain step when the
//next question is going to follow it.
Future<T?> _pushEditor<T>(
  BuildContext context,
  WidgetBuilder builder, {
  ProfileFieldChain? chain,
}) => Navigator.push<T>(
  context,
  chain == null
      ? MaterialPageRoute<T>(builder: builder)
      : _ChainStepRoute<T>(builder: builder),
);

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

//The bio, which saves itself and pops nothing - so unlike every other
//editor here there is no result to write afterwards.
Future<void> _openBio(BuildContext context, {ProfileFieldChain? chain}) =>
    _pushEditor<void>(context, (_) => BioPage(chain: chain), chain: chain);

//Open a tag group: Hobbies & interests, or Traits.
Future<void> _openGroup(
  BuildContext context,
  String groupTitle, {
  ProfileFieldChain? chain,
}) async {
  final group = interestGroupByTitle(groupTitle);
  final column = kGroupColumns[groupTitle]!;
  final current = _tagsFor(context, groupTitle);

  final result = await _pushEditor<Map<String, List<String>>>(
    context,
    (_) => InterestGroupPage(
      group: group,
      //the database has a flat list; the page wants it per section
      initialSelections: selectionsFromTags(group, current),
      chain: chain,
    ),
    chain: chain,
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
Future<void> _openChoicePage(
  BuildContext context,
  ProfileChoice choice, {
  ProfileFieldChain? chain,
}) async {
  final result = await _pushEditor<List<String>>(
    context,
    (_) => ChoicePage(
      choice: choice,
      initialSelected: _user(context).choice(choice.key),
      chain: chain,
    ),
    chain: chain,
  );
  if (!context.mounted || result == null) return;
  await _saveChoice(context, choice, result);
}

//Short lists (alcohol, smoking, dating intention, kids) answer in one tap, so
//they open a dialog instead of pushing a whole screen.
//RETURNS WHETHER IT WAS ANSWERED, which is all a chain needs from a dialog.
//Unlike the pages below, a dialog has no back arrow and no save-on-exit:
//dismissing it gives null and answering it gives a list, so the difference
//between "stop here" and "go on" is already in the result and needs no token.
Future<bool> _openChoiceDialog(
  BuildContext context,
  ProfileChoice choice,
) async {
  final result = await showChoiceDialog(
    context,
    choice: choice,
    initialSelected: _user(context).choice(choice.key),
  );
  //null means dismissed - leave the answer alone. An empty list means cleared.
  if (!context.mounted || result == null) return false;
  await _saveChoice(context, choice, result);
  return true;
}

//Education and Occupation pop a map of column -> value, which is already a
//PATCH body. Saved as one request so the page's fields land together.
//
//The empty strings matter: '' is how a cleared free-text field is sent, and
//the backend turns it back into NULL. A null would be dropped as "unchanged".
Future<void> _openEducation(
  BuildContext context, {
  ProfileFieldChain? chain,
}) async {
  final user = _user(context);
  final result = await _pushEditor<Map<String, dynamic>>(
    context,
    (_) => EducationPage(
      initialMajor: user.major,
      initialIsCurrentlyStudying: user.isCurrentlyStudying,
      chain: chain,
    ),
    chain: chain,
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

Future<void> _openOccupation(
  BuildContext context, {
  ProfileFieldChain? chain,
}) async {
  final user = _user(context);
  final result = await _pushEditor<Map<String, dynamic>>(
    context,
    (_) => OccupationPage(
      initialJob: user.job,
      initialVolunteering: user.volunteering,
      chain: chain,
    ),
    chain: chain,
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
Future<void> _openPronouns(
  BuildContext context, {
  ProfileFieldChain? chain,
}) async {
  final current = _user(context).choice(kChoicePronouns.key);
  final result = await _pushEditor<String>(
    context,
    (_) => PronounsPage(
      initialValue: current.isEmpty ? null : current.first,
      chain: chain,
    ),
    chain: chain,
  );
  if (!context.mounted || result == null) return;
  await _saveChoice(
    context,
    kChoicePronouns,
    result.isEmpty ? const [] : [result],
  );
}

Future<void> _openLanguages(
  BuildContext context, {
  ProfileFieldChain? chain,
}) async {
  final current = _user(context).languagesSpoken;
  final result = await _pushEditor<List<String>>(
    context,
    (_) => LanguagesPage(initialSelected: current, chain: chain),
    chain: chain,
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

/// Every profile question, in the order the rows below present them.
///
/// THE ORDER IS ALSO THE CHAIN'S ORDER, which is why it lives next to the
/// rows rather than in the setup page: a question added to one list and not
/// the other would be skipped by Next and reachable only by going back and
/// hunting for it.
enum ProfileField {
  hobbies,
  traits,
  bio,
  religion,
  politicalView,
  alcohol,
  smoking,
  datingIntention,
  kids,
  education,
  occupation,
  pronouns,
  orientation,
  languages,
}

/// Open one question's editor and save whatever it returns.
///
/// Returns true when the person asked for the NEXT question rather than
/// simply leaving - see [ProfileFieldChain] for why that cannot be read off
/// the editor's result.
Future<bool> openProfileField(
  BuildContext context,
  ProfileField field, {
  bool chained = false,
}) async {
  final chain = chained ? ProfileFieldChain() : null;

  switch (field) {
    case ProfileField.hobbies:
      await _openGroup(context, kGroupHobbies, chain: chain);
    case ProfileField.traits:
      await _openGroup(context, kGroupTraits, chain: chain);
    case ProfileField.bio:
      await _openBio(context, chain: chain);
    case ProfileField.religion:
      await _openChoicePage(context, kChoiceReligion, chain: chain);
    case ProfileField.politicalView:
      await _openChoicePage(context, kChoicePoliticalView, chain: chain);
    case ProfileField.education:
      await _openEducation(context, chain: chain);
    case ProfileField.occupation:
      await _openOccupation(context, chain: chain);
    case ProfileField.pronouns:
      await _openPronouns(context, chain: chain);
    case ProfileField.languages:
      await _openLanguages(context, chain: chain);

    //THE DIALOGS ANSWER FOR THEMSELVES. They have no back arrow to confuse
    //with their save button, so being answered is already the signal.
    case ProfileField.alcohol:
      return _openChoiceDialog(context, kChoiceAlcohol);
    case ProfileField.smoking:
      return _openChoiceDialog(context, kChoiceSmoking);
    case ProfileField.datingIntention:
      return _openChoiceDialog(context, kChoiceDatingIntention);
    case ProfileField.kids:
      return _openChoiceDialog(context, kChoiceKids);
    case ProfileField.orientation:
      return _openChoiceDialog(context, kChoiceSexualOrientation);
  }

  return chain?.advance ?? false;
}

/// Walk the questions from [from] to the end, one opening as the last closes.
///
/// HOW SOMEBODY GETS OUT WITHOUT BEING TOLD HOW: Next goes to the next
/// question, and every other way out of an editor - the back arrow, the
/// system back, dismissing a dialog - ends the chain and leaves them on the
/// list they started from. No exit button to find, and no way to be trapped
/// part way through fourteen optional questions.
///
/// NOTHING IS PUSHED ON TOP OF ANYTHING. Each editor pops before the next is
/// pushed, so the stack never grows and Back always means the list rather
/// than the previous question - which matters because a chain can be started
/// from any row, not only the first.
Future<void> runProfileFieldChain(
  BuildContext context,
  ProfileField from,
) async {
  final fields = ProfileField.values;
  for (var i = fields.indexOf(from); i < fields.length; i++) {
    if (!context.mounted) return;
    final wantsNext = await openProfileField(context, fields[i], chained: true);
    if (!wantsNext) return;
  }
}

//One row's tap: the whole chain during setup, one question from Edit Profile.
Future<void> _tap(BuildContext context, ProfileField field, bool chain) => chain
    ? runProfileFieldChain(context, field)
    : openProfileField(context, field);

/// Every profile row Edit Profile shows below the photo grid, in order.
///
/// Returned as a LIST rather than one widget because both callers feed it to
/// [SliverStagger], which animates its children in one at a time - handing it
/// a single Column would make the whole block arrive as one lump.
/// [chain] makes each row start a walk through the remaining questions
/// rather than opening just that one - setup wants the walk, Edit Profile
/// wants the single edit it was asked for.
List<Widget> profileFieldSections(BuildContext context, {bool chain = false}) {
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
        for (final (field, title) in const [
          (ProfileField.hobbies, kGroupHobbies),
          (ProfileField.traits, kGroupTraits),
        ])
          NavRow(
            label: catalogueLabel(text, title),
            trailing: _pickCount(context, title) == 0
                ? ''
                : '${_pickCount(context, title)}',
            onTap: () => _tap(context, field, chain),
          ),
        //Bio saves itself on its own page, so there is nothing to summarise
        //on the row
        NavRow(
          label: catalogueLabel(text, kGroupBio),
          onTap: () => _tap(context, ProfileField.bio, chain),
        ),
      ],
    ),

    //=================== MY BELIEFS AND VALUES ===================
    SectionHeader(text.sectionMyBeliefs),
    CardGroup(
      dividers: true,
      children: [
        for (final (field, choice) in const [
          (ProfileField.religion, kChoiceReligion),
          (ProfileField.politicalView, kChoicePoliticalView),
        ])
          NavRow(
            label: catalogueLabel(text, choice.title),
            trailing: _choiceSummary(context, choice),
            //16 and 18 options: too many for a dialog
            onTap: () => _tap(context, field, chain),
          ),
      ],
    ),

    //========================= MY HABITS =========================
    SectionHeader(text.sectionMyHabits),
    CardGroup(
      dividers: true,
      children: [
        for (final (field, choice) in const [
          (ProfileField.alcohol, kChoiceAlcohol),
          (ProfileField.smoking, kChoiceSmoking),
        ])
          NavRow(
            label: catalogueLabel(text, choice.title),
            trailing: _choiceSummary(context, choice),
            onTap: () => _tap(context, field, chain),
          ),
      ],
    ),

    //=============== WHAT I WANT IN MY RELATIONSHIPS ==============
    SectionHeader(text.sectionMyRelationships),
    CardGroup(
      dividers: true,
      children: [
        for (final (field, choice) in const [
          (ProfileField.datingIntention, kChoiceDatingIntention),
          (ProfileField.kids, kChoiceKids),
        ])
          NavRow(
            label: catalogueLabel(text, choice.title),
            trailing: _choiceSummary(context, choice),
            onTap: () => _tap(context, field, chain),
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
          onTap: () => _tap(context, ProfileField.education, chain),
        ),
        NavRow(
          label: text.occupation,
          trailing: user.job ?? '',
          onTap: () => _tap(context, ProfileField.occupation, chain),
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
          onTap: () => _tap(context, ProfileField.pronouns, chain),
        ),
        //one answer, five options: a dialog like the habits rather than a
        //whole screen
        NavRow(
          label: catalogueLabel(text, kChoiceSexualOrientation.title),
          trailing: _choiceSummary(context, kChoiceSexualOrientation),
          onTap: () => _tap(context, ProfileField.orientation, chain),
        ),
        NavRow(
          label: text.languagesSpoken,
          trailing: user.languagesSpoken.isEmpty
              ? ''
              : '${user.languagesSpoken.length}',
          onTap: () => _tap(context, ProfileField.languages, chain),
        ),
      ],
    ),
  ];
}
