/// The meals described in words (ui/screens/add_flow.dart AddTextScreen),
/// estimated and logged while the user goes on with something else.
///
/// The app has one such line (ui/di.dart). The page puts a description in it
/// and closes. The AI is asked about one after another, and what it answers
/// is logged at once: the meal then stands in the day's list, where it can be
/// changed like any other. Until then the description has a row of its own on
/// Today and on the page of its day (widgets/described_meals_rows.dart). It
/// is no meal yet: it is in no table, no total and no export.
///
/// Nothing the user typed is lost. A description leaves the line when its
/// meal is logged or when the user removes it; one that the AI could not be
/// asked about, or gave no usable answer to, stays with the reason until they
/// try again. What is in line is also kept on the phone ([document]), so one
/// that closes the app over it goes on at the next start.
///
/// The AI consent is the page's and the row's question, asked before they put
/// a description in line or send it again (ui/ai_consent.dart
/// ensureAiConsent); the line reads the answer once more before each send.
library;

import 'dart:async' show Completer, Timer, unawaited;
import 'dart:math' show min;

import 'package:flutter/widgets.dart';

import '../core/coerce.dart' show formatClock, isoDate, parseClock, safeNumber;
import '../core/contracts.dart';
import '../core/mainland_edition.dart';
import '../core/meal_when.dart' show mealTimes;
import '../core/restaurant_assist_logic.dart' show dropAssistClaims;
import '../services/local_store.dart';
import '../services/photo/background_time.dart' show appEngineInForeground;
import 'ai_consent.dart' show aiConsentNeeded;
import 'coach_strings.dart' show localizationsFor;
import 'format.dart'
    show
        displayClock,
        displayTotalCalories,
        formatKcal,
        mealDescription,
        phoneUses24HourClock;
import 'l10n.dart' show AppLocalizations;
import 'lighter_model.dart' show lighterModelFor;
import 'meal_edit_logic.dart'
    show MealDraft, MealItemDraft, isRealIsoDate, maxDescriptionChars;
import 'outcome_text.dart' show dayTimeLabel, savedLine, savedOnDay;
import 'refresh_signal.dart' show signalMealsChanged;
import 'services.dart' show SettingsStore;
import 'write_failure_text.dart';

enum DescribedState {
  /// In line, or on its way to the AI.
  estimating,

  /// It waits for the user, with the reason ([DescribedMeals.reasonOf]).
  failed,

  /// Its meals are in the log. It leaves the line by itself.
  logged,
}

/// One description in the line.
class DescribedMeal {
  DescribedMeal._(this._text,
      {required this._day,
      required this._time,
      required this.at,
      ({String day, String time})? own})
      : own = own ?? (day: _day, time: _time);

  /// As the user typed it.
  String get text => _text;
  String _text;

  /// Typed over [text] in Edit text and not sent yet ([DescribedMeals.keepEdit]),
  /// with the day and the clock the page showed.
  ({String text, String day, String time, String at})? _typed;

  /// The day ('YYYY-MM-DD') and the clock its meal is logged with. Other
  /// words can name another day ([DescribedMeals.replace]).
  String get day => _day;
  String _day;
  String get time => _time;
  String _time;

  /// The day and the clock of the page its words were typed on. [day] and
  /// [time] can be those the words name; other words go back to these.
  final ({String day, String time}) own;

  /// The days it had before: its meal may be in the log there already
  /// ([_maybeLogged]).
  final Set<String> _daysBefore = {};

  /// When it was submitted: the timestamp of its meal, which tells it from
  /// every other one, also after the phone has closed the app.
  final String at;

  /// When its words were typed: later than [at] once they were changed. No
  /// meal of that day is later ([mealTimes]).
  DateTime get typedAt => DateTime.parse(_typedAt ?? at);
  String? _typedAt;

  DescribedState get state => _state;
  DescribedState _state = DescribedState.estimating;

  /// The meals it became, once it is [DescribedState.logged]: more than one
  /// when the words described several.
  List<Meal> get meals => _meals;
  List<Meal> _meals = const [];

  String? _reason;
  String? _language;

  /// It was last sent in the mainland edition. The reason of any other
  /// failure can name an AI service, a VPN or a server that one does not
  /// offer.
  bool _mainland = false;

