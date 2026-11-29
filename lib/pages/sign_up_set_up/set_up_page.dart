//The initial setup after the user sing's up
//Here the user needs to provide their phone number
//Phone number is required because it is harder to fill the app with bots
//General information and settings can also be given in this page
//like bio, age, interests etc...

//This page is shown only once after the user sign's up.
//If the user quits the app while in this page then the app will
//launch here next time

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:foitifinder/l10n/app_localizations.dart';
import 'package:foitifinder/theme/app_colors.dart';
import 'package:foitifinder/wrappers/setup_steps.dart';
import 'package:foitifinder/providers/profile_provider.dart';
import 'package:foitifinder/utils/age.dart';
import 'package:foitifinder/utils/height.dart';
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

  //TRUE ONCE SOMEBODY HAS TRIED TO LEAVE WITHOUT AN AGE. Until then the field
  //asks calmly; after it, the field itself goes red and says what is wrong.
  //The distinction is worth the flag: a form already shouting on arrival
  //reads as broken, and one that never shouts leaves a dimmed button with no
  //explanation at all.
  bool _ageRefused = false;

  //so a refused tap can scroll the field into view before lighting it up -
  //a message that is off screen explains nothing
  final GlobalKey _ageFieldKey = GlobalKey();
  DateTime? _birthday;

  //HEIGHT: asked here because it is one of the four things the feed filters
  //on in SQL, alongside age, gender and language. Optional, unlike the age -
  //an empty box is a fine answer, a typo is not.
  late final TextEditingController _heightController;
  bool _heightRefused = false;
  final GlobalKey _heightFieldKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    final user = Provider.of<ProfileProvider>(
      context,
      listen: false,
    ).currentUser!;

    _birthday = user.birthday;
    //prefilled for somebody who came Back from the next step: the height
    //they gave is already saved, and an empty box would look like it was lost
    _heightController = TextEditingController(
      text: user.heightCm?.toString() ?? '',
    );
  }

  @override
  void dispose() {
    _heightController.dispose();
    super.dispose();
  }

  //What the height box holds: no answer (valid, null), a height (valid, cm),
  //or something that cannot be one (not valid).
  ({bool valid, int? cm}) _readHeight() {
    final input = _heightController.text.trim();
    if (input.isEmpty) return (valid: true, cm: null);
    final cm = validHeightCm(input);
    return (valid: cm != null, cm: cm);
  }

  //SAME TREATMENT AS A MISSING AGE: point at the field rather than raise a
  //message somewhere else. Only a typo gets here - an empty box is allowed.
  void _refuseHeight() {
    setState(() => _heightRefused = true);
    final fieldContext = _heightFieldKey.currentContext;
    if (fieldContext != null) {
      Scrollable.ensureVisible(
        fieldContext,
        duration: AppMotion.base,
        curve: AppMotion.standard,
        alignment: 0.1,
      );
    }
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
    setState(() {
      _birthday = picked;
      //the complaint goes the moment it stops being true
      _ageRefused = false;
    });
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

    //POINT AT THE FIELD, DO NOT JUST SAY NO. A snackbar names the problem
    //somewhere other than where the problem is, and a dimmed button says
    //nothing at all - so the tap turns the birthday field red, puts the
    //sentence under it, and scrolls it into view. The thing to fix is then
    //the thing that just moved.
    setState(() => _ageRefused = true);
    final fieldContext = _ageFieldKey.currentContext;
    if (fieldContext != null) {
      Scrollable.ensureVisible(
        fieldContext,
        duration: AppMotion.base,
        curve: AppMotion.standard,
        alignment: 0.1,
      );
    }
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

    final height = _readHeight();
    if (!height.valid) {
      _refuseHeight();
      return;
    }

    //ONLY WHAT CHANGED, as one PATCH. The picker cannot return an out of
    //range date and the height has just been checked, so there is nothing
    //left to validate. A height of null IS sent when one was saved before
    //and the box is now empty - patchUser sends nulls, which is how a
    //cleared height reaches the database (updateUserData would drop it).
    final fields = <String, dynamic>{
      if (_birthday != user.birthday)
        'birthday': _birthday!.toIso8601String().split('T').first,
      if (height.cm != user.heightCm) 'height_cm': height.cm,
    };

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
    //CAUGHT, unlike before. A failed save used to escape this method with
    //the loading overlay still up - the same frozen-spinner failure as the
    //Allow button on the notifications screen.
    try {
      await ApiService.patchUser(fields);
      await settings.confirmOnSetUp();
    } catch (_) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(text.errorOccured), backgroundColor: Colors.red),
      );
      return;
    }

    if (!mounted) return;
    setState(() {
      _isLoading = false;
    });
    _onToTheNextStep(heightCm: height.cm);
  }

  //THE AGE IS WHAT MARKS THIS STEP DONE (setup_steps.dart), so it goes into
  //the cached profile before moving on. Without it the shared rule would
  //read "no birthday" and send the person straight back here - and so would
  //the next launch, which is how the photo step came back after a restart.
  //The height goes in too, when one was given, so the profile and the next
  //screens show it at once.
  //
  //THIS SCREEN STAYS UNDERNEATH, the one place in setup that does: Back
  //from the profile questions returns here with the date still filled in.
  void _onToTheNextStep({int? heightCm}) {
    context.read<ProfileProvider>().updateLocalUser(
      birthday: _birthday,
      heightCm: heightCm,
    );
    continueSetup(context, keepThisPage: true);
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
      _onToTheNextStep();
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
                    key: _ageFieldKey,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    //a read-only field that opens the picker: typing a date
                    //invites every ambiguous format there is
                    child: SpringPress(
                      child: InkWell(
                        onTap: _pickBirthday,
                        child: InputDecorator(
                          decoration: InputDecoration(
                            labelText: text.birthday,
                            //THE SAME SENTENCE IN TWO VOICES, which is what
                            //InputDecoration does for free: grey underneath
                            //while the field is merely empty, red and in the
                            //helper's place once a button has been refused.
                            //One string, so the two cannot drift into saying
                            //different things.
                            helperText: _birthday == null
                                ? text.ageRequired
                                : null,
                            errorText: _ageRefused ? text.ageRequired : null,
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
                  //Height
                  SectionHeader(text.addHeight),
                  Padding(
                    key: _heightFieldKey,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: TextField(
                      controller: _heightController,
                      keyboardType: TextInputType.number,
                      textInputAction: TextInputAction.done,
                      //digits only and three of them, the same box as Account
                      //Settings: "1,80" and "180cm" cannot even be typed
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                        LengthLimitingTextInputFormatter(3),
                      ],
                      decoration: InputDecoration(
                        labelText: text.height,
                        suffixText: text.cm,
                        errorText: _heightRefused
                            ? text.invalidHeight(kMinHeightCm, kMaxHeightCm)
                            : null,
                        errorMaxLines: 2,
                      ),
                      //the complaint goes the moment they start fixing it
                      onChanged: (_) {
                        if (_heightRefused) {
                          setState(() => _heightRefused = false);
                        }
                      },
                    ),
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
                      //DIMMED BUT STILL TAPPABLE while the age is missing.
                      //A truly disabled button cannot explain why it is
                      //disabled, which leaves the only question on the screen
                      //unanswered; this one looks unready and, when pressed,
                      //lights up the field holding it.
                      dimmed: _birthday == null,
                      onPressed: () => confirmAndExit(),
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
