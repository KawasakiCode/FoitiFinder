//What an editor page does with its Next button while it is one step of a chain
//through the profile questions.
//
//WHY THE PAGE HANDS ITS ANSWER OVER INSTEAD OF POPPING WITH IT. The first
//version of the chain popped each editor and then pushed the next one, and
//that cannot be made to look right: between the pop and the push sits the
//save for the answer just given - a PATCH to the backend - and for the whole
//of that round trip the list of questions is on screen. It looked like
//"back to the list, then forward again", and a test that chose nothing (so
//saved nothing) passed while every real use bounced.
//
//So in a chain the page never pops forward. It gives its answer to [next],
//and the chain REPLACES the page with the following question
//(Navigator.pushReplacement): Traits slides in on top of Hobbies, the list
//underneath never shows, and the save runs alongside rather than in front of
//the navigation.
//
//BACK IS UNCHANGED, which is how somebody leaves without being told how: the
//back arrow and the system back still pop the page with its answer, the chain
//saves that answer, and the person is on the list they started from.

import 'package:flutter/widgets.dart';

class ProfileFieldChain {
  const ProfileFieldChain({required this.next});

  /// Called by the page's primary button INSTEAD of Navigator.pop.
  ///
  /// [result] is exactly what the page would otherwise have popped with -
  /// the chain saves it and moves on. [pageContext] is the page's own
  /// context, which is what the replacement has to be pushed from.
  final void Function(BuildContext pageContext, Object? result) next;
}

/// What a chain does after its last question - in setup, carry on to the
/// date preferences rather than strand somebody on the list with a Continue
/// button they have to scroll down to find.
typedef ProfileFieldChainFinished = void Function(BuildContext pageContext);