  /// It failed for the daily limit, which is worded when it is shown.
  bool _paused = false;

  /// What helps with it, while it is [DescribedState.failed].
  DescribeHelp get help => _help;
  DescribeHelp _help = DescribeHelp.again;

  /// A message says that it failed: its row, on the page but out of view,
  /// does not say it to a screen reader as well, until the user goes to it.
  bool get saidElsewhere => _saidElsewhere;
  bool _saidElsewhere = false;

  /// How often it was sent since the user last asked for it.
  int _sends = 0;

  /// These words have left the phone, at any time.
  bool _sent = false;

  /// The last send failed in a way that may pass. The next one waits for
  /// [_pause], and for the app to be in front.
  bool _again = false;
  Timer? _pause;

  /// The request on its way. Taken out of the line and put back, it is not
  /// sent a second time.
  Future<List<Map<String, dynamic>>?>? _asked;

  /// Completes when it is taken out of the line.
  Completer<List<Map<String, dynamic>>?>? _taken;

  /// What the AI answered, until it is logged: a log that could not be
  /// written, or an Undo, needs no second request.
  List<Map<String, dynamic>>? _answer;

  /// Being written, which cannot be called off.
  bool _saving = false;

  /// Its meals may be in the log already: the phone closed the app, or the
  /// write failed, as they were written.
  bool _maybeLogged = false;

  /// Where it stood in the line, for Undo.
  int _place = 0;

  /// The rows that show it, and how long a logged one is still shown.
  final Set<bool Function()> _rows = {};
  Timer? _shown;

  /// The timestamp of its meal number [i]: meals are told apart by it.
  String _stamp(int i) => i == 0
      ? at
      : DateTime.parse(at).add(Duration(milliseconds: i)).toIso8601String();

  void _stopTimers() {
    _pause?.cancel();
    _shown?.cancel();
    _pause = _shown = null;
  }

  void _moveTo(String day, String time) {
    if (day != _day) _daysBefore.add(_day);
    _day = day;
    _time = time;
    _daysBefore.remove(day);
  }

  Map<String, Object?> _toJson() => {
        'text': _typed?.text ?? _text,
        'day': _typed?.day ?? day,
        'time': _typed?.time ?? time,
        'at': at,
        'typedAt': ?(_typed?.at ?? _typedAt),
        if (own != (day: _typed?.day ?? day, time: _typed?.time ?? time))
          'own': {'day': own.day, 'time': own.time},
        if ({..._daysBefore, day}..remove(_typed?.day ?? day)
            case final before when before.isNotEmpty)
          'before': [...before],
        if (_state == DescribedState.failed) 'failed': true,
        // Of the words that were sent, not of those typed since.
        if (_typed == null) ...{
          'sends': _sends,
          if (_sent) 'sent': true,
          if (_state == DescribedState.failed) ...{
            'reason': ?_reason,
            'language': ?_language,
            if (_mainland) 'mainland': true,
            if (_paused) 'paused': true,
            if (_help != DescribeHelp.again) 'help': _help.name,
          },
        },
      };

  /// Null for anything that is not one.
  static DescribedMeal? _fromJson(Object? kept) {
    if (kept is! Map) return null;
    final text = kept['text'], day = kept['day'], time = kept['time'];
    final at = kept['at'], sends = kept['sends'];
    if (text is! String ||
        text.trim().isEmpty ||
        day is! String ||
        !isRealIsoDate(day) ||
        time is! String ||
        parseClock(time) == null ||
        at is! String ||
        DateTime.tryParse(at) == null) {
      return null;
    }
    final own = switch (kept['own']) {
      {'day': final String day, 'time': final String time}
          when isRealIsoDate(day) && parseClock(time) != null =>
        (day: day, time: time),
      _ => null,
    };
    final entry = DescribedMeal._(text, day: day, time: time, at: at, own: own)
      .._sends = sends is int ? sends : 0
      .._maybeLogged = true;
    if (kept['typedAt'] case final String typedAt
        when DateTime.tryParse(typedAt) != null) {
      entry._typedAt = typedAt;
    }
    if (kept['before'] case final List before) {
      entry._daysBefore.addAll(before.whereType<String>().where(isRealIsoDate));
    }
    entry._sent = kept['sent'] == true || entry._sends > 0;
    if (kept['failed'] == true) {
      final reason = kept['reason'], language = kept['language'];
      entry
        .._state = DescribedState.failed
        .._reason = reason is String ? reason : null
        .._language = language is String ? language : null
        .._mainland = kept['mainland'] == true
        .._paused = kept['paused'] == true
        .._help =
            DescribeHelp.values.asNameMap()[kept['help']] ?? DescribeHelp.again;
    }
    return entry;
  }
}

