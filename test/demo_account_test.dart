//The app learns it is the shared demo login from the server's is_demo, and
//the delete page relies on that to explain the refusal. A real account must
//never read as a demo one, including from a profile cached before the field
//existed.

import 'package:flutter_test/flutter_test.dart';
import 'package:foitifinder/models/user_model.dart';

void main() {
  final base = <String, dynamic>{
    'firebase_uid': 'uid',
    'name': 'Maria',
    'has_finished_set_up': true,
    'has_photos': true,
  };

  test('the server saying demo is read', () {
    expect(UserModel.fromJson({...base, 'is_demo': true}).isDemo, isTrue);
  });

  test('a profile without the field is a real account', () {
    expect(UserModel.fromJson(base).isDemo, isFalse);
  });

  test('the cached copy keeps it', () {
    final user = UserModel.fromJson({...base, 'is_demo': true});
    expect(UserModel.fromJson(user.toMap()).isDemo, isTrue);
  });
}
