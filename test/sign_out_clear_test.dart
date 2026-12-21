//resetStackTo clears the signed-out account only once the pages it replaced
//have left the tree.
//
//THE BUG THIS COMES FROM. The account was cleared one frame after the push,
//while the old pages were still mounted under the fading-in login page - a
//removed route stays alive until the route above it finishes its transition.
//They rebuilt with no user, and the Profile tab's `currentUser!` threw on
//every logout. Nobody saw it, because it happened under the fade; Sentry did.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foitifinder/wrappers/sign_out_reset.dart';
import 'package:provider/provider.dart';

class _Account extends ChangeNotifier {
  String? name = 'Nikos';

  void clear() {
    name = null;
    notifyListeners();
  }
}

//reads the account the way the Profile tab does: assuming there is one
class _NeedsAnAccount extends StatelessWidget {
  const _NeedsAnAccount();

  @override
  Widget build(BuildContext context) =>
      Text('hello ${context.watch<_Account>().name!}');
}

void main() {
  late _Account account;
  late GlobalKey<NavigatorState> navigatorKey;

  Future<void> pumpSignedIn(WidgetTester tester) async {
    account = _Account();
    navigatorKey = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: account,
        child: MaterialApp(
          navigatorKey: navigatorKey,
          home: const _NeedsAnAccount(),
        ),
      ),
    );
    //a page pushed on top, as Edit Profile or a match would be
    navigatorKey.currentState!.push(
      MaterialPageRoute<void>(builder: (_) => const _NeedsAnAccount()),
    );
    await tester.pumpAndSettle();
  }

  void signOut() => resetStackTo(
        navigatorKey.currentState!,
        (_) => const Text('login'),
        account.clear,
      );

  testWidgets('the old pages never rebuild without an account', (
    tester,
  ) async {
    await pumpSignedIn(tester);

    signOut();
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('login'), findsOneWidget);
    expect(find.byType(_NeedsAnAccount), findsNothing);
  });

  testWidgets('the account is still there during the fade', (tester) async {
    await pumpSignedIn(tester);

    signOut();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    //the old pages are still on screen under the fade, so they still need it
    expect(account.name, 'Nikos');
    expect(find.byType(_NeedsAnAccount), findsWidgets);
  });

  testWidgets('the account is cleared once the fade is over', (tester) async {
    await pumpSignedIn(tester);

    signOut();
    await tester.pumpAndSettle();

    //the next login must not start with this account
    expect(account.name, isNull);
  });
}