class DescribedMeals extends ChangeNotifier with WidgetsBindingObserver {
  DescribedMeals({
    required this.executor,
    required this.dao,
    required this.settings,
    this.store,
    this.guard,
    this.afterLog,
    this.announce,
    this._clock = DateTime.now,
  });

  final NlExecutor executor;
  final MealsDao dao;

  /// Read before each send: the consent, for the recipient of that moment.
  final SettingsStore settings;

  /// Keeps the line while the app is closed. Null keeps nothing.
  final LocalNoBackupStore? store;

  /// Runs the line with the time the phone gives a background app: iOS's
  /// background task, Android's kept-alive request (ui/di.dart).
  final Future<void> Function(Future<void> Function() run)? guard;

  /// The last thing in that time, after a run that logged a meal: the daily
  /// summary the phone holds is written again with it.
  final Future<void> Function()? afterLog;

  /// Says what became of a description when none of its rows is in view.
  final void Function(DescribedMeals line, DescribedMeal entry)? announce;

  final DateTime Function() _clock;

  /// The document: `{meals: [{text, day, time, at, …}]}`.
  static const document = 'described_meals';
  static const documentVersion = 1;

  /// How often one is sent before it is up to the user, and how long the line
  /// waits before it sends one again: the network is back within seconds, a
  /// busy service later.
  static const maxSends = 3;
  static const pauses = [Duration(seconds: 4), Duration(seconds: 20)];

  /// One that took this long to fail, with the app in front all the time, is
  /// up to the user at once: on a network that answers nothing they would
  /// read "Estimating…" for minutes.
  static const longSend = Duration(seconds: 60);

  /// How long "Meal logged" stays in a row.
  static const loggedFor = Duration(seconds: 6);

  final List<DescribedMeal> _entries = [];
  bool _running = false;
  bool _awaitsReturn = false;

  /// The line, oldest first.
  List<DescribedMeal> get entries => List.unmodifiable(_entries);

  /// Whether a description for [day] is in line.
  bool hasOn(String day) => _entries.any((e) => e.day == day);

  /// How many are no meals yet.
  int get waiting =>
      _entries.where((e) => e._state != DescribedState.logged).length;

  /// Tells the pages that list the line to go to their top, and the row of
  /// [looked] to come into view: the user has just put it in line, or asks to
  /// see it ([look]).
  Listenable get looks => _looks;
  final _Signal _looks = _Signal();
  DescribedMeal? get looked => _looked;
  DescribedMeal? _looked;

  void look(DescribedMeal entry) {
    _looked = entry;
    _looks.ping();
  }

  /// The row of [entry] is in view: one built later does not move its page
  /// for it again. The message did not say why it failed; the row does now.
  void sawLooked(DescribedMeal entry) {
    if (identical(_looked, entry)) _looked = null;
    if (!entry._saidElsewhere) return;
    entry._saidElsewhere = false;
    notifyListeners();
  }

  /// Why nothing can be sent now (no key, the day's limit), for the page that
  /// still has the words; null when something can.
  String? refusal() => noteCorrectorOf(executor)?.noteRefusal();

  /// Why [entry] failed, for a screen in the language of [l] at [now]. Null
  /// when nothing is known, when the app had another language then, and in
  /// the mainland edition for one sent before it.
  ///
  /// The daily limit is said as it stands at [now]: its end has another name
  /// the next day, and once it is over, or the user has changed the key or
  /// the model, nothing holds the description any more.
  String? reasonOf(DescribedMeal entry, AppLocalizations l, {DateTime? now}) {
    if (!entry._paused) {
      final fits = entry._language == l.localeName &&
          (entry._mainland || !mainlandEdition);
      return fits ? entry._reason : null;
    }
    final until = settings.isQuotaPaused ? settings.quotaPauseUntil : null;
    if (until == null) return null;
    final time = dayTimeLabel(l, until.toLocal(), now: now);
    final lighter = lighterFor(entry);
    return lighter == null
        ? l.errQuotaPausedText(time)
        : l.describedQuotaPausedLighter(time, lighter);
  }

