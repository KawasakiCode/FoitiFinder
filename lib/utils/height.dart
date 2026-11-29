//What counts as a height somebody can type.
//
//ITS OWN FILE because two screens ask for it - Account Settings and the first
//setup page - and the bounds have to be the same in both: a height accepted at
//signup and refused when edited later is a bug report waiting to happen.
//
//Height is a plain number box instead of a slider, precisely so people outside
//a slider's range (Breeze's is 130-220) can still enter their real height.
//These bounds only exist to catch typos like 1800.
const int kMinHeightCm = 50;
const int kMaxHeightCm = 275;

//Centimetres when the input is a whole number inside the allowed range,
//otherwise null.
int? validHeightCm(String input) {
  final value = int.tryParse(input.trim());
  if (value == null || value < kMinHeightCm || value > kMaxHeightCm) {
    return null;
  }
  return value;
}
