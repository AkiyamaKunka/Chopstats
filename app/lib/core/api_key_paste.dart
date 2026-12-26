/// An API key out of what the user copied, and whose key it is.
///
/// A key is copied from a web page, a note or a line of code, and comes with
/// what stood around it: spaces, quotes, a line break, `Bearer `,
/// `OPENAI_API_KEY=`. A service refuses it like that, with the same answer
/// as for a wrong key.
library;

/// The shortest text taken for a key.
const int apiKeyMinLength = 20;

/// The shortest keys the services make have this many characters.
const int _shortestWhole = 35;

/// More than this is a page, not a key with something around it.
const int _longestPaste = 5000;

/// Characters that show nothing and come along with a copy from a web page.
final _invisible =
    RegExp('[\u00AD\u200B-\u200F\u202A-\u202E\u2060-\u2064\uFEFF]');

final _space = RegExp(r'\s+');
final _spaceInLine = RegExp(r'[^\S\r\n]');

/// `OPENAI_API_KEY=`, `x-goog-api-key:` before a text long enough for a key.
final _name = RegExp(r'^[^\s=:：]{1,40}[=:：]+(?=.{20})');

/// What can stand around a key and is in none.
final _around = RegExp(r'^[^A-Za-z0-9]+|[^A-Za-z0-9_-]+$');

final _keyCharacters = RegExp(r'^[A-Za-z0-9._-]+$');

/// `.jpeg`, `.com`: the end of a file's or a site's name.
final _nameEnding = RegExp(r'\.[A-Za-z0-9]{1,8}$');
final _letter = RegExp('[A-Za-z]');
final _digit = RegExp('[0-9]');

/// How the keys of the services begin, where they have a beginning.
final _knownStart = RegExp(r'^(?:sk-|xai-|ark-|AIza|AQ\.)');

/// Words without spaces before a key: `我的Key是AIza…`.
final _wordsBefore =
    RegExp(r'^.*[^\x00-\x7F](?=(?:sk-|xai-|ark-|AIza|AQ\.))');

/// The key in [text], as the clipboard has it; null when nothing in it can
/// be one, or when two things can.
String? apiKeyFromPaste(String? text) {
  if (text == null || text.length > _longestPaste) return null;
  final clean = text.replaceAll(_invisible, '').trim();
  final words = [
    for (final word in clean.split(_space))
      word
          .replaceFirst(_wordsBefore, '')
          .replaceFirst(_name, '')
          .replaceAll(_around, ''),
  ]..removeWhere((word) => word.isEmpty);
  if (words.isEmpty) return null;
  // One key that was broken into lines, or a key with something else in the
  // lines under it: a password, a date, a project's id. That must not go out
  // as a part of the key, so lines are joined only when the first is too
  // short for a whole key. Of a longer one only a Google key's length says
  // that nothing is missing.
  if (words.length > 1 &&
      _knownStart.hasMatch(words.first) &&
      !clean.contains(_spaceInLine) &&
      words.skip(1).every((word) =>
          word.length >= 8 &&
          _digit.hasMatch(word) &&
          _keyCharacters.hasMatch(word) &&
          !_knownStart.hasMatch(word))) {
    final first = words.first;
    if (first.length >= _shortestWhole) {
      return first.startsWith('AIza') && first.length == 39 ? first : null;
    }
    final whole = words.join();
    if (_canBeKey(whole)) return whole;
  }
  final known = {
    for (final word in words)
      if (_knownStart.hasMatch(word) && _canBeKey(word)) word,
  };
  if (known.length == 1) return known.single;
  // Without a beginning to know it by, only on its own or behind its name:
  // a file name in a sentence is no key.
  if (known.isNotEmpty || words.length > 3) return null;
  final any = {
    for (final word in words)
      if (_canBeKey(word)) word,
  };
  return any.length == 1 ? any.single : null;
}

/// Long enough, in the characters keys are made of, and no plain word or
/// number: a digit beside the letters, unless it begins as a key does.
bool _canBeKey(String word) =>
    word.length >= apiKeyMinLength &&
    _keyCharacters.hasMatch(word) &&
    !_nameEnding.hasMatch(word) &&
    _letter.hasMatch(word) &&
    (_digit.hasMatch(word) || _knownStart.hasMatch(word));

/// The provider id (AiProvider name) of the one service whose keys begin as
/// [key] does; null when others' keys can too (DeepSeek, Qwen and older
/// OpenAI keys all begin with `sk-`), or when [key] is too short to say.
String? apiKeyOwner(String key) {
  if (key.length < apiKeyMinLength) return null;
  for (final MapEntry(key: start, value: provider) in _owners.entries) {
    if (key.startsWith(start)) return provider;
  }
  return null;
}

/// Whether [key] is plainly not one of [provider]'s: another service's
/// ([apiKeyOwner]), or one with a beginning that [provider]'s keys, which all
/// begin alike, never have.
bool isKeyOfAnother(String key, String provider) {
  if (key.length < apiKeyMinLength) return false;
  final owner = apiKeyOwner(key);
  if (owner != null) return owner != provider;
  return _ownStartOnly.contains(provider) && _knownStart.hasMatch(key);
}

/// The services whose keys all begin as [_owners] says. OpenAI's older ones
/// do not.
const _ownStartOnly = {'gemini', 'anthropic', 'openrouter', 'xai'};

const Map<String, String> _owners = {
  'AIza': 'gemini',
  'AQ.': 'gemini',
  'sk-ant-': 'anthropic',
  'sk-or-': 'openrouter',
  'sk-proj-': 'openai',
  'xai-': 'xai',
};