  /// The model that could estimate [entry] now, while the daily limit of the
  /// one in use holds it: its row offers that in the place of Retry.
  String? lighterFor(DescribedMeal entry) =>
      entry._paused ? lighterModelFor(settings) : null;

  /// Puts [text] in line, for a meal of [day] at [time]: without them, today
  /// and now. [own]: the day and the clock of its page, when the words name
  /// others. Call it after the consent question only.
  DescribedMeal add(String text,
      {String? day, String? time, ({String day, String time})? own}) {
    final now = _clock();
    var at = now;
    while (_entries.any((e) => e.at == at.toIso8601String())) {
      at = at.add(const Duration(seconds: 1)); // a clock that stands still
    }
    final entry = DescribedMeal._(text.trim(),
        day: _dayOr(day, isoDate(now)),
        time: _timeOr(time, formatClock(now)),
        at: at.toIso8601String(),
        own: own);
    _entries.add(entry);
    _changed();
    look(entry);
    _go();
    return entry;
  }

  static String _dayOr(String? day, String other) =>
      day != null && isRealIsoDate(day) ? day : other;
  static String _timeOr(String? time, String other) =>
      time != null && parseClock(time) != null ? time : other;

  /// Sends one that failed again. Call it after the consent question only.
  void retry(DescribedMeal entry) => _restart(entry, entry._text);

  /// [retry] for every one that waited for another model, key or AI service,
  /// after the user has changed that: the daily limit of the one before, or
  /// its refusal, held them all.
  void retryHeld() {
    for (final entry in entries) {
      if (entry._paused || entry._help == DescribeHelp.settings) retry(entry);
    }
  }

  /// [retry] with other words, for the same day and time unless the page of
  /// the words has shown others.
  void replace(DescribedMeal entry, String text, {String? day, String? time}) {
    if (text.trim() != entry._text) {
      entry
        .._answer = null
        .._sent = false
        .._typedAt = _clock().toIso8601String();
    }
    if (entry._state == DescribedState.failed) {
      entry._moveTo(_dayOr(day, entry.day), _timeOr(time, entry.time));
    }
    _restart(entry, text.trim());
    look(entry);
  }

  /// Keeps [words], typed over those of [entry] and not sent yet, for the
  /// next start of the app, while the user is in another one: the phone may
  /// close this one there. Null once that is over. The line itself goes on
  /// with the words it has. [day] and [time] are those the page showed.
  void keepEdit(DescribedMeal entry, String? words, {String? day, String? time}) {
    final typed = words == null ||
            words.trim().isEmpty ||
            words.trim() == entry._text
        ? null
        : (
            text: words,
            day: _dayOr(day, entry.day),
            time: _timeOr(time, entry.time),
            at: _clock().toIso8601String(),
          );
    if (typed == entry._typed) return;
    entry._typed = typed;
    if (_entries.contains(entry)) unawaited(_write());
  }

  void _restart(DescribedMeal entry, String text) {
    if (entry._state != DescribedState.failed) return;
    entry
      .._text = text
      .._typed = null
      .._state = DescribedState.estimating
      .._reason = null
      .._paused = false
      .._help = DescribeHelp.again
      .._saidElsewhere = false
      .._again = false
      .._sends = 0;
    if (!_entries.contains(entry)) _entries.add(entry);
    _changed();
    _go();
  }

  /// Takes one out of the line. False when it is past that: its meal is
  /// being written, or in the log.
  bool remove(DescribedMeal entry) {
    final place = _entries.indexOf(entry);
    if (place < 0 || entry._saving || entry._state == DescribedState.logged) {
      return false;
    }
    entry._stopTimers();
    entry._place = place;
    _entries.removeAt(place);
    _changed(removed: true);
    // The next one does not wait for an answer nobody asks for any more.
    entry._taken?.complete();
    entry._taken = null;
    return true;
  }

  /// Undoes [remove]. A request that was on its way, or its answer, is not
  /// asked for again.
  void putBack(DescribedMeal entry) {
    if (_entries.contains(entry)) return;
    _entries.insert(min(entry._place, _entries.length), entry);
    _changed();
    _go();
  }

