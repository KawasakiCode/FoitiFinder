//Decides what page to push depending if user finished the initial sign up setup or not
//gets called only by auth wrapper

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:foitifinder/widgets/launch_screen.dart';
import 'package:foitifinder/l10n/app_localizations.dart';
import 'package:foitifinder/main_screen.dart';
import 'package:foitifinder/models/user_model.dart';
import 'package:foitifinder/pages/auth_pages/login.dart';
import 'package:foitifinder/pages/auth_pages/verify_email.dart';
import 'package:foitifinder/pages/sign_up_set_up/add_photos.dart';
import 'package:foitifinder/pages/sign_up_set_up/instagram_page.dart';
import 'package:foitifinder/pages/sign_up_set_up/notifications_page.dart';
import 'package:foitifinder/pages/sign_up_set_up/set_up_page.dart';
import 'package:foitifinder/providers/profile_provider.dart';
import 'package:foitifinder/providers/settings_providers.dart';
import 'package:provider/provider.dart';

class SetupWrapper extends StatefulWidget {
  final User? firebaseUser;
  const SetupWrapper({super.key, required this.firebaseUser});

  @override
  State<SetupWrapper> createState() => _SetupWrapperState();
}


class _SetupWrapperState extends State<SetupWrapper> {
  AppLocalizations get text => AppLocalizations.of(context)!;

  UserModel? currentUser;
  bool isLoading = true;
  //true when we could not reach the backend at all. Deliberately distinct from
  //"the backend told us this account does not exist" - see _loadData.
  bool loadError = false;

  //The signed-in user. FirebaseAuth.instance.currentUser can still be null for
  //a moment after startup while the SDK restores the session from disk, so fall
  //back to the user AuthWrapper already proved exists. Reading only the live
  //value made this branch flip at random: release builds start fast enough to
  //lose that race, take the wrong path, and sign a valid user out for good.
  User? get _fbUser => FirebaseAuth.instance.currentUser ?? widget.firebaseUser;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    final profileProvider = Provider.of<ProfileProvider>(context, listen: false);
    final settingsProvider = Provider.of<SettingsProvider>(context, listen: false);

    //Email verification is mandatory, and an unverified user has nothing to
    //load anyway: every data endpoint is gated on a verified email.
    final fbUser = _fbUser;
    if (fbUser != null && !fbUser.emailVerified) {
      setState(() => isLoading = false);
      return;
    }

    //CRITICAL path: load the profile (from disk cache, or the backend).
    //A disk-cached user resolves instantly; only a cache miss touches the network.
    bool loadFailed = false;
    try {
      await profileProvider
          .loadUser(uid: fbUser?.uid)
          .timeout(const Duration(seconds: 8));
    } catch (_) {
      //timeout, offline, 401/403 or a 5xx: we do not KNOW whether the account
      //exists, which is a completely different thing from knowing it doesn't
      loadFailed = true;
    }

    if (!mounted) return;

    final user = profileProvider.currentUser;

    //Couldn't reach the backend -> keep the session and offer a retry.
    //Signing out here would destroy a perfectly good login on any network
    //blip or Render cold start, and because signOut() clears the persisted
    //session the app could never recover from it on later launches.
    if (user == null && loadFailed) {
      setState(() {
        loadError = true;
        isLoading = false;
      });
      return;
    }

    //loadUser finished cleanly and still found nothing -> the backend answered
    //404, so this account really is gone (deleted or banned). Only this case
    //justifies signing out.
    if (user == null) {
      await FirebaseAuth.instance.signOut();
      return; //authStateChanges rebuilds AuthWrapper -> LoginPage
    }

    //Settings are SECONDARY: fire-and-forget so a slow/booting backend can't
    //hang the load. It updates the theme/notifications in the background once
    //it returns.
    if (fbUser != null) {
      settingsProvider.fetchSettingsFromApi(fbUser.uid).catchError((_) {});
    }

