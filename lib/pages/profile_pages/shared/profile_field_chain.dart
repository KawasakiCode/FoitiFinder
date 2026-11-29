//Carrying "and now the next question" back out of an editor page.
//
//WHY A MUTABLE TOKEN AND NOT A RETURN VALUE. Every one of these editors SAVES
//ON THE WAY OUT: the bottom button and the back arrow both pop the same
//result, the back arrow through a PopScope that fills it in. There is no
//cancel, which is good for an optional question nobody should have to
//confirm - and it means the popped value cannot say WHICH way out was taken.
//
//The chain has to know the difference. Next means "now show me traits"; Back
//means "I am done, give me the list again". So the page is handed something
//to mark on its way through instead of being asked to say so in its result,
//which would mean changing the result type of seven pages and every caller
//that reads one.
//
//SET IN EXACTLY ONE PLACE - the page's own primary button. Every other way
//out leaves it false, which is what makes Back a reliable exit from a chain
//without anybody having to be told that it is.
class ProfileFieldChain {
  /// True once the page's primary button has been pressed.
  bool advance = false;
}