  /// A row shows [entry] from now on. [inView] says whether the user sees it
  /// at this moment: what becomes of it needs no message then.
  void enter(DescribedMeal entry, bool Function() inView) =>
      entry._rows.add(inView);

  void leave(DescribedMeal entry, bool Function() inView) {
    entry._rows.remove(inView);
    if (entry._rows.isEmpty && entry._state == DescribedState.logged) {
      // No row is left to say it. No word of it either: the caller is one
      // that is being taken off the screen.
      entry._stopTimers();
      _entries.remove(entry);
    }
  }

  /// What was in line when the app was closed goes on. Call it at the start
  /// of the app; what is put in line sooner waits for it too. Never throws.
  Future<void> resume() => _inTurn(() async {});

  Future<void> _load() async {
    final store = this.store;
    if (store == null) return;
    try {
      final kept =
          (await store.read(document, version: documentVersion))['meals'];
      if (kept is! List) return;
      final back = <DescribedMeal>[];
      for (final entry in kept.map(DescribedMeal._fromJson)) {
        if (entry == null) continue;
        // Its meal was written, and what is kept here was not any more: the
        // phone closed the app, or had no room.
        if (await _isLogged(entry)) continue;
        // Sent as often as one is, and the app never got to an answer.
        if (entry._sends >= maxSends) entry._state = DescribedState.failed;
        back.add(entry);
      }
      _entries.insertAll(0, back);
      if (back.length < kept.length) unawaited(_write());
      if (back.isEmpty) return;
      notifyListeners();
      _go();
    } catch (e) {
      debugPrint('Describe: the line was not read (${e.runtimeType})');
    }
  }

  @override
  void dispose() {
    for (final entry in _entries) {
      entry._stopTimers();
    }
    _entries.clear();
    if (_awaitsReturn) WidgetsBinding.instance.removeObserver(this);
    _looks.dispose();
    super.dispose();
  }

  // ─── The run ──────────────────────────────────────────────────────────

  void _go() {
    if (_running || _next() == null) return;
    _running = true;
    unawaited(_guarded(() async {
      if (!await _run()) return;
      try {
        await afterLog?.call();
      } catch (e) {
        debugPrint('Describe: after the log (${e.runtimeType})');
      }
    }));
  }

  Future<void> _guarded(Future<void> Function() work) =>
      guard?.call(work) ?? work();

  /// Whether a meal was logged.
  Future<bool> _run() async {
    var logged = false;
    try {
      for (var entry = _next(); entry != null; entry = _next()) {
        final one = entry;
        // The phone's time for each: what it gave the run is over once the
        // app has been away for longer, and the user may be back since.
        await _guarded(() => _turnOf(one));
        if (one._state == DescribedState.logged) logged = true;
      }
    } finally {
      // Together with the last look at the line: one put in line after it
      // starts a run of its own.
      _running = false;
    }
    return logged;
  }

  /// The first one that can be worked on now.
  DescribedMeal? _next() {
    for (final entry in _entries) {
      if (entry._state != DescribedState.estimating || entry._pause != null) {
        continue;
      }
      // A request that failed while the app was away most likely failed
      // because of it: the phone takes the network from an app it stops.
      if (entry._again && !appEngineInForeground()) {
        _waitForReturn();
        continue;
      }
      return entry;
    }
    return null;
  }

  Future<void> _turnOf(DescribedMeal entry) async {
    try {
      final answer = entry._answer ?? await _answerOf(entry);
      // Taken out of the line meanwhile: the answer waits for an Undo.
      if (answer == null || !_entries.contains(entry)) return;
      await _log(entry, answer);
    } catch (e) {
      debugPrint('Describe: ${e.runtimeType}');
      entry._answer = null;
      _fail(entry, _l.nlSomethingWrong);
    }
  }

  /// [_ask], or the request that is on its way already. Null at once when
  /// [entry] is taken out of the line.
  Future<List<Map<String, dynamic>>?> _answerOf(DescribedMeal entry) {
    final asked = entry._asked ??=
        _ask(entry).whenComplete(() => entry._asked = null);
    final taken = entry._taken = Completer();
    return Future.any([asked, taken.future]);
  }

