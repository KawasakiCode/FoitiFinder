//The initial setup after the user sing's up
//Here the user needs to provide their phone number
//Phone number is required because it is harder to fill the app with bots
//General information and settings can also be given in this page
//like bio, age, interests etc...

//This page is shown only once after the user sign's up.
//If the user quits the app while in this page then the app will
//launch here next time

import 'package:flutter/material.dart';
import 'package:foitifinder/l10n/app_localizations.dart';
import 'package:foitifinder/pages/sign_up_set_up/profile_details_page.dart';
import 'package:foitifinder/providers/profile_provider.dart';
import 'package:foitifinder/utils/age.dart';
import 'package:foitifinder/providers/settings_providers.dart';
import 'package:foitifinder/services/api_services.dart';
import 'package:foitifinder/widgets/nav_row.dart';
import 'package:foitifinder/widgets/polish.dart';
import 'package:provider/provider.dart';
import 'package:foitifinder/widgets/loading_overlay.dart';
import 'package:foitifinder/widgets/primary_button.dart';

class SetUpPage extends StatefulWidget {
  const SetUpPage({super.key});

  @override
  State<SetUpPage> createState() => _SetUpPageState();
}

class _SetUpPageState extends State<SetUpPage> {
  AppLocalizations get text => AppLocalizations.of(context)!;

  bool _isLoading = false;
  DateTime? _birthday;

  @override
  void initState() {
    super.initState();
    final user = Provider.of<ProfileProvider>(
      context,
      listen: false,
    ).currentUser!;

    _birthday = user.birthday;
  }

  //Pick a birthday. Bounded at 18 years ago so an under-age date cannot be
  //chosen at all: an invalid value is unreachable rather than rejected after
  //the fact.
  Future<void> _pickBirthday() async {
    final latest = birthdayForAge(18);
    final picked = await showDatePicker(
      context: context,
      initialDate: _birthday ?? birthdayForAge(20),
      firstDate: birthdayForAge(100),
      lastDate: latest,
      helpText: text.birthday,
    );
    if (picked == null) return;
    setState(() => _birthday = picked);
  }

