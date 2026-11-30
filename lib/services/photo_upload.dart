//Uploading a set of gallery photos: all of them, or none.
//
//THE BUG THIS EXISTS FOR, because it is not the one anybody looks for.
//
//Gallery objects were named DateTime.now().millisecondsSinceEpoch, and both
//screens that upload a set upload them CONCURRENTLY (Future.wait). Three
//uploads starting inside the same millisecond therefore built the same object
//path - and putFile to a path that already exists OVERWRITES it. Three photos
//became two objects in Storage.
//
//AND EVERY UPLOAD REPORTED SUCCESS. Nothing threw, nothing returned null,
//nothing was retried: all three writes really did happen, two of them to the
//same place. What broke was the URL. Storage mints a fresh download token on
//every write, so the loser's getDownloadURL() token was void before the row
//was even saved, and that photo answered 403 to everybody - its owner
//included, looking at their own profile.
//
//SO ERROR HANDLING COULD NOT HAVE CAUGHT THIS, however careful. There was no
//error to catch. Which is why this file is built around an invariant instead:
//N files in, N DISTINCT Storage objects out, verified before a single URL is
//sent to the backend. Two of the functions here are pure string work for
//exactly that reason - they are the half that can be tested without Firebase.
//
//ALL OR NOTHING, TOO. The old code dropped a failed upload from the list and
//carried on, which on the Edit Profile side meant handing a SHORTER list to
//the sync endpoint - and sync reconciles to exactly what it is given, so a
//failed upload silently DELETED the photo it was meant to replace. Three
//photos are
//the minimum this app requires of everybody; quietly saving two is not a
//smaller success, it is a broken profile.

import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:foitifinder/services/connectivity.dart';

//NOTHING HERE MAY WAIT FOREVER. Storage retries a failing upload for ten
//minutes by default, and the screens that call this hold a blocking spinner
//for the whole of it - offline, Edit Profile sat locked with no error and no
//way out. Three limits, from cheapest to last resort:
//
//  1. No network at all: refused before anything starts (uploadGallery).
//  2. A connection that keeps failing: Storage gives up after
//     [kUploadRetryLimit] instead of ten minutes.
//  3. A connection that is up but hopeless: each upload is cancelled after
//     [kUploadTimeout], however it is going.
//
//Every one of them ends in a PhotoUploadFailure, so the screens' existing
//"nothing was saved, try again" path handles it, and nothing is deleted.

/// How long Storage keeps retrying a failing upload.
const kUploadRetryLimit = Duration(seconds: 20);

/// The most one photo may take. A 1080px photo is a few hundred KB, so this
/// only trips on a connection that is not really there.
const kUploadTimeout = Duration(seconds: 90);

//how many uploads this process has started, ever
int _uploadsThisRun = 0;

/// A gallery object name that cannot collide with another upload from this
/// process, however close together the two uploads start.
///
/// MICROSECONDS **AND** A COUNTER. The timestamp is what keeps names unique
/// between runs of the app; the counter is what keeps them unique within one,
/// and it is the half that was missing. Concurrent uploads read the clock at
/// the same instant - and a clock with millisecond resolution does not even
/// advance between them - so the timestamp alone was never a unique name, it
/// just looked like one in manual testing where photos are picked seconds
/// apart.
String nextGalleryObjectName() {
  final stamp = DateTime.now().microsecondsSinceEpoch;
  return '$stamp-${_uploadsThisRun++}';
}

/// Where one of [uid]'s gallery photos lives in Storage.
///
/// The uid in the path is load-bearing beyond tidiness: the backend reads it
/// back out of the download URL to refuse a photo URL belonging to somebody
/// else (see backend/photo_urls.py).
String galleryObjectPath(String uid, String objectName) =>
    'users/$uid/gallery/$objectName.jpg';

/// The Storage object a download URL points at, or null if it is not one.
///
/// getDownloadURL() returns
///
///   `https://firebasestorage.googleapis.com/v0/b/BUCKET/o/PATH?alt=media&token=TOKEN`
///
/// and THE TOKEN IS DELIBERATELY NOT PART OF WHAT THIS RETURNS. That is the
/// entire point: two URLs for the same overwritten object differ only by
/// token, so comparing whole URLs would call them different and miss the one
/// thing worth detecting.
String? storageObjectPath(String url) {
  const marker = '/o/';
  final start = url.indexOf(marker);
  if (start < 0) return null;
  final rest = url.substring(start + marker.length);
  final query = rest.indexOf('?');
  final path = query < 0 ? rest : rest.substring(0, query);
  return path.isEmpty ? null : path;
}

