//The rows that edit "what other people see": personality, beliefs, habits,
//what you want, background, who you are.
//
//SHARED BY TWO SCREENS, which is the reason this is its own file. Edit Profile
//and the setup step ask exactly the same questions, and a setup screen with
//its own hand-written subset is a screen that silently falls behind the day a
//field is added to the other one. There is one list of rows now; adding a
//field here adds it to both places at once.
//
//EVERY ROW SAVES ITSELF the moment its editor returns, through a PATCH to
//the user row (saveProfileField), and reverts with a snackbar if the backend
//refuses. Nothing is held in local state, so there is no save step and no way
//to lose an answer by leaving the screen - which is exactly what makes these
//safe to put in setup, where backing out half way is normal.
//
//THEY ARE ALL OPTIONAL. Every column behind them is nullable, nothing
//validates, and an empty answer is a legitimate answer. Setup can therefore
//show the whole list and let somebody walk past all of it.
//
//PHOTOS ARE NOT HERE. They are a batch upload with drag-to-reorder and a
//save-on-exit, so they only work on a page that owns that state - and setup
//asks for them on a screen of their own, before this one.

import 'dart:async';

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
import 'package:foitifinder/pages/profile_pages/shared/profile_field_chain.dart';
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

//Save one choice answer. Skipped when nothing changed, so opening an editor
//and leaving it again never reaches the backend - which is also what makes
//"Next without picking anything" the skip.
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

//=============================================================================
//ONE QUESTION = A PAGE, AND WHAT TO DO WITH WHAT IT RETURNS
//=============================================================================
//
//SPLIT IN TWO ON PURPOSE. A question used to be one function that pushed its
//editor, AWAITED it, and then saved - which welds the save to the
//navigation, and is exactly why the chain could only move on once the save
//had come back from the server. Kept apart, the same two halves serve both
//callers: a single edit pushes the page and saves what it pops; a chain step
//saves what the page hands over and replaces the page with the next one at
//the same moment.
//
//EVERY SAVE READS ITS CONTEXT BEFORE ANYTHING IS AWAITED (saveProfileField
//does the same), because in a chain it is called with the LIST's context
//while the editor that produced the answer is already being replaced.

class _FieldEditor {
  const _FieldEditor({required this.page, required this.save, this.dialog});

  /// The editor, built with the answer currently saved.
  final Widget Function(BuildContext context, ProfileFieldChain? chain) page;

  /// What to do with what [page] returned. Null means there is nothing to
  /// save, which is also what an untouched page amounts to.
  final Future<void> Function(BuildContext context, Object? result) save;

  /// Set for the short single-answer questions. Edited on their own they
  /// open as a dialog, one tap and gone; walked through in a chain they are
  /// a page like every other step, because a dialog laid over the list would
  /// put the list back on screen between two questions - the very thing the
  /// chain exists not to do.
  final ProfileChoice? dialog;
}