  //THE ONE ANSWER THIS SCREEN WILL NOT GO ON WITHOUT.
  //
  //WHY THE AGE AND NOTHING ELSE HERE. A missing birthday does not narrow who
  //somebody is shown to, it takes them OUT of the age filter in both
  //directions: backend/visibility.py keeps a null birthday against every age
  //range, and skips the reverse check entirely for a user who has none. So
  //leaving it blank does not read as "I would rather not say" - it means
  //being shown to everybody and being shown everybody, which is the opposite
  //of what anybody skipping it intends. It is also the only thing that makes
  //the 18+ column mean something, since is_old_enough(None) passes.
  //
  //A MESSAGE RATHER THAN A DEAD BUTTON for Skip, because a Skip that does
  //nothing when pressed is indistinguishable from a broken one. Confirm is
  //disabled instead and the hint under the field says why, so this only
  //fires for Skip and for the race where a value is cleared mid-tap.
  bool _hasBirthday() {
    if (_birthday != null) return true;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(text.ageRequired)));
    return false;
  }

  //Put user data if available in the database
  void confirmAndExit() async {
    final user = Provider.of<ProfileProvider>(
      context,
      listen: false,
    ).currentUser!;
    final settings = Provider.of<SettingsProvider>(context, listen: false);

    if (!_hasBirthday()) return;

    DateTime? newBirthday;

    //the picker cannot return an out of range date, so there is nothing left
    //to validate here - only whether it changed
    if (_birthday != user.birthday) {
      newBirthday = _birthday;
    }

    setState(() {
      _isLoading = true;
    });

    //NO has_finished_set_up HERE ANY MORE. It is set by the LAST screen of
    //the flow (date preferences), because it is what SetupWrapper reads to
    //decide the flow is over - setting it here would have let somebody who
    //closed the app on one of the two following screens come back to the
    //deck having never been asked those questions.
    //
    //IT ALSO FIXES A SILENT HOLE. The flag used to ride along on this
    //request, which only ran `if (newBio != null || newBirthday != null)` -
    //so confirming without touching either field set nothing, and the next
    //launch put the user back in setup with no way to tell why.
    if (newBirthday != null) {
      await ApiService.updateUserData(uid: user.uid, birthday: newBirthday);
    }

    await settings.confirmOnSetUp();

    if (!mounted) return;
    setState(() {
      _isLoading = false;
    });

    if (!mounted) return;
    _openNextStep();
  }

  //ON TO THE REST OF THE PROFILE, not into the app. Pushed rather than
  //replacing the stack, so the back arrow on the next screen returns here
  //with the bio and birthday still filled in.
  void _openNextStep() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const SetupProfileDetails()),
    );
  }

  void skipSetUp() async {
    final settings = Provider.of<SettingsProvider>(context, listen: false);
    final user = Provider.of<ProfileProvider>(
      context,
      listen: false,
    ).currentUser!;

    if (!_hasBirthday()) return;

    setState(() {
      _isLoading = true;
    });
    try {
      //THE AGE IS KEPT EVEN ON SKIP. Skip means "I do not want to answer the
      //rest of this screen", not "throw away the date I just picked" - and
      //losing it to the wrong button would send somebody back here on the
      //next launch with no idea what they had done wrong.
      if (_birthday != user.birthday) {
        await ApiService.updateUserData(uid: user.uid, birthday: _birthday);
      }

      //SKIPS THIS SCREEN, NOT THE WHOLE FLOW. It used to end setup outright,
      //which was defensible when this was the only screen in it and is not
      //now that the profile questions and the date preferences come after -
      //skipping the gender question should not also decline to ask about
      //hobbies.
      await settings.clearSkipOnSetUp();

      if (!mounted) return;
      setState(() {
        _isLoading = false;
      });

      if (!mounted) return;
      _openNextStep();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(text.errorOccured), backgroundColor: Colors.red),
      );
    }
  }

  //UI
  @override
  Widget build(BuildContext context) {
    final settings = Provider.of<SettingsProvider>(context);
    return GestureDetector(
      onTap: () => FocusScope.of(context).unfocus(),
      child: GlassScaffold(
        appBar: PageAppBar(
          title: text.editProfile,
          actions: [
            SpringPress(
              child: TextButton(
                onPressed: () => skipSetUp(),
                child: Text(text.skip),
              ),
            ),
            const SizedBox(width: 8),
          ],
        ),
        body: LoadingOverlay(
          isLoading: _isLoading,
          child: GlassScroll(
            slivers: [
              SliverStagger(
                padding: EdgeInsets.zero,
                children: [
                  //Age controller
                  SectionHeader(text.addAge),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    //a read-only field that opens the picker: typing a date
                    //invites every ambiguous format there is
                    child: SpringPress(
                      child: InkWell(
                        onTap: _pickBirthday,
                        child: InputDecorator(
                          decoration: InputDecoration(
                            labelText: text.birthday,
                            suffixIcon: const Icon(
                              Icons.calendar_today,
                              size: 24,
                            ),
                          ),
                          child: Text(
                            _birthday == null
                                ? ''
                                : '${_birthday!.day}/${_birthday!.month}/${_birthday!.year}',
                          ),
                        ),
                      ),
                    ),
                  ),
                  //SAID BEFORE THE BUTTON IS REACHED rather than after it
                  //is tapped: a disabled Confirm with no explanation is a
                  //dead end, and this is the sentence that opens it.
                  if (_birthday == null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                      child: Text(text.ageRequired, style: mutedText(context)),
                    ),
                  //NO BIO HERE. The next step asks for it on a page of its
                  //own (BioPage, through the shared profile rows), and being
                  //asked the same question twice in one flow reads as a bug -
                  //especially when the second one is the richer editor.
                  //Gender
                  SectionHeader(text.addGender),
                  CardGroup(
                    dividers: true,
                    children: [
                      CheckRow(
                        label: text.male,
                        selected: settings.gender == "Male",
                        onTap: () =>
                            settings.changeGender("Male", saveToDb: false),
                      ),
                      CheckRow(
                        label: text.female,
                        selected: settings.gender == "Female",
                        onTap: () =>
                            settings.changeGender("Female", saveToDb: false),
                      ),
                    ],
                  ),
                  //Confirm button
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 24, 16, 0),
                    child: PrimaryButton(
                      label: text.confirm,
                      //greyed out until the age is there, the same way the
                      //photo step greys out under the minimum: the rule is
                      //easier to read off a disabled button than out of an
                      //error that only appears once it is pressed
                      onPressed: _birthday == null
                          ? null
                          : () => confirmAndExit(),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
