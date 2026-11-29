/// SPIKE BUILD ONLY (2026-11-29; an internal TestFlight build, never merged,
/// never submitted). What one tap of Check photos on a mealtime reminder
/// did, for the owner's 2-3 days of tests on their own phone.
///
/// The native side (ios/Runner/MealtimeSpike.swift) writes one entry per
/// tap, as JSON, into the preferences store the Dart side reads
/// ([spikeLogPrefsKey]): when the button was tapped, whether iOS launched
/// the app for it or it was running, whether the phone was locked, the
/// background task iOS gave it and whether its expiration came, and the
/// run's own steps, which the run's Dart sends over the action's channel as
/// they happen ([SpikeEventSink]): when Dart started, each photo's start and
/// end, its verdict's kind and how long it took, and when the run ended.
/// Times, kinds and counts only: never a photo, its name, its content, a
/// food name or a key. The system log (os_log, notice level) gets the same
/// fields.
///
/// Also here: the newest photo's read the background runs try once past
/// their guards, inside the scan's own window ([probeNewestPhotoRead]),
/// whose answer their entry keeps.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart' show PlatformException;
import 'package:photo_manager/photo_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// MUST equal MealtimeSpike.logDefaultsKey less its 'flutter.' prefix
/// (ios/Runner/MealtimeSpike.swift).
const String spikeLogPrefsKey = 'spike.reminder_log_v1';

/// How many taps the native side keeps (newest first).
const int spikeLogKept = 40;

/// What a background run tells the spike log as it goes: an event name
/// ('dart_start', 'photo_read', 'photo_start', 'photo_end', 'run_end') and
/// its fields (ISO instants, kinds, counts, milliseconds).
typedef SpikeEventSink = void Function(String event, Map<String, Object?> data);

/// The newest photo's read a background run tries once past its guards:
/// the newest photo taken from [since] to [until] ([probeNewestPhotoRead]).
typedef PhotoReadProbe = Future<String> Function(DateTime since, DateTime until);

/// Sends [event] to [sink], which may be null; never throws (a log must not
/// take the run down).
void spikeSend(SpikeEventSink? sink, String event, Map<String, Object?> data) {
  if (sink == null) return;
  try {
    sink(event, data);
  } catch (_) {}
}

/// One run step as the native side kept it.
class SpikeStep {
  const SpikeStep(this.event, this.data);
  final String event;
  final Map<String, Object?> data;

  DateTime? get at => DateTime.tryParse('${data['at'] ?? ''}');
}

/// One tap, as the native side wrote it.
class SpikeEntry {
  const SpikeEntry(this.raw);
  final Map<String, Object?> raw;

  String? _s(String key) => raw[key] is String ? raw[key] as String : null;
  DateTime? _t(String key) => DateTime.tryParse(_s(key) ?? '');
  int? _i(String key) => raw[key] is num ? (raw[key] as num).round() : null;
  bool? _b(String key) => raw[key] is bool ? raw[key] as bool : null;

  /// When the button was tapped (the response reached the app).
  DateTime? get tap => _t('tap');

  /// 'reminder', 'test' or 'result' (the card the button was on).
  String get card => _s('card') ?? 'reminder';

  /// The app's state when the tap arrived: 'background', 'active' or
  /// 'inactive'. Anything but background: the open app checks photos
  /// itself, and nothing ran.
  String? get appState => _s('state');

  /// How long the process had been running at the tap; a small number
  /// means iOS launched the app for it.
  int? get processAgeMs => _i('process_ms');

  /// Whether the app's own engine (the UI) had started in this process.
  bool? get appEngine => _b('app_engine');

  /// Whether iOS's protected data was off at the tap
  /// (UIApplication.isProtectedDataAvailable false). Only true proves the
  /// phone was locked: protected data goes off about 10 s after a phone
  /// with a passcode locks, and never on one without (iOS review,
  /// 2026-11-29).
  bool? get locked => _b('locked');

  /// Whether iOS granted the background task.
  bool? get backgroundTask => _b('bg_task');

  /// How the run ended, natively: 'answered', 'busy', 'app_on_screen',
  /// 'not_started', 'timed_out', 'cancelled', 'failed'.
  String? get run => _s('run');

  /// The run's stop reason, meals and photos waiting (Dart's answer).
  String? get stop => _s('stop');
  int? get meals => _i('meals');
  int? get waiting => _i('waiting');