Future<void> _saveGroup(
  BuildContext context,
  String groupTitle,
  Object? result,
) async {
  if (result is! Map<String, List<String>>) return;
  final group = interestGroupByTitle(groupTitle);
  final column = kGroupColumns[groupTitle]!;
  final tags = tagsFromSelections(group, result);
  if (listEquals(tags, _tagsFor(context, groupTitle))) return;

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

Future<void> _saveChoiceResult(
  BuildContext context,
  ProfileChoice choice,
  Object? result,
) async {
  if (result is! List<String>) return;
  await _saveChoice(context, choice, result);
}

//Education and Occupation return a map of column -> value, which is already a
//PATCH body, saved as one request so the page's fields land together.
//
//The empty strings matter: '' is how a cleared free-text field is sent, and
//the backend turns it back into NULL. A null would be dropped as "unchanged".
Future<void> _saveEducation(BuildContext context, Object? result) async {
  if (result is! Map<String, dynamic>) return;
  final major = result['major'] as String;
  final studying = result['is_currently_studying'] as bool;
  final user = _user(context);
  if (major == (user.major ?? '') &&
      studying == (user.isCurrentlyStudying ?? false)) {
    return;
  }

  await saveProfileField<UserModel>(
    context,
    read: (u) => u,
    write: (u, _) => u.copyWith(
      major: () => major.isEmpty ? null : major,
      isCurrentlyStudying: () => studying,
    ),
    value: user,
    send: (_) => ApiService.patchUser(result),
  );
}

Future<void> _saveOccupation(BuildContext context, Object? result) async {
  if (result is! Map<String, dynamic>) return;
  final job = result['job'] as String;
  final volunteering = result['volunteering'] as String;
  final user = _user(context);
  if (job == (user.job ?? '') && volunteering == (user.volunteering ?? '')) {
    return;
  }

  await saveProfileField<UserModel>(
    context,
    read: (u) => u,
    write: (u, _) => u.copyWith(
      job: () => job.isEmpty ? null : job,
      volunteering: () => volunteering.isEmpty ? null : volunteering,
    ),
    value: user,
    send: (_) => ApiService.patchUser(result),
  );
}

//Pronouns are one column holding either a picked option or the user's own
//wording, so they go through the same path as every other single answer.
Future<void> _savePronouns(BuildContext context, Object? result) async {
  if (result is! String) return;
  await _saveChoice(
    context,
    kChoicePronouns,
    result.isEmpty ? const [] : [result],
  );
}

Future<void> _saveLanguages(BuildContext context, Object? result) async {
  if (result is! List<String>) return;
  if (listEquals(result, _user(context).languagesSpoken)) return;

  await saveProfileField<List<String>>(
    context,
    read: (u) => u.languagesSpoken,
    write: (u, value) => u.copyWith(languagesSpoken: value),
    value: result,
    send: (_) => ApiService.patchUser({'languages_spoken': result}),
  );
}

_FieldEditor _groupEditor(String groupTitle) => _FieldEditor(
  page: (context, chain) {
    final group = interestGroupByTitle(groupTitle);
    return InterestGroupPage(
      group: group,
      //the database has a flat list; the page wants it per section
      initialSelections: selectionsFromTags(
        group,
        _tagsFor(context, groupTitle),
      ),
      chain: chain,
    );
  },
  save: (context, result) => _saveGroup(context, groupTitle, result),
);

//Long lists (religion, political view) are always a page; the short ones are
//a dialog when edited on their own - see _FieldEditor.dialog.
_FieldEditor _choiceEditor(ProfileChoice choice, {bool short = false}) =>
    _FieldEditor(
      page: (context, chain) => ChoicePage(
        choice: choice,
        initialSelected: _user(context).choice(choice.key),
        chain: chain,
      ),
      save: (context, result) => _saveChoiceResult(context, choice, result),
      dialog: short ? choice : null,
    );

_FieldEditor _editorFor(ProfileField field) => switch (field) {
  ProfileField.hobbies => _groupEditor(kGroupHobbies),
  ProfileField.traits => _groupEditor(kGroupTraits),

  //THE BIO SAVES ITSELF and pops nothing, so there is never anything left
  //over to write afterwards
  ProfileField.bio => _FieldEditor(
    page: (_, chain) => BioPage(chain: chain),
    save: (_, _) async {},
  ),

  ProfileField.religion => _choiceEditor(kChoiceReligion),
  ProfileField.politicalView => _choiceEditor(kChoicePoliticalView),
  ProfileField.alcohol => _choiceEditor(kChoiceAlcohol, short: true),
  ProfileField.smoking => _choiceEditor(kChoiceSmoking, short: true),
  ProfileField.datingIntention => _choiceEditor(
    kChoiceDatingIntention,
    short: true,
  ),
  ProfileField.kids => _choiceEditor(kChoiceKids, short: true),
  ProfileField.orientation => _choiceEditor(
    kChoiceSexualOrientation,
    short: true,
  ),

  ProfileField.education => _FieldEditor(
    page: (context, chain) {
      final user = _user(context);
      return EducationPage(
        initialMajor: user.major,
        initialIsCurrentlyStudying: user.isCurrentlyStudying,
        chain: chain,
      );
    },
    save: _saveEducation,
  ),
  ProfileField.occupation => _FieldEditor(
    page: (context, chain) {
      final user = _user(context);
      return OccupationPage(
        initialJob: user.job,
        initialVolunteering: user.volunteering,
        chain: chain,
      );
    },
    save: _saveOccupation,
  ),
  ProfileField.pronouns => _FieldEditor(
    page: (context, chain) {
      final current = _user(context).choice(kChoicePronouns.key);
      return PronounsPage(
        initialValue: current.isEmpty ? null : current.first,
        chain: chain,
      );
    },
    save: _savePronouns,
  ),
  ProfileField.languages => _FieldEditor(
    page: (context, chain) => LanguagesPage(
      initialSelected: _user(context).languagesSpoken,
      chain: chain,
    ),
    save: _saveLanguages,
  ),
};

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

/// Open ONE question's editor and save whatever it returns - the Edit
/// Profile behaviour, where somebody came to change one thing.
Future<void> openProfileField(BuildContext context, ProfileField field) async {
  final editor = _editorFor(field);

  final dialog = editor.dialog;
  if (dialog != null) {
    final result = await showChoiceDialog(
      context,
      choice: dialog,
      initialSelected: _user(context).choice(dialog.key),
    );
    //null means dismissed - leave the answer alone. An empty list means
    //cleared.
    if (!context.mounted || result == null) return;
    await editor.save(context, result);
    return;
  }

  final result = await Navigator.push<Object?>(
    context,
    MaterialPageRoute<Object?>(builder: (_) => editor.page(context, null)),
  );
  if (!context.mounted) return;
  await editor.save(context, result);
}

/// Walk the questions from [from] to the end, each REPLACING the last.
///
/// FORWARD IS A REPLACEMENT, NEVER A POP AND A PUSH. Next hands the answer to
/// the chain, which starts saving it and pushReplacement's the following
/// question in the same frame - so Traits slides in over Hobbies and the list
/// underneath is never uncovered. The first version popped, waited for the
/// save to come back, and then pushed, and the list was on screen for the
/// whole network round trip.
///
/// BACK ENDS IT. The back arrow and the system back pop the current question
/// with its answer, which is saved, and the person is on the list they
/// started from - no exit button to find, and no way to be trapped part way
/// through fourteen optional questions. The stack is only ever the list plus
/// one question, so Back always means the list.
///
/// AFTER THE LAST QUESTION, [onFinished] - setup uses it to go straight on to
/// the date preferences, instead of leaving somebody on the list to scroll
/// down and find Continue. Without one, the chain simply returns to the list.
void runProfileFieldChain(
  BuildContext listContext,
  ProfileField from, {
  ProfileFieldChainFinished? onFinished,
}) {
  Navigator.push(
    listContext,
    _chainStep(listContext, ProfileField.values.indexOf(from), onFinished),
  );
}

Route<Object?> _chainStep(
  BuildContext listContext,
  int index,
  ProfileFieldChainFinished? onFinished,
) {
  final fields = ProfileField.values;
  final editor = _editorFor(fields[index]);

  final chain = ProfileFieldChain(
    next: (pageContext, result) {
      //SAVED AGAINST THE LIST, not the page: the page is about to be
      //replaced, and the list is still underneath for the whole chain.
      //Not awaited - waiting here is precisely what made the list show.
      unawaited(editor.save(listContext, result));

      if (index + 1 < fields.length) {
        Navigator.pushReplacement(
          pageContext,
          _chainStep(listContext, index + 1, onFinished),
        );
      } else if (onFinished != null) {
        onFinished(pageContext);
      } else {
        Navigator.pop(pageContext);
      }
    },
  );

  final route = MaterialPageRoute<Object?>(
    builder: (_) => editor.page(listContext, chain),
  );

  //THE BACK PATH. A page left by Back pops with its answer; a page left by
  //Next is replaced with NO result - so this only ever sees a value when the
  //person backed out, and the answer they gave on the way out is not lost.
  //It can never save twice: Next has already saved, and a replaced route
  //completes with null.
  route.popped.then((result) {
    if (result != null && listContext.mounted) {
      unawaited(editor.save(listContext, result));
    }
  });

  return route;
}

/// Every profile row Edit Profile shows below the photo grid, in order.
///
/// Returned as a LIST rather than one widget because both callers feed it to
/// [SliverStagger], which animates its children in one at a time - handing it
/// a single Column would make the whole block arrive as one lump.
///
/// [chain] makes each row start a walk through the remaining questions rather
/// than opening just that one - setup wants the walk, Edit Profile wants the
/// single edit it was asked for. [onChainFinished] is where a walk that
/// reaches the end goes next.
List<Widget> profileFieldSections(
  BuildContext context, {
  bool chain = false,
  ProfileFieldChainFinished? onChainFinished,
}) {
  //SUBSCRIBE HERE, not in each caller. Every row shows a value that its own
  //editor writes, so a screen that forgot to listen would display stale
  //answers with nothing to indicate it - the kind of bug found months later.
  Provider.of<ProfileProvider>(context);
  final text = AppLocalizations.of(context)!;
  final user = _user(context);

  void tap(ProfileField field) => chain
      ? runProfileFieldChain(context, field, onFinished: onChainFinished)
      : unawaited(openProfileField(context, field));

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
            onTap: () => tap(field),
          ),
        //Bio saves itself on its own page, so there is nothing to summarise
        //on the row
        NavRow(
          label: catalogueLabel(text, kGroupBio),
          onTap: () => tap(ProfileField.bio),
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
            onTap: () => tap(field),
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
            onTap: () => tap(field),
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
            onTap: () => tap(field),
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
          onTap: () => tap(ProfileField.education),
        ),
        NavRow(
          label: text.occupation,
          trailing: user.job ?? '',
          onTap: () => tap(ProfileField.occupation),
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
          onTap: () => tap(ProfileField.pronouns),
        ),
        NavRow(
          label: catalogueLabel(text, kChoiceSexualOrientation.title),
          trailing: _choiceSummary(context, kChoiceSexualOrientation),
          onTap: () => tap(ProfileField.orientation),
        ),
        NavRow(
          label: text.languagesSpoken,
          trailing: user.languagesSpoken.isEmpty
              ? ''
              : '${user.languagesSpoken.length}',
          onTap: () => tap(ProfileField.languages),
        ),
      ],
    ),
  ];
}