    setState(() {
      currentUser = user;
      loadError = false;
      isLoading = false;
    });
  }

  Future<void> _retry() async {
    setState(() {
      loadError = false;
      isLoading = true;
    });
    await _loadData();
  }

  @override
  Widget build(BuildContext context) {
    if (isLoading) {
      //the native launch gradient, continued - see LaunchScreen
      return const LaunchScreen();
    }

    //Backend unreachable: the user stays signed in and can try again, instead
    //of being bounced to the login page.
    if (loadError) {
      return Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(text.errorOccured, textAlign: TextAlign.center),
                const SizedBox(height: 16),
                ElevatedButton(onPressed: _retry, child: Text(text.retry)),
              ],
            ),
          ),
        ),
      );
    }

    //Email verification is mandatory before any onboarding step, and it is
    //checked before the "no profile" branch: an unverified user may have no
    //backend row yet (or had it deleted mid-flow) and must still be able to
    //reach the gate to verify or delete their account.
    final fbUser = _fbUser;
    if (fbUser != null && !fbUser.emailVerified) {
      return const VerifyEmail();
    }
    if (currentUser == null) {
      return const LoginPage();
    }
    //Onboarding order: email verified -> instagram -> photos -> profile
    //basics -> the rest of the profile -> date preferences.
    //
    //THIS WRAPPER ONLY GETS THEM AS FAR AS SetUpPage. The last three screens
    //are a pushed chain (SetUpPage -> SetupProfileDetails ->
    //DatePreferencesPage), because this state holds `currentUser` in a field
    //read once in _loadData rather than watching ProfileProvider - so a flag
    //written by one of those screens would not rebuild this. The chain's last
    //screen is what writes has_finished_set_up, which is why closing the app
    //part way through it comes back to SetUpPage with the answers already
    //given still saved: every row on those two screens writes itself.
    //
    //EVERY LAUNCH COMES THROUGH HERE, so an unfinished step is not something
    //the user can walk away from: closing the app during setup and reopening
    //it lands them back on the step they left. That is the only thing making
    //the handle and the photos actually required, since both columns are
    //nullable in Postgres (the row is created at registration, before any of
    //this is asked).
    //THE HANDLE IS CHECKED BEFORE has_finished_set_up, which is what makes it
    //required for EVERY account and not just new ones. The column was added
    //after people had already finished setup, so a check further down would
    //have been skipped for exactly the accounts that are missing it. It is
    //also the first thing asked of a new user, before anything is invested:
    //it is the most personal question here and the likeliest reason to
    //abandon setup, so someone unwilling to share it should find that out now
    //rather than after three photos and a bio. See instagram_page.dart.
    if (!currentUser!.hasInstagramHandle) {
      return const InstagramPage();
    }

    bool hasFinishedSetUp = currentUser!.hasFinishedSetUp;
    if (hasFinishedSetUp) {
      //ONE LAST STEP, ONCE. Permission to send the two match pushes is asked
      //here rather than earlier because this is the end of setup on every
      //path through this wrapper - including the ones that skip the photo or
      //profile steps for an account that already has them.
      //
      //It cannot be asked usefully any later. One of those pushes is how a
      //user finds out they have a match at all, so waiting for a match to
      //make the request feel relevant means the first one goes unheard.
      //See notifications_page.dart for why it is a screen and not the bare
      //OS prompt.
      //
      //LISTENED TO, not read: answering the question writes the flag and
      //notifies, which is what rebuilds this into MainScreen.
      if (!context.watch<SettingsProvider>().hasBeenAskedAboutNotifications) {
        return const NotificationsPage();
      }
      return MainScreen(uid: fbUser!.uid);
    }
    //no photos yet -> the photo step
    else if (!currentUser!.hasPhotos) {
      return const AddPhotos();
    }
    //has photos but hasn't finished the profile setup -> the setup step
    else {
      return const SetUpPage();
    }
  }
}