  /// Null when there is no answer: it is sent again, or it has failed.
  Future<List<Map<String, dynamic>>?> _ask(DescribedMeal entry) async {
    entry
      .._again = false
      .._sends += 1
      .._mainland = mainlandEdition;
    // Counted on the phone before it goes out: words that would end the app
    // are not sent again at every start.
    await _write();
    if (!_entries.contains(entry)) return null;
    final since = _clock();
    var away = !appEngineInForeground();
    final states = AppLifecycleListener(onHide: () => away = true);
    final DescribeOutcome outcome;
    try {
      // Withdrawn since the user allowed it, or a provider that was not asked
      // about: nothing leaves the phone. "Nothing was sent" is said only of
      // words that never were.
      if (aiConsentNeeded(settings)) {
        _fail(entry, entry._sent ? null : _l.aiConsentDeclined);
        return null;
      }
      entry._sent = true;
      outcome = await executor.describeMeal(entry._text,
          stillWanted: () => _entries.contains(entry));
    } finally {
      states.dispose();
    }
    if (outcome.ok) return entry._answer = outcome.meals;
    final long = !away && _clock().difference(since) >= longSend;
    if (outcome.passing && entry._sends < maxSends && !long) {
      entry._again = true;
      if (_entries.contains(entry)) {
        entry._pause = Timer(pauses[min(entry._sends, pauses.length) - 1], () {
          entry._pause = null;
          _go();
        });
      }
      return null;
    }
    _fail(entry, outcome.error,
        paused: outcome.quotaPaused, help: outcome.help);
    return null;
  }

  Future<void> _log(
      DescribedMeal entry, List<Map<String, dynamic>> answer) async {
    final now = _clock();
    final times = _timesOf(entry, answer.length);
    final analyses = [
      for (final (i, meal) in answer.indexed)
        ?describedMealToLog(meal, day: entry.day, time: times[i], now: now),
    ];
    if (analyses.length < answer.length) {
      // Not the ones that could be: the day would be short of a meal.
      entry._answer = null;
      return _fail(entry, _l.describedUnusable);
    }
    final List<Meal> meals;
    entry._saving = true;
    try {
      final there =
          entry._maybeLogged ? await _loggedOf(entry) : const <String, Meal>{};
      if (there.containsKey(entry.at)) {
        // They were written together: all of them are there.
        meals = [
          for (var i = 0; i < analyses.length; i++) ?there[entry._stamp(i)],
        ];
      } else {
        Meal meal(int i, int id) => Meal(
            id: id,
            date: entry.day,
            time: times[i],
            timestamp: entry._stamp(i),
            source: MealSource.manualText, // spec §4.6 parity
            analysis: analyses[i]);
        final ids = await dao.saveMeals(
            [for (var i = 0; i < analyses.length; i++) meal(i, 0)]);
        meals = [for (final (i, id) in ids.indexed) meal(i, id)];
      }
    } catch (e) {
      // The type only: sqflite's text carries the meal as it was typed.
      debugPrint('Describe: save failed (${e.runtimeType})');
      entry._maybeLogged = true;
      return _fail(entry, writeFailedText(_l, e, _l.editorSaveFailed));
    } finally {
      entry._saving = false;
    }
    entry
      .._meals = List.unmodifiable(meals)
      .._answer = null
      .._state = DescribedState.logged;
    signalMealsChanged();
    // A row that is out of view goes now, before it says it: a screen reader
    // would read it out, and then the message once more.
    if (entry._rows.isNotEmpty && !_inView(entry)) _entries.remove(entry);
    _changed();
    unawaited(_tell(entry));
  }

  /// The time of each of the [count] meals: that of [entry], or each its own
  /// where the words name as many meals and the page showed their times.
  static List<String> _timesOf(DescribedMeal entry, int count) {
    if (count > 1) {
      final named = _timesNamed(entry);
      if (named.length == count) return named;
    }
    return List.filled(count, entry.time);
  }

  /// The time of each meal that the words of [entry] name, as the page showed
  /// them. Empty when they name one meal, or the user chose another time.
  static List<String> _timesNamed(DescribedMeal entry) {
    final named = [
      for (final minute
          in mealTimes(entry.text, day: entry.day, at: entry.typedAt))
        formatClock(DateTime(2000, 1, 1, 0, minute)),
    ];
    return named.firstOrNull == entry.time ? named : const [];
  }

