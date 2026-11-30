//"Interested in" is multi-answer, with one exception.
//
//MEN AND WOMEN TOGETHER IS A REAL ANSWER, and not the same as Everyone:
//Everyone also covers people who are neither, and somebody can want men and
//women without that. So the two stay combinable.
//
//EVERYONE STANDS ALONE. Men + Everyone, or all three, says the same thing as
//Everyone in a muddier way, so picking Everyone clears the other two and
//picking either of them clears Everyone.

const kEveryone = 'Everyone';

/// [current] after the user taps [option].
Set<String> toggleInterestedIn(Set<String> current, String option) {
  if (current.contains(option)) {
    return {...current}..remove(option);
  }
  if (option == kEveryone) return {kEveryone};
  return {...current}
    ..remove(kEveryone)
    ..add(option);
}
