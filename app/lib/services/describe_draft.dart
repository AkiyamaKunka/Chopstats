/// The words typed in Describe a meal and not sent yet, kept while the
/// user is in another app. (Once they are sent, ui/described_meals.dart
/// keeps them until their meal is logged.)
///
/// A phone short of memory closes the app the user has left, to read a
/// menu, say. Its card among the recent apps still showed the words, and
/// Describe came up empty.
///
/// One small document in [LocalNoBackupStore]: it is in no phone backup
/// and no move to a new phone, and no export reads that folder. It is put
/// back for a day ([keptFor]), and not once the user has logged another
/// meal, which most likely is this one, logged another way. A photo the app
/// logs on its own meanwhile (Watch Camera Roll) says nothing about them,
/// nor does the meal of an earlier description that was still in line.
library;

import 'local_store.dart';

class DescribeDraft {
  /// [meals] says how many meals the user has logged
  /// (MealsDao.mealsLoggedByUser); null when that says nothing of these
  /// words now.
  DescribeDraft(this._store,
      {required this._meals, this._clock = DateTime.now});

  final LocalNoBackupStore _store;
  final Future<int?> Function() _meals;
  final DateTime Function() _clock;

  /// The document: `{text, at: <UTC time>, meals: <how many there were>}`,
  /// and `day` and `time`, the day ('YYYY-MM-DD') and the clock ('07:15 PM')
  /// the words are for.
  static const document = 'describe_draft';
  static const documentVersion = 1;

  /// How long the words are kept.
  static const keptFor = Duration(days: 1);

  Future<void> _tail = Future<void>.value();

  /// One after another: a delete asked while the words are still being
  /// written comes after them.
  Future<T> _inTurn<T>(Future<T> Function() op) {
    final done = _tail.then((_) => op());
    _tail = done.then((_) {}, onError: (Object _) {});
    return done;
  }

  /// The kept words; null when there are none to put back. Words that are
  /// not put back any more are deleted. Never throws.
  Future<String?> read() async => (await words())?.text;

  /// [read], with the day and the clock the words are for: a meal of last
  /// night is no meal of this morning's. Null for words kept without them.
  Future<({String text, String? day, String? time})?> words() =>
      _inTurn(_read);

  /// Keeps [text], for a meal of [day] ('YYYY-MM-DD') at [time]; nothing but
  /// spaces deletes what was kept. Never throws.
  Future<void> keep(String text, {String? day, String? time}) =>
      _inTurn(() => _keep(text, day, time));

  /// Never throws.
  Future<void> delete() => _inTurn(() => _store.delete(document));

  Future<({String text, String? day, String? time})?> _read() async {
    final kept = await _store.read(document, version: documentVersion);
    if (kept.isEmpty) return null;
    final text = kept['text'];
    final before = kept['meals'];
    if (text is String &&
        pruneByTtl([kept], 'at', keptFor, now: _clock()).isNotEmpty) {
      final now = await _count();
      if (before is! int || now == null || now <= before) {
        final day = kept['day'], time = kept['time'];
        return (
          text: text,
          day: day is String ? day : null,
          time: time is String ? time : null,
        );
      }
    }
    await _store.delete(document);
    return null;
  }

  Future<void> _keep(String text, String? day, String? time) async {
    if (text.trim().isEmpty) {
      await _store.delete(document);
      return;
    }
    await _store.write(document, {
      'text': text,
      'at': _clock().toUtc().toIso8601String(),
      'meals': await _count(),
      'day': ?day,
      'time': ?time,
    }, version: documentVersion);
  }

  Future<int?> _count() async {
    try {
      return await _meals();
    } catch (_) {
      return null;
    }
  }
}