  void _fail(DescribedMeal entry, String? reason,
      {bool paused = false, DescribeHelp help = DescribeHelp.again}) {
    entry
      .._state = DescribedState.failed
      .._reason = paused ? null : reason
      .._paused = paused
      .._help = help
      .._language = _l.localeName;
    if (!_entries.contains(entry)) return; // shown when it is put back
    // Before the row changes, as for a logged one.
    entry._saidElsewhere =
        announce != null && entry._rows.isNotEmpty && !_inView(entry);
    _changed();
    unawaited(_tell(entry));
  }

  // ─── What the user hears of it ────────────────────────────────────────

  bool _inView(DescribedMeal entry) => entry._rows.any((inView) => inView());

  Future<void> _tell(DescribedMeal entry) async {
    final state = entry._state;
    final inLine = _entries.contains(entry);
    // Once it is drawn: one that was over at once has no row before. No
    // frame is drawn while the app is away, so what happened then is told
    // when the user is back.
    await WidgetsBinding.instance.endOfFrame;
    if (_entries.contains(entry) != inLine || entry._state != state) return;
    final logged = state == DescribedState.logged;
    if (inLine && _inView(entry)) {
      if (logged) _showFor(entry);
      return;
    }
    try {
      announce?.call(this, entry);
    } catch (_) {}
    if (logged) _drop(entry);
  }

  /// The row of a logged meal stays for [loggedFor] with the app in front.
  /// From behind the question for notifications, which the first meal brings
  /// up, nobody has read it: it has the whole time again after the answer.
  void _showFor(DescribedMeal entry, [Duration left = loggedFor]) {
    if (left <= Duration.zero) return _drop(entry);
    const step = Duration(seconds: 1);
    entry._shown = Timer(step, () {
      final state = WidgetsBinding.instance.lifecycleState;
      final inFront = state == null || state == AppLifecycleState.resumed;
      _showFor(entry, inFront ? left - step : loggedFor);
    });
  }

  void _drop(DescribedMeal entry) {
    entry._stopTimers();
    if (_entries.remove(entry)) notifyListeners();
  }

  void _waitForReturn() {
    if (_awaitsReturn) return;
    _awaitsReturn = true;
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    WidgetsBinding.instance.removeObserver(this);
    _awaitsReturn = false;
    _go();
  }

  // ─── What is kept ─────────────────────────────────────────────────────

  /// The app language of this moment.
  AppLocalizations get _l => localizationsFor(settings.appLanguage);

  void _changed({bool removed = false}) {
    unawaited(_write(removed: removed));
    notifyListeners();
  }

  /// One after another, first of all the read of what was kept ([_load]):
  /// what is written then holds it.
  late Future<void> _tail = _load();
  Future<void> _inTurn(Future<void> Function() op) =>
      _tail = _tail.then((_) => op()).then((_) {}, onError: (Object _) {});

  /// The line as it stands when its turn comes. With [removed], on a phone
  /// without room for it, what was kept before goes first: the one taken out
  /// would be back at the next start, and logged.
  Future<void> _write({bool removed = false}) => _inTurn(() async {
        final store = this.store;
        if (store == null) return;
        final kept = [
          for (final entry in _entries)
            if (entry._state != DescribedState.logged) entry._toJson(),
        ];
        Future<bool> write() =>
            store.write(document, {'meals': kept}, version: documentVersion);
        if (kept.isNotEmpty && (await write() || !removed)) return;
        await store.delete(document);
        if (kept.isNotEmpty) await write();
      });

  /// A log that cannot be read now is asked again before anything is
  /// written ([_log]).
  Future<bool> _isLogged(DescribedMeal entry) async {
    try {
      return (await _loggedOf(entry)).containsKey(entry.at);
    } catch (_) {
      return false;
    }
  }

  /// The described meals of [entry]'s day, and of those it had before, that
  /// are in the log, by timestamp.
  Future<Map<String, Meal>> _loggedOf(DescribedMeal entry) async => {
        for (final day in {entry.day, ...entry._daysBefore})
          for (final meal in await dao.mealsBetween(day, day))
            if (meal.source == MealSource.manualText) meal.timestamp: meal,
      };
}

/// [DescribedMeals.looks]: notifyListeners is protected.
class _Signal extends ChangeNotifier {
  void ping() => notifyListeners();
}

