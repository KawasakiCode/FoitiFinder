//Every question that offers a list of answers takes ONE of them.
//
//THE BUG THIS COMES FROM. The four date preferences - their alcohol, their
//smoking, what they are looking for, kids - were multi-select, so somebody
//could want a partner looking for "something casual" AND "something serious".
//Drawn with the app's round checkboxes, which are made to match the radio
//buttons, it looked like a radio list that had stopped being exclusive.
//
//Pinned as a rule across every question rather than four separate checks, so
//a question added later starts single-answer or fails here on purpose.

import 'package:flutter_test/flutter_test.dart';
import 'package:foitifinder/constants/profile_options.dart';
import 'package:foitifinder/models/user_model.dart';

void main() {
  test('every profile question takes one answer', () {
    for (final choice in kProfileChoices) {
      expect(choice.mode, ChoiceMode.single, reason: choice.key);
    }
  });

  test('and so does every date preference', () {
    for (final choice in kDatePreferenceChoices) {
      expect(choice.mode, ChoiceMode.single, reason: choice.key);
    }
  });

  test(
    'a preference saved with two answers by an older build reads as one',
    () {
      //THE DATA OUTLIVES THE RULE. A profile cached, or a row written, while
      //these were multi-select can still hold two answers. Showing both would
      //put two contradicting answers on the screen; the first one is kept, the
      //same way religion and political view were handled when they changed.
      final json =
          UserModel(
              uid: 'uid-me',
              name: 'Me',
              hasFinishedSetUp: true,
              hasPhotos: true,
            ).toMap()
            ..['preferred_dating_intention'] = [
              'Something casual',
              'Something serious',
            ];

      expect(UserModel.fromJson(json).choice('preferred_dating_intention'), [
        'Something casual',
      ]);
    },
  );
}
