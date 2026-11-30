//The provider that loads and changes global settings like dark mode, language.
//used only for settings within the settings page

import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:foitifinder/theme/app_colors.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:foitifinder/models/settings_model.dart';
import 'package:foitifinder/models/user_model.dart';
import 'package:foitifinder/services/api_services.dart';
import 'package:foitifinder/utils/interested_in.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:permission_handler/permission_handler.dart';

class SettingsProvider extends ChangeNotifier {
  final SharedPreferences _prefs;

  //The provider when initialized loads data from disk or if disk is empty loads the defaults
  //using this way we save the time of making a call to the db
  //99% of the time disk will be correct anyway
  SettingsProvider(this._prefs) {
    _loadDefaults();
  }

  //State variables (private)
  ThemeMode _themeMode = ThemeMode.light;
  bool _matchNotificationsEnabled = false;
  Set<String> _preferredGender = {};
  RangeValues _ageRange = RangeValues(0, 0);
  //ENGLISH BY DEFAULT - the reasoning is in _loadDefaults below, and the
  //backend hands a new account the same language (routers/users.py).
  Locale _locale = const Locale('en');
  bool _localeSwitching = false;
  bool _osPermission = false;
  String _gender = "";
  //Getters
  ThemeMode get themeMode => _themeMode;
  bool get matchNotificationsEnabled => _matchNotificationsEnabled;
  Set<String> get preferredGender => _preferredGender;
  RangeValues get ageRange => _ageRange;
  Locale get locale => _locale;
  //true while a language change is in flight, so main.dart can hold a curtain
  //over the rebuild instead of letting every string snap over at once
  bool get localeSwitching => _localeSwitching;
  bool get osPermission => _osPermission;
  //WHETHER SETUP HAS ASKED ABOUT NOTIFICATIONS YET. Read straight off disk
  //rather than mirrored into a field: SetupWrapper needs the answer while
  //deciding what to build, and _prefs is already loaded by then.
  //
  //ON DISK, NOT IN POSTGRES, deliberately. It records that a question was
  //put to somebody on this device, not a preference about them - reinstalling
  //is a fair reason to be asked once more, and asking is cheap while a
  //permanently denied OS prompt is not.
  bool get hasBeenAskedAboutNotifications =>
      _prefs.getBool('notifications_asked') ?? false;
  String get gender => _gender;

  void _loadDefaults() {
    //isDark==true means DARK (matches toggleTheme + fetchSettingsFromApi);
    //default (no saved pref) is dark.
    _themeMode = (_prefs.getBool('isDark') ?? true)
        ? ThemeMode.dark
        : ThemeMode.light;
    _matchNotificationsEnabled =
        (_prefs.getBool('match_notifications_enabled') ?? false) ? true : false;
    //KEY NAME MATTERS: changeLanguage() and fetchSettingsFromApi() both write
    //'language_code'. Reading 'language' here meant this lookup ALWAYS missed,
    //so every launch started in the fallback language and then visibly flipped
    //to the real one once fetchSettingsFromApi returned.
    //
    //ENGLISH IS THAT FALLBACK, and the comparison is against 'el' rather than
    //'en' so that ANYTHING unrecognised - nothing on disk yet, a cleared pref,
    //a language a later build stops shipping - lands in English rather than
    //Greek. The app is shown to recruiters as well as to Greek students, and
    //English is the one a stranger can navigate out of.
    _locale = _prefs.getString('language_code') == 'el'
        ? const Locale('el')
        : const Locale('en');
    _ageRange = RangeValues(18, 30);
    _preferredGender = {};
    _gender = "";
  }

