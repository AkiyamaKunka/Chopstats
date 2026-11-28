/// The Check new photos action as Settings sees it (iPhone, 2026-11-28).
///
/// iOS has no public way to wake an app when a photo is taken. The action
/// (ios/Runner/CheckNewPhotosIntent.swift) is what a Shortcuts automation
/// can run when the Camera closes. Settings offers a set-up page for that
/// automation (ui/screens/settings/shortcuts_setup_page.dart), and the page
/// says whether it is working, from what the runs Shortcuts started left
/// behind. Three things live here:
///
/// - Whether the phone has the action at all ([checkPhotosActionStatus]):
///   iOS 16 and later, not an iPhone app on a Mac. The answer also carries
///   the iOS major version, which picks the page's steps (iOS 27 builds
///   automations into shortcuts).
/// - The last answer the action gave ([ShortcutsRunNote], one small JSON
///   object under [shortcutsLastRunPrefsKey]), written by the action's own
///   engine as it answers (ui/intent_scan.dart). The run records
///   (background_runs.dart) keep the last 20 runs of either kind, so a few
///   days of iOS's own runs push out the last Shortcuts one; this note
///   keeps it for "no run from Shortcuts since …".
/// - [ShortcutsStatus]: the newest of the note and the newest run record
///   Shortcuts started ([BackgroundTrigger.shortcuts]).
///
/// Counts, a time and a stop reason only: never a photo, a hash, a food
/// name, a key or an address. Nothing here is sent anywhere.
library;

import 'dart:convert';

import 'package:flutter/services.dart' show MethodChannel;
import 'package:shared_preferences/shared_preferences.dart';

import 'background_runs.dart';

/// MUST equal CheckNewPhotosPlugin.channelName
/// (ios/Runner/CheckNewPhotosIntent.swift).
const String checkPhotosChannelName = 'dev.calorietracker/checkphotos';

/// One JSON object: the last answer the action gave ([ShortcutsRunNote]).
/// Written by the action's engine only.
const String shortcutsLastRunPrefsKey = 'background.shortcuts_last_v1';

/// How long without a run from Shortcuts before the set-up page asks the
/// user to check that the automation is still on. An automation that runs
/// when the Camera closes runs most days; a few quiet days in a row more
/// likely mean it was turned off, or never finished.
const Duration shortcutsQuietAfter = Duration(days: 3);

/// What iOS says about the action on this phone.
class CheckPhotosAction {
  const CheckPhotosAction({required this.available, required this.iosMajor});

  /// Shortcuts, Siri, Spotlight and the Action button can run it.
  final bool available;

  /// The system's major version (16, 17, 18, 26, 27 …).
  final int iosMajor;

  /// iOS 27 builds automations into shortcuts: a trigger is added to a
  /// shortcut (Edit › Automation), where iOS 26 and earlier make one in
  /// the Automation list.
  bool get automationsInShortcuts => iosMajor >= 27;
}

/// Asks iOS whether the action exists. Null when it cannot say (no such
/// channel: Android, a test, an older build; an error; a reply of another
/// shape): the row is not shown then. Never throws.
Future<CheckPhotosAction?> checkPhotosActionStatus(
    {MethodChannel channel =
        const MethodChannel(checkPhotosChannelName)}) async {
  try {
    final reply = await channel.invokeMapMethod<String, Object?>('status');
    final available = reply?['available'];
    final major = reply?['iosMajor'];
    if (available is! bool || major is! int) return null;
    return CheckPhotosAction(available: available, iosMajor: major);
  } catch (_) {
    return null;
  }
}

/// The last answer the action gave: when it began, and what its line was
/// built from (ui/intent_scan.dart checkNewPhotosLine), so the set-up page
/// can say it again in the app's current language.
class ShortcutsRunNote {
  const ShortcutsRunNote({
    required this.at,
    this.meals = 0,
    this.leftovers = 0,
    this.waiting = 0,
    this.listed = 0,
    this.checkedNoMeal = 0,
    this.stop,
    this.overlapped = false,
    this.onScreen = false,
  });

  /// When the action began (UTC).
  final DateTime at;
  final int meals, leftovers, waiting, listed, checkedNoMeal;

  /// How the run's entry says it ended ([BackgroundStop]); null for a run
  /// that did nothing because another one was going ([overlapped]).
  final String? stop;
  final bool overlapped;

  /// Chopstats was on screen when the run ended, or came to it meanwhile.
  final bool onScreen;