/// What is logged of a described meal: the AI's [answer] as the meal editor
/// would save it. Null when it says nothing of the calories, or holds a
/// number no meal has: nobody looks at the meal before it counts.
@visibleForTesting
Map<String, dynamic>? describedMealToLog(Map<String, dynamic> answer,
    {required String day, required String time, required DateTime now}) {
  // No text meal has a photo, a lookup, a leftover or the user's own marks
  // behind it, whatever the model wrote (design R6a).
  final said = {...answer}..remove('capture');
  dropAssistClaims(said);
  final draft = MealDraft.fromMeal(Meal(
      id: 0,
      date: day,
      time: time,
      timestamp: '',
      source: MealSource.manualText,
      analysis: said));
  // A total that is missing, or 0 over foods that have some, is their sum.
  final sums = draft.itemTotals();
  // The sum of only some of the foods is too low, and nobody would know.
  if ((num.tryParse(draft.calories.trim()) ?? 0) == 0 &&
      sums.calories > 0 &&
      draft.items.any((item) => item.calories.trim().isEmpty)) {
    return null;
  }
  // Nor would they for the other numbers: such a total stays as it was given,
  // and one that was not given is left out, as a photo's (fillMissingTotals).
  String total(String given, num sum, [String Function(MealItemDraft)? of]) =>
      (num.tryParse(given.trim()) ?? 0) == 0 &&
              sum > 0 &&
              (of == null ||
                  draft.items.every((item) => of(item).trim().isNotEmpty))
          ? '$sum'
          : given;
  draft
    ..calories = total(draft.calories, sums.calories)
    ..protein = total(draft.protein, sums.protein, (item) => item.protein)
    ..carbs = total(draft.carbs, sums.carbs, (item) => item.carbs)
    ..fat = total(draft.fat, sums.fat, (item) => item.fat);
  if (draft.calories.trim().isEmpty &&
      !draft.items.any((item) => item.calories.trim().isNotEmpty)) {
    return null;
  }
  var name = draft.description.trim().characters;
  while (name.string.length > maxDescriptionChars) {
    name = name.skipLast(1);
  }
  draft.description = name.string;
  if (draft.validate().isNotEmpty) return null;
  final analysis = draft.toAnalysis(now: now);
  for (final (key, given, sum) in [
    ('total_protein_g', draft.protein, sums.protein),
    ('total_carbs_g', draft.carbs, sums.carbs),
    ('total_fat_g', draft.fat, sums.fat),
  ]) {
    if (given.trim().isEmpty && sum > 0) analysis.remove(key);
  }
  return analysis;
}

/// What is said of [entry] once it is logged, with its day when that is not
/// [now]'s: "Meal logged: Beef noodle soup — ~650 kcal". Several meals are
/// counted and summed.
///
/// The page showed a time for each meal that the words name. When the answer
/// has another number of meals, they all have the first: that is said too.
String describedLoggedLine(AppLocalizations l, DescribedMeal entry,
    {DateTime? now}) {
  final line = _loggedLine(l, entry, now: now);
  final named = DescribedMeals._timesNamed(entry);
  if (named.toSet().length < 2 ||
      entry.meals.isEmpty ||
      entry.meals.length == named.length) {
    return line;
  }
  return l.describedOneTime(
      line,
      displayClock(entry.time,
          localeName: l.localeName, use24h: phoneUses24HourClock()));
}

String _loggedLine(AppLocalizations l, DescribedMeal entry, {DateTime? now}) {
  final meals = entry.meals;
  if (meals.length > 1) {
    final kcal = meals.fold<num>(
        0, (sum, meal) => sum + safeNumber(meal.analysis['total_calories']));
    final other = savedOnDay(l, entry.day, now: now);
    return other == null
        ? l.describedLoggedMany(meals.length, formatKcal(kcal))
        : l.describedLoggedManyOnDay(meals.length, other, formatKcal(kcal));
  }
  final analysis = meals.isEmpty ? const <String, dynamic>{} : meals[0].analysis;
  return savedLine(
      l,
      l.outcomeSavedSummary(
          mealDescription(analysis, fallback: l.nlUnnamedMeal),
          displayTotalCalories(analysis)),
      day: entry.day,
      now: now);
}
