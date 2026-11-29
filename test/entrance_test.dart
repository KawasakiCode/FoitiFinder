//A page that slides in does not also have its content rise into place.
//
//THE BUG THIS COMES FROM. Entrance fades each block in from 16px below, 80ms
//apart, and it played on every page as it was pushed - on top of the route's
//own sideways slide. On a page of eight blocks the last was still climbing
//after the page had stopped, and two motions at right angles read as the
//content lagging behind its own page: "it slides, and the contents scroll up
//a little, and it feels slow".
//
//WHY BOTH HALVES ARE TESTED. "Never animate" would also pass the first test,
//and would quietly take the entrance away from the places it is for - the
//first screen, and content that appears after a page has arrived. So the
//tests pin where it must NOT play and where it still MUST.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foitifinder/widgets/polish.dart';

//Entrance draws Opacity(Transform.translate(child)). Read from inside the
//Entrance so a route transition's own wrappers can never be picked up instead.
double _opacity(WidgetTester tester) => tester
    .widget<Opacity>(
      find
          .descendant(of: find.byType(Entrance), matching: find.byType(Opacity))
          .first,
    )
    .opacity;

double _rise(WidgetTester tester) => tester
    .widget<Transform>(
      find
          .descendant(
            of: find.byType(Entrance),
            matching: find.byType(Transform),
          )
          .first,
    )
    .transform
    .getTranslation()
    .y;

//A first screen with a button that pushes [page] the ordinary way.
Future<void> _pumpLauncher(WidgetTester tester, Widget page) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: ElevatedButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<void>(builder: (_) => page),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  group('a page sliding in', () {
    testWidgets('arrives with its content already in place', (tester) async {
      await _pumpLauncher(
        tester,
        const Scaffold(body: Entrance(child: Text('content'))),
      );

      await tester.tap(find.text('open'));
      //TWO FRAMES, ON PURPOSE. The first frame of a push builds the new page
      //offstage (for the hero controller) and nothing on it is visible yet;
      //the second is the first frame of the slide anybody sees. The old
      //behaviour had the content at the start of its rise here - transparent
      //and 16px low - while the page was only beginning to move in.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));

      expect(_opacity(tester), 1.0);
      expect(_rise(tester), 0.0);
    });

    testWidgets('still asks shouldPlay, so lazy lists keep count', (
      tester,
    ) async {
      //the lazy lists record "this row has been seen" inside shouldPlay; if
      //it were skipped on arrival, a row would play its entrance later, when
      //scrolled back to, which is the very thing shouldPlay prevents
      var asked = false;
      await _pumpLauncher(
        tester,
        Scaffold(
          body: Entrance(
            shouldPlay: () => asked = true,
            child: const Text('row'),
          ),
        ),
      );

      await tester.tap(find.text('open'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));

      expect(asked, isTrue);
      expect(_opacity(tester), 1.0);
    });
  });

  group('where nothing else is moving, it still plays', () {
    testWidgets('on the first screen of the app', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: Entrance(child: Text('first')))),
      );
      await tester.pump(const Duration(milliseconds: 16));

      expect(_opacity(tester), lessThan(1.0));

      await tester.pumpAndSettle();
      expect(_opacity(tester), 1.0);
    });

    testWidgets('for content that appears after the page has arrived', (
      tester,
    ) async {
      //A LIST THAT FINISHES LOADING, a reveal that crossfades in: built once
      //the slide is over, so easing it in competes with nothing
      final show = ValueNotifier<bool>(false);
      await _pumpLauncher(
        tester,
        Scaffold(
          body: ValueListenableBuilder<bool>(
            valueListenable: show,
            builder: (_, visible, _) => visible
                ? const Entrance(child: Text('loaded'))
                : const SizedBox.shrink(),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      show.value = true;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));

      expect(_opacity(tester), lessThan(1.0));
    });
  });
}