  Future<void> fetchSettingsFromApi(String uid) async {
    SettingsModel data = await ApiService.getUsersSettings(uid);
    UserModel? userData = await ApiService.getUserData(uid);
    //Theme
    if (_prefs.getBool('isDark') == null) {
      bool isDark = data.isDark ?? false;
      _themeMode = isDark ? ThemeMode.dark : ThemeMode.light;
      _prefs.setBool('isDark', isDark);
    } else {
      _themeMode = _prefs.getBool('isDark')! ? ThemeMode.dark : ThemeMode.light;
    }

    //Interests
    //NOTE: the prefs key changed with the column rename, so the first launch
    //after this ships finds nothing on disk and refetches from the API once.
    //Graceful - nothing is lost, it just costs one round trip.
    if (_prefs.getStringList('preferred_gender') == null) {
      _preferredGender = (userData?.preferredGender == null
          ? {}
          : userData!.preferredGender!.split(',').toSet());
      _prefs.setStringList('preferred_gender', _preferredGender.toList());
    } else {
      List<String>? savedList = _prefs.getStringList('preferred_gender');
      if (savedList != null) {
        _preferredGender = savedList.toSet();
      }
    }

    if (_prefs.getString('gender') == null) {
      _gender = userData?.gender ?? "";
      _prefs.setString('gender', _gender);
    } else {
      _gender = _prefs.getString('gender') ?? "";
    }

    //Age range
    if (_prefs.getInt('min_age') == null || _prefs.getInt('max_age') == null) {
      _ageRange = RangeValues(
        userData?.minAgeRange == null ? 18 : userData!.minAgeRange!.toDouble(),
        userData?.maxAgeRange == null ? 30 : userData!.maxAgeRange!.toDouble(),
      );
      _prefs.setInt('min_age', _ageRange.start.round());
      _prefs.setInt('max_age', _ageRange.end.round());
    } else {
      int? min = _prefs.getInt('min_age');
      int? max = _prefs.getInt('max_age');
      _ageRange = RangeValues(min!.toDouble(), max!.toDouble());
    }

    //Language
    String langCode;
    if (_prefs.getString('language_code') == null) {
      langCode = data.language!;
      _locale = Locale(langCode);
      _prefs.setString('language_code', data.language!);
    } else {
      langCode = _prefs.getString('language_code')!;
      _locale = Locale(langCode);
    }

    //Notifications
    bool matchPushNotifications;
    if (_prefs.getBool('match_notifications_enabled') == null) {
      //Does the os give permission?
      bool osPermission = await checkNotificationPermission();
      _osPermission = osPermission;
      //If os and db return true then enable notifications else keep false
      if (osPermission && data.isMatchNotificationsOn!) {
        matchPushNotifications = true;
        _prefs.setBool('match_notifications_enabled', true);
      } else {
        matchPushNotifications = false;
        _prefs.setBool('match_notifications_enabled', false);
      }
    } else {
      _osPermission = await checkNotificationPermission();
      if (_osPermission) {
        matchPushNotifications =
            _prefs.getBool('match_notifications_enabled') ?? false;
      } else {
        matchPushNotifications = false;
      }
    }
    //Firebase code to give permission for push notifications
    try {
      FirebaseMessaging messaging = FirebaseMessaging.instance;
      NotificationSettings settings = await messaging.getNotificationSettings();

      if (settings.authorizationStatus == AuthorizationStatus.authorized &&
          matchPushNotifications) {
        _matchNotificationsEnabled = true;
      } else {
        _matchNotificationsEnabled = false;
      }
    } catch (e) {
      _matchNotificationsEnabled = false;
    }

    notifyListeners();
  }

  //Theme change function
  void toggleTheme(bool isDark) async {
    _themeMode = isDark ? ThemeMode.dark : ThemeMode.light;
    notifyListeners();

    await _prefs.setBool('isDark', isDark);
    await ApiService.updateUsersSettings(
      isDarkMode: isDark,
      uid: FirebaseAuth.instance.currentUser!.uid,
    );
  }

  //Only handles the OS permission
  Future<bool> _ensureOsPermission() async {
    FirebaseMessaging messaging = FirebaseMessaging.instance;
    NotificationSettings settings = await messaging.requestPermission(
      alert: true,
      badge: true,
      sound: true,
    );

    if (settings.authorizationStatus == AuthorizationStatus.authorized) {
      _osPermission = true;
      return true;
    } else {
      // User denied permissions in the OS settings
      _osPermission = false;
      return false;
    }
  }

  //Setup has put the notifications question; do not put it again.
  Future<void> markNotificationsAsked() async {
    await _prefs.setBool('notifications_asked', true);
    //SetupWrapper watches this provider and moves on once it is set
    notifyListeners();
  }

  //RETURNS WHETHER IT WORKED, because it can fail for a reason only the user
  //can fix. Turning this on needs the OS permission, and the OS may simply
  //say no - after two refusals Android stops asking at all and the only way
  //back is the system settings screen.
  //
  //The provider shows no UI of its own: it reports, and the settings page
  //explains.
  Future<bool> toggleMatchNotifications(bool value) async {
    // If turning ON, we must check OS permission first
    if (value == true) {
      bool hasPermission = await _ensureOsPermission();
      if (!hasPermission) {
        // If OS says no, we force the switch back to off
        _matchNotificationsEnabled = false;
        notifyListeners();
        return false;
      }
    }

    _matchNotificationsEnabled = value;
    notifyListeners();
    await _prefs.setBool('match_notifications_enabled', value);

    //THE SERVER COPIES ARE SYNCED BEHIND THE ANSWER, NOT IN FRONT OF IT.
    //Both callers - the setup question and the switch in Settings - need to
    //know what the person chose, which is settled the moment the OS dialog
    //returns. Making them wait on Firestore and the API as well is how the
    //Allow button came to spin forever.
    unawaited(_syncMatchNotifications(value));
    return true;
  }