  /// When the result card was handed to iOS, and its line.
  DateTime? get posted => _t('posted');
  String? get line => _s('line');
  String? get postError => _s('post_error');

  /// When the completion handler was called.
  DateTime? get completed => _t('completed');

  /// When the background task's expiration came, if it did, and when the
  /// task was ended.
  DateTime? get expired => _t('expired');
  DateTime? get ended => _t('ended');

  /// Whether the task was held after the card, to see when iOS ends it: a
  /// tap on the Settings test reminder whose run left nothing waiting
  /// (MealtimeSpike.swift). Every other tap's task ends with its card.
  bool get held => _b('held') ?? false;

  /// The run's own steps, in order.
  List<SpikeStep> get steps => [
        if (raw['steps'] case final List list)
          for (final e in list)
            if (e case {'event': final String event})
              SpikeStep(event, {
                for (final MapEntry(:key, :value) in e.entries)
                  if (key is String && key != 'event') key: value,
              }),
      ];
}

/// The entries in [stored], newest first; anything unreadable is left out.
List<SpikeEntry> decodeSpikeLog(String? stored) {
  if (stored == null || stored.isEmpty) return const [];
  try {
    final list = jsonDecode(stored);
    if (list is! List) return const [];
    return [
      for (final e in list)
        if (e is Map)
          SpikeEntry({
            for (final MapEntry(:key, :value) in e.entries)
              if (key is String) key: value,
          }),
    ];
  } catch (_) {
    return const [];
  }
}

/// The entries the native side wrote, read fresh (it writes from outside
/// this engine). Empty when there are none or the store cannot be read.
Future<List<SpikeEntry>> readSpikeLog(
    {Future<SharedPreferences> Function()? prefs}) async {
  try {
    final p = await (prefs ?? SharedPreferences.getInstance)();
    await p.reload();
    return decodeSpikeLog(p.getString(spikeLogPrefsKey));
  } catch (_) {
    return const [];
  }
}

String _two(int n) => n.toString().padLeft(2, '0');

/// [t] as local hh:mm:ss.
String spikeClock(DateTime t) {
  final l = t.toLocal();
  return '${_two(l.hour)}:${_two(l.minute)}:${_two(l.second)}';
}

/// [t] as seconds after [from], one decimal: '+12.3 s'.
String spikeAfter(DateTime from, DateTime t) {
  final ms = t.difference(from).inMilliseconds;
  final sign = ms < 0 ? '-' : '+';
  return '$sign${(ms.abs() / 1000).toStringAsFixed(1)} s';
}

/// The entry as the diagnostics page lists it: one line per fact, in a
/// fixed, technical form (the developer reads these back), times as this
/// phone's clock and as seconds after the tap. Pure.
List<String> spikeEntryLines(SpikeEntry e) {
  final tap = e.tap;
  String at(DateTime? t) => t == null
      ? '—'
      : tap == null
          ? spikeClock(t)
          : '${spikeClock(t)} (${spikeAfter(tap, t)})';
  final lines = <String>[];
  final process = switch (e.processAgeMs) {
    null => 'process ?',
    final ms when ms < 5000 => 'launched for the tap ($ms ms before)',
    final ms => 'already running (${(ms / 1000).round()} s)',
  };
  lines.add('${tap == null ? '?' : spikeClock(tap)} · ${e.card} · '
      '${e.appState ?? '?'} · $process');
  lines.add([
    switch (e.locked) {
      true => 'locked (protected data off)',
      false => 'protected data on',
      null => 'lock ?',
    },
    if (e.appEngine != null) e.appEngine! ? 'UI engine up' : 'no UI engine',
    switch (e.backgroundTask) {
      true => 'bg task granted',
      false => 'bg task REFUSED',
      null => 'bg task ?',
    },
  ].join(' · '));
  for (final step in e.steps) {
    final d = step.data;
    switch (step.event) {
      case 'dart_start':
        lines.add('Dart started ${at(step.at)}');
      case 'photo_read':
        lines.add('newest photo read: ${photoReadLabel('${d['result']}')}');
      case 'photo_start':
        final taken = DateTime.tryParse('${d['taken'] ?? ''}');
        lines.add('photo start ${at(step.at)}'
            '${taken == null ? '' : ', taken ${spikeClock(taken)}'}');
      case 'photo_end':
        final ms = d['ms'];
        lines.add('photo end ${at(step.at)} · ${d['verdict']}'
            '${d['left'] == true ? ' (left for later)' : ''}'
            '${ms is num ? ' · ${(ms / 1000).toStringAsFixed(1)} s' : ''}');
      case 'run_end':
        lines.add('run end ${at(step.at)} · ${d['stop'] ?? '-'} · '
            'meals ${d['meals'] ?? 0} · waiting ${d['waiting'] ?? 0}');
      default:
        lines.add('${step.event} ${at(step.at)}');
    }
  }
  lines.add('runner: ${e.run ?? '—'}'
      '${e.stop == null ? '' : ' · ${e.stop}'}'
      '${e.meals == null ? '' : ' · meals ${e.meals}'}'
      '${e.waiting == null ? '' : ' · waiting ${e.waiting}'}');
  lines.add('card ${at(e.posted)}'
      '${e.postError == null ? '' : ' · post error ${e.postError}'}'
      ' · done ${at(e.completed)}');
  final held = e.held ? ' (held to see when iOS ends it)' : '';
  lines.add(e.expired == null
      ? 'no expiration · task ended ${at(e.ended)}$held'
      : 'EXPIRED ${at(e.expired)} · task ended ${at(e.ended)}$held');
  if (e.line case final line?) lines.add('“$line”');
  return lines;
}

