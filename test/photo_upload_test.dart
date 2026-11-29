//Three photos uploaded, two objects in Storage, one photo answering 403.
//
//WHAT HAPPENED. Gallery objects were named
//DateTime.now().millisecondsSinceEpoch, and both screens that upload a set do
//it concurrently with Future.wait. Three uploads starting inside the same
//millisecond built the SAME object path, and putFile to an existing path
//overwrites it - so three files became two objects.
//
//WHY NOTHING NOTICED. Every upload genuinely succeeded. Nothing threw,
//nothing returned null, no request failed, and three distinct-looking URLs
//came back and were saved. The damage was in the token: Storage mints a new
//download token on every write, so the overwritten photo's URL was void
//before its row was even saved, and that photo returned 403 to everybody
//including its owner.
//
//WHICH IS WHY THESE ARE THE TESTS. "Handle the error better" would have
//changed nothing - there was no error. The only two things that could have
//caught it are a name that cannot collide, and a check that N files produced
//N DISTINCT objects. Both are pure functions, deliberately, so both can be
//run here without Firebase.
//
//THE FIRST TEST IS THE REGRESSION GUARD: it fails against the old
//millisecondsSinceEpoch implementation, which is the whole point of writing
//it down.

import 'package:flutter_test/flutter_test.dart';
import 'package:foitifinder/services/photo_upload.dart';

//A download URL shaped exactly like getDownloadURL() returns, so that the
//parsing below is tested against the real thing and not a convenient one.
String downloadUrl({required String object, required String token}) =>
    'https://firebasestorage.googleapis.com/v0/b/foitifinder.firebasestorage.app'
    '/o/${Uri.encodeComponent(object)}?alt=media&token=$token';

void main() {
  group('an object name cannot collide with a concurrent upload', () {
    test('a thousand names in a tight loop are all different', () {
      //THE ACTUAL BUG, REDUCED. Three uploads read the clock at the same
      //instant; a millisecond clock does not advance between them, so the
      //"unique" name was the same name. A loop is the honest version of that
      //race - no timing luck involved, and it fails outright on the old code.
      final names = {for (var i = 0; i < 1000; i++) nextGalleryObjectName()};
      expect(names, hasLength(1000));
    });

    test('and so are two taken back to back', () {
      expect(nextGalleryObjectName(), isNot(nextGalleryObjectName()));
    });

    test('the path carries the uid, which the backend reads back', () {
      //backend/photo_urls.py refuses a URL whose path belongs to another
      //user, so this is not cosmetic: get it wrong and every upload is
      //rejected as somebody else's photo.
      final path = galleryObjectPath('uid-me', 'name');
      expect(path, 'users/uid-me/gallery/name.jpg');
    });
  });

  group('two URLs for the same object are recognised as one object', () {
    test('the token is not part of the identity', () {
      //THE HEART OF IT. After an overwrite the two URLs differ ONLY by token,
      //so anything comparing whole URLs calls them different and the
      //collision passes straight through.
      final first = downloadUrl(
        object: 'users/uid-me/gallery/1700000000000.jpg',
        token: 'token-one',
      );
      final second = downloadUrl(
        object: 'users/uid-me/gallery/1700000000000.jpg',
        token: 'token-two',
      );

      expect(first, isNot(second), reason: 'the URLs really are different');
      expect(storageObjectPath(first), storageObjectPath(second));
      expect(allDistinctObjects([first, second]), isFalse);
    });

    test('different objects stay different', () {
      expect(
        allDistinctObjects([
          downloadUrl(object: 'users/uid-me/gallery/a.jpg', token: 't1'),
          downloadUrl(object: 'users/uid-me/gallery/b.jpg', token: 't2'),
          downloadUrl(object: 'users/uid-me/gallery/c.jpg', token: 't3'),
        ]),
        isTrue,
      );
    });

    test('something that is not a download URL is compared whole', () {
      //not evidence of a collision: the backend refuses anything that is not
      //a Storage download URL anyway, and guessing here would turn a clean
      //rejection into a confusing upload failure
      expect(storageObjectPath('https://example.com/photo.jpg'), isNull);
      expect(
        allDistinctObjects(['https://example.com/a', 'https://example.com/b']),
        isTrue,
      );
      expect(
        allDistinctObjects(['https://example.com/a', 'https://example.com/a']),
        isFalse,
      );
    });
  });

  group('a batch is all of the photos or none of them', () {
    final good = [
      downloadUrl(object: 'users/uid-me/gallery/a.jpg', token: 't1'),
      downloadUrl(object: 'users/uid-me/gallery/b.jpg', token: 't2'),
      downloadUrl(object: 'users/uid-me/gallery/c.jpg', token: 't3'),
    ];

    test('three good uploads come back in order', () {
      expect(requireCompleteBatch(good), good);
    });

    test('one failure fails the batch', () {
      //IT USED TO DROP THE NULL AND CARRY ON. On the Edit Profile side that
      //handed a SHORTER list to /photos/sync, which reconciles to exactly
      //what it is given - so a failed upload did not save a smaller set, it
      //DELETED the photo it was replacing. On setup it let somebody through
      //with two photos when three are required of everybody.
      expect(
        () => requireCompleteBatch([good[0], null, good[2]]),
        throwsA(
          isA<PhotoUploadFailure>()
              .having((f) => f.reason, 'reason', PhotoUploadError.someFailed)
              .having((f) => f.arrived, 'arrived', 2)
              .having((f) => f.total, 'total', 3),
        ),
      );
    });

    test('and so does a collision, though nothing failed', () {
      //THE ORIGINAL BUG, CAUGHT. Three URLs, no nulls, nothing threw - and
      //two of them name one object, so one is already dead. Refusing the
      //whole save is far cheaper than a photo that 403s days later.
      final collided = [
        good[0],
        downloadUrl(object: 'users/uid-me/gallery/a.jpg', token: 'newer'),
        good[2],
      ];

      expect(
        () => requireCompleteBatch(collided),
        throwsA(
          isA<PhotoUploadFailure>().having(
            (f) => f.reason,
            'reason',
            PhotoUploadError.collided,
          ),
        ),
      );
    });

    test('nothing to upload is not a failure', () {
      //Edit Profile reorders photos without picking new ones, which is a save
      //with an empty upload batch and nothing wrong with it
      expect(requireCompleteBatch([]), isEmpty);
    });

    test('the failure says how many arrived', () {
      //so the message can be about photos rather than "an error occurred",
      //on the one screen a user cannot get past until it works
      try {
        requireCompleteBatch([null, null, good[2]]);
        fail('expected a PhotoUploadFailure');
      } on PhotoUploadFailure catch (failure) {
        expect(failure.arrived, 1);
        expect(failure.total, 3);
        expect(failure.toString(), contains('1 of 3'));
      }
    });
  });
}