  //Where the backend looks before sending a push: the Firestore document
  //(read alongside the FCM token) and the settings row.
  //
  //SET WITH MERGE, NOT UPDATE. update() fails on a document that does not
  //exist, and for a new account it does not exist yet - MainScreen creates
  //it with the push token, and somebody in setup has never reached
  //MainScreen. That failure, unhandled, is what froze the setup screen.
  //merge creates the document or touches the one field, whichever is needed,
  //and MainScreen's own write merges into it afterwards.
  //
  //NEVER THROWS. A copy that fails to sync costs a push or two until the
  //next launch writes it again; it must not cost the screen that asked.
  Future<void> _syncMatchNotifications(bool value) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    try {
      await FirebaseFirestore.instance
          .collection('users')
          .doc(uid)
          .set({'match_notifications': value}, SetOptions(merge: true))
          .timeout(const Duration(seconds: 10));
    } catch (_) {}
    try {
      await ApiService.updateUsersSettings(
        uid: uid,
        isMatchNotificationsOn: value,
      );
    } catch (_) {}
  }

  //Add or remove a gender from the preference. Everyone cannot be combined
  //with the others - see utils/interested_in.dart.
  void addRemovePreferredGender(String gender, {bool saveToDb = true}) {
    _preferredGender = toggleInterestedIn(_preferredGender, gender);
    notifyListeners();
    if (saveToDb) {
      _savePreferredGender();
    }
  }

  //Store the gender preference on disk and in the database
  Future<void> _savePreferredGender() async {
    _prefs.setStringList('preferred_gender', _preferredGender.toList());
    final String joined = _preferredGender.join(',');
    await ApiService.updateUserData(
      uid: FirebaseAuth.instance.currentUser!.uid,
      preferredGender: joined,
    );
  }

  //Split range values to save them to disk
  Future<void> saveAgeRange(RangeValues values, {bool saveToDb = true}) async {
    _ageRange = values;
    if (saveToDb) {
      _prefs.setInt('min_age', values.start.round());
      _prefs.setInt('max_age', values.end.round());
      notifyListeners();
      await ApiService.updateUserData(
        uid: FirebaseAuth.instance.currentUser!.uid,
        minAgeRange: values.start.round(),
        maxAgeRange: values.end.round(),
      );
    } else {
      notifyListeners();
    }
  }

  //Take a gender that has ALREADY been saved to the backend elsewhere (the
  //account settings gender page). Memory and disk only - changeGender would
  //PATCH it a second time.
  Future<void> setLocalGender(String gender) async {
    _gender = gender;
    notifyListeners();
    await _prefs.setString('gender', _gender);
  }

  //Changing the locale rebuilds MaterialApp, so EVERY string on screen swaps in
  //a single frame. Done bare that reads as a violent flicker - text changes and
  //layouts jump at the same instant with nothing to explain it.
  //
  //So: fade a curtain in, swap the locale while it is opaque, fade it back out.
  //The strings still change instantly, but the change happens where the eye
  //cannot see it and the app appears to settle into the new language.
  //
  //A curtain rather than an AnimatedSwitcher on the whole app: switching a
  //keyed subtree at the root would rebuild the Navigator and throw away the
  //navigation stack, dumping the user out of Settings.
  static const Duration localeFadeDuration = AppMotion.fast;

  Future<void> changeLanguage(String languageCode) async {
    //already in this language: a full app rebuild and an API call for nothing
    if (_locale.languageCode == languageCode) return;

    _localeSwitching = true;
    notifyListeners();
    //let the curtain actually reach full opacity before anything changes
    await Future.delayed(localeFadeDuration);

    _locale = Locale(languageCode);
    notifyListeners();
    //one frame for the rebuilt tree to lay out under the curtain, so the fade
    //out never reveals a half-painted screen
    await Future.delayed(const Duration(milliseconds: 32));

    _localeSwitching = false;
    notifyListeners();

    _prefs.setString('language_code', languageCode);
    await ApiService.updateUsersSettings(
      uid: FirebaseAuth.instance.currentUser!.uid,
      language: languageCode,
    );
  }

  //Clear all prefs for logout
  Future<void> clearData() async {
    await _prefs.clear();
    _loadDefaults();
    notifyListeners();
  }

  void changeGender(String gender, {bool saveToDb = true}) async {
    if (gender == "") {
      _gender = "";
    } else {
      _gender = gender;
    }
    if (saveToDb) {
      notifyListeners();
      _prefs.setString('gender', _gender);
      await ApiService.updateUserData(
        uid: FirebaseAuth.instance.currentUser!.uid,
        gender: _gender,
      );
    } else {
      notifyListeners();
    }
  }

  //Does os give permission for notifications
  Future<bool> checkNotificationPermission() async {
    PermissionStatus status = await Permission.notification.status;

    if (status.isGranted) {
      return true;
    } else if (status.isDenied) {
      return false;
    } else if (status.isPermanentlyDenied) {
      return false;
    }
    return false;
  }

  Future<void> clearSkipOnSetUp() async {
    _ageRange = RangeValues(18, 30);
    _preferredGender = {};
    _gender = "";
    notifyListeners();
  }

  Future<void> confirmOnSetUp() async {
    changeGender(_gender);
    _savePreferredGender();
    saveAgeRange(_ageRange);
  }
}