/// Whether every URL points at a *different* Storage object.
///
/// A URL this cannot parse is not treated as evidence of a collision - it is
/// compared whole instead. Anything that is not a download URL is refused by
/// the backend regardless (photo_urls.is_ours), and guessing here would turn
/// a rejection into a confusing upload failure.
bool allDistinctObjects(Iterable<String> urls) {
  final seen = <String>{};
  for (final url in urls) {
    if (!seen.add(storageObjectPath(url) ?? url)) return false;
  }
  return true;
}

/// Upload one file into [uid]'s gallery and return its download URL.
///
/// Returns null rather than throwing: one file's network error is counted and
/// reported by [uploadGallery], which is the only place that knows whether
/// the set as a whole survived.
///
/// THIS USED TO LIVE IN ApiService, which was the wrong house - it is the one
/// "upload" in the app that never speaks to our backend.
Future<String?> uploadOneToStorage(File imageFile, String uid) async {
  try {
    final ref = FirebaseStorage.instance.ref().child(
      galleryObjectPath(uid, nextGalleryObjectName()),
    );

    final task = ref.putFile(imageFile);
    final TaskSnapshot snapshot = await task.timeout(
      kUploadTimeout,
      onTimeout: () async {
        //cancelled, not abandoned: otherwise it carries on in the background
        //and may still create a file nobody will ever point at
        await task.cancel();
        throw TimeoutException('photo upload', kUploadTimeout);
      },
    );

    //ASKED OF THE SNAPSHOT'S OWN REF, immediately after the write that
    //produced it, so the token is the one the object has right now. This is
    //the line the old bug passed straight through: the URL was genuinely
    //valid when it was read and void moments later, because a concurrent
    //upload overwrote the object behind it. Unique names are what prevent
    //that - nothing here could have detected it.
    return await snapshot.ref.getDownloadURL();
  } catch (e) {
    return null;
  }
}

/// Why a set of photos could not be saved.
enum PhotoUploadError {
  /// the phone had no network when the save started, so nothing was tried
  offline,

  /// at least one file never reached Storage
  someFailed,

  /// two uploads landed on the same object, so at least one URL is already
  /// dead. Should be unreachable now that names carry a counter; it is kept
  /// because the symptom when it happened was a photo that 403s days later,
  /// and failing the save is a far cheaper way to find out.
  collided,
}

class PhotoUploadFailure implements Exception {
  const PhotoUploadFailure(
    this.reason, {
    required this.arrived,
    required this.total,
  });

  final PhotoUploadError reason;

  /// how many of [total] made it, for a message that says something
  final int arrived;
  final int total;

  @override
  String toString() =>
      'PhotoUploadFailure(${reason.name}: $arrived of $total arrived)';
}

/// Upload [files] and return their download URLs, in the same order.
///
/// Throws [PhotoUploadFailure] unless every file arrived at an object of its
/// own. Never returns a partial list: the caller's next step is /photos/sync,
/// which reconciles the user's photos to exactly the list it is handed, so a
/// short list there is a deletion rather than a smaller save.
Future<List<String>> uploadGallery({
  required List<File> files,
  required String uid,
}) async {
  if (files.isEmpty) return const [];

  //no network, no attempt - see the note at the top
  if (isOffline(await Connectivity().checkConnectivity())) {
    throw PhotoUploadFailure(
      PhotoUploadError.offline,
      arrived: 0,
      total: files.length,
    );
  }

  //set here rather than once at startup so the limit lives with the uploads
  //it is about; setting it again is free
  FirebaseStorage.instance.setMaxUploadRetryTime(kUploadRetryLimit);

  //CONCURRENT ON PURPOSE - three photos one after another is three times the
  //wait on a phone connection. The collision this used to cause was never an
  //argument against the concurrency, only against the naming.
  final results = await Future.wait(
    files.map((file) => uploadOneToStorage(file, uid)),
  );

  return requireCompleteBatch(results);
}

/// The URLs from a finished batch of uploads, or a [PhotoUploadFailure]
/// saying why there is no usable set.
///
/// SEPARATE FROM THE UPLOAD ITSELF so it can be tested without Firebase,
/// which matters more here than it usually would: the bug this guards against
/// raised no error anywhere, and comparing the results against each other is
/// the only thing that could ever have caught it. A function that cannot be
/// run in a test is a function that gets this wrong again.
List<String> requireCompleteBatch(List<String?> results) {
  final urls = results.whereType<String>().toList();

  if (urls.length != results.length) {
    throw PhotoUploadFailure(
      PhotoUploadError.someFailed,
      arrived: urls.length,
      total: results.length,
    );
  }

  if (!allDistinctObjects(urls)) {
    //EVERY UPLOAD "SUCCEEDED" AND THE SET IS STILL BROKEN. Two URLs for one
    //object means one of them is already void, so saving these rows would
    //produce the original bug: a photo that answers 403 to its own owner.
    throw PhotoUploadFailure(
      PhotoUploadError.collided,
      arrived: urls.length,
      total: results.length,
    );
  }

  return urls;
}
