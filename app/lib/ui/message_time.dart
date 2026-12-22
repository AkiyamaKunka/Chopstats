/// How long a message without a button stays on the screen (a SnackBar's
/// duration): Flutter's four seconds for a short one, and for a longer one
/// the time it takes to read, up to twelve seconds.
///
/// Measured at four words a second: adults read about 238 English words a
/// minute (Brysbaert 2019, over 190 studies). A Chinese character counts as
/// a word: that is 240 characters a minute, within the 200 to 260 that
/// studies of Chinese readers report.
library;

/// The time of a short message, SnackBar's own default.
const Duration shortMessageTime = Duration(seconds: 4);

/// The most any message gets: the ones waiting behind it are held up too.
const Duration longestMessageTime = Duration(seconds: 12);

/// A Chinese character, or a word or number with the marks that touch it.
final RegExp _word = RegExp(
    r'\p{Script=Han}|[\p{L}\p{N}][^\s\p{Script=Han}]*',
    unicode: true);

/// The time [message] stays up.
Duration messageTime(String message) {
  final reading =
      Duration(milliseconds: 250 * _word.allMatches(message).length);
  if (reading < shortMessageTime) return shortMessageTime;
  return reading > longestMessageTime ? longestMessageTime : reading;
}