  Map<String, Object?> toJson() => {
        'at': at.toUtc().toIso8601String(),
        if (meals > 0) 'meals': meals,
        if (leftovers > 0) 'leftovers': leftovers,
        if (waiting > 0) 'waiting': waiting,
        if (listed > 0) 'listed': listed,
        if (checkedNoMeal > 0) 'checked': checkedNoMeal,
        if (stop != null) 'stop': stop,
        if (overlapped) 'overlapped': true,
        if (onScreen) 'on_screen': true,
      };

  /// Null for a note that cannot be read (damaged, or a later version's
  /// shape without a time).
  static ShortcutsRunNote? fromJson(Object? json) {
    if (json is! Map) return null;
    final at = json['at'];
    final parsed = at is String ? DateTime.tryParse(at) : null;
    if (parsed == null) return null;
    int count(String key) {
      final v = json[key];
      return v is int && v > 0 ? v : 0;
    }

    final stop = json['stop'];
    return ShortcutsRunNote(
      at: parsed.toUtc(),
      meals: count('meals'),
      leftovers: count('leftovers'),
      waiting: count('waiting'),
      listed: count('listed'),
      checkedNoMeal: count('checked'),
      stop: stop is String && stop.isNotEmpty && stop.length <= 64
          ? stop
          : null,
      overlapped: json['overlapped'] == true,
      onScreen: json['on_screen'] == true,
    );
  }
}

/// Writes [note] as the last answer. Never throws: the action answers
/// iOS whatever becomes of this write.
Future<void> writeShortcutsRunNote(
    SharedPreferences prefs, ShortcutsRunNote note) async {
  try {
    await prefs.setString(shortcutsLastRunPrefsKey, jsonEncode(note.toJson()));
  } catch (_) {}
}

/// The stored note; null when there is none or it cannot be read.
ShortcutsRunNote? decodeShortcutsRunNote(String? stored) {
  if (stored == null || stored.isEmpty) return null;
  try {
    return ShortcutsRunNote.fromJson(jsonDecode(stored));
  } catch (_) {
    return null;
  }
}

/// What the set-up page and the Settings row say about runs from
/// Shortcuts: the newest one, from the action's note or from the run
/// records, or none.
class ShortcutsStatus {
  const ShortcutsStatus({this.note, this.record});

  /// No run from Shortcuts is known.
  static const none = ShortcutsStatus();

  /// The action's last answer, when it is the newest run known.
  final ShortcutsRunNote? note;

  /// The newest run record Shortcuts started, when it is newer than the
  /// note: a run iOS ended before it could answer, or one the trial build
  /// of 2026-11-28 made, which wrote no note.
  final BackgroundRunRecord? record;

  /// When the newest run from Shortcuts began; null: none known.
  DateTime? get lastAt => note?.at ?? record?.start;

  /// A run from Shortcuts is known, and the newest began more than
  /// [shortcutsQuietAfter] before [now].
  bool quietAt(DateTime now) {
    final last = lastAt;
    return last != null && now.difference(last) > shortcutsQuietAfter;
  }
}

/// How far after the note's time a run record of the SAME run can begin:
/// the note keeps when the action began, its record when Dart's run did,
/// a few seconds later (and a follow-up run starts once the first one has
/// ended, about 25 seconds on). A record further on is a later run, one
/// that never wrote its note.
const Duration _sameRun = Duration(seconds: 60);

/// The newest run from Shortcuts, from the action's [note] and the run
/// records [runs] (newest first, as stored).
ShortcutsStatus shortcutsStatusFrom(
    {ShortcutsRunNote? note, required List<BackgroundRunRecord> runs}) {
  BackgroundRunRecord? record;
  for (final r in runs) {
    if (r.trigger == BackgroundTrigger.shortcuts) {
      record = r;
      break;
    }
  }
  if (record != null &&
      (note == null || record.start.isAfter(note.at.add(_sameRun)))) {
    return ShortcutsStatus(record: record);
  }
  if (note != null) return ShortcutsStatus(note: note);
  return ShortcutsStatus.none;
}

/// The status, read FRESH: the action's engine wrote the note and the run
/// records from another isolate, and this isolate's preferences cache
/// would not know. [ShortcutsStatus.none] when nothing can be read.
Future<ShortcutsStatus> readShortcutsStatus(
    {Future<SharedPreferences> Function()? prefs}) async {
  try {
    final p = await (prefs ?? SharedPreferences.getInstance)();
    await p.reload();
    return shortcutsStatusFrom(
        note: decodeShortcutsRunNote(p.getString(shortcutsLastRunPrefsKey)),
        runs: decodeBackgroundRuns(p.getString(backgroundRunsPrefsKey)));
  } catch (_) {
    return ShortcutsStatus.none;
  }
}