/// [read] ([probeNewestPhotoRead]'s answer, 'result@ms') as a short label:
/// 'ok, 143 ms'.
String photoReadLabel(String read) {
  final at = read.lastIndexOf('@');
  if (at <= 0) return read;
  return '${read.substring(0, at)}, ${read.substring(at + 1)} ms';
}

/// SPIKE BUILD: reads the original of the newest photo taken from [since]
/// to [until] (the scan's own window: headlessBackfillWith passes the
/// automatic window's start and an hour past the scan's, as
/// PhotoManagerLibrary.imagesCreatedAfter lists it), through the same
/// library calls the scans use (photo_manager's originBytes), and says how
/// it went, as 'result@ms': 'ok', 'empty' (no image in the window),
/// 'no_data' (no bytes came back), 'timeout' (no answer in [timeout]), or
/// `error:<class>` (with a platform error's code; never its message).
///
/// The bytes are dropped at once: never hashed or sent. photo_manager's
/// read leaves a full-size copy of the original in the app's temporary
/// folder, as every scan's read of the same photo does (origin_cache.dart);
/// a photo in the window is one the open app's scans read anyway, and the
/// launch prune removes copies once they are past it (data review,
/// 2026-11-29: an older newest photo got a copy of its own, and an iCloud
/// one a download). Only the background runs call it, past their guards
/// (headlessBackfillWith). Never throws.
Future<String> probeNewestPhotoRead(
    {required DateTime since,
    required DateTime until,
    Duration timeout = const Duration(seconds: 3)}) async {
  final watch = Stopwatch()..start();
  String result;
  try {
    result = await () async {
      final paths = await PhotoManager.getAssetPathList(
          type: RequestType.image,
          onlyAll: true,
          filterOption: photoReadProbeFilter(since: since, until: until));
      if (paths.isEmpty) return 'empty';
      final newest = await paths.first.getAssetListRange(start: 0, end: 1);
      if (newest.isEmpty) return 'empty';
      final bytes = await newest.first.originBytes;
      return bytes == null || bytes.isEmpty ? 'no_data' : 'ok';
    }()
        .timeout(timeout);
  } on TimeoutException {
    result = 'timeout';
  } on PlatformException catch (e) {
    final code = e.code.length > 40 ? e.code.substring(0, 40) : e.code;
    result = 'error:PlatformException:$code';
  } catch (e) {
    result = 'error:${e.runtimeType}';
  }
  return '$result@${watch.elapsedMilliseconds}';
}

/// The probe's listing: images taken from [since] to [until], newest first
/// (the scan's own window, [probeNewestPhotoRead]).
FilterOptionGroup photoReadProbeFilter(
        {required DateTime since, required DateTime until}) =>
    FilterOptionGroup(
      createTimeCond: DateTimeCond(min: since, max: until),
      orders: [const OrderOption(type: OrderOptionType.createDate, asc: false)],
    );
