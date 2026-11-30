//Men + Women is a real answer (Everyone also covers people who are neither);
//Everyone is never combined with anything.

import 'package:flutter_test/flutter_test.dart';
import 'package:foitifinder/utils/interested_in.dart';

void main() {
  test('men and women can be picked together', () {
    final both = toggleInterestedIn(toggleInterestedIn({}, 'Men'), 'Women');
    expect(both, {'Men', 'Women'});
  });

  test('picking everyone clears men and women', () {
    expect(toggleInterestedIn({'Men', 'Women'}, kEveryone), {kEveryone});
  });

  test('picking men or women clears everyone', () {
    expect(toggleInterestedIn({kEveryone}, 'Men'), {'Men'});
    expect(toggleInterestedIn({kEveryone}, 'Women'), {'Women'});
  });

  test('tapping a picked answer unpicks it', () {
    expect(toggleInterestedIn({'Men', 'Women'}, 'Men'), {'Women'});
    expect(toggleInterestedIn({kEveryone}, kEveryone), <String>{});
  });

  test('the answer passed in is not changed', () {
    final before = {'Men'};
    toggleInterestedIn(before, kEveryone);
    expect(before, {'Men'});
  });
}
