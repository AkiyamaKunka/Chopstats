/// The md5 of the library's photos, remembered from the last time each was
/// read.
///
/// A photo is known to the ledger by the md5 of its original bytes, so each
/// start of the app, and Photo Coverage, read every photo of the look-back
/// window in full (an iCloud download for some) only to learn that nearly
/// all of them have their verdict. With the md5 remembered, one lookup in
/// the ledger says the same.
///
/// A wrong md5 here would pass over a photo nobody has checked, and its meal
/// would be missing without a word. So an answer needs the library's id AND
/// both of the photo's library dates, creation and last change
/// ([LibraryDates]), exactly as they were when it was read:
///
///  * a photo edited since has another change date;
///  * an id can name another photo (Android's are small numbers, and start
///    again when the phone rebuilds its media index): that one has dates of
///    its own;
///  * the dates are compared with each other only, never with the clock, so
///    a changed clock or time zone mixes nothing up.
///
/// Anything else is "not known", and the photo is read. And this is about
/// the bytes alone: whether the photo has a verdict is asked of the ledger
/// each time (LibraryPhotoIntake, CoverageAuditor), so a verdict that was
/// taken back is seen at once.
///
/// One local document of ids, dates and md5s ([photoHashesDocument]), which
/// no backup carries, nor on Android a move to another phone, whose ids
/// mean other photos (local_store.dart). The app and the background run
/// both write it, each over what it finds there; were both to write in the
/// same moment, one's additions are lost and those photos read once more.
library;

import 'dart:async' show unawaited;

import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/widgets.dart'
    show AppLifecycleState, WidgetsBinding, WidgetsBindingObserver;

import '../local_store.dart';
import 'photo_library.dart';

/// `{"photos": {<library id>: [<created>, <changed>, <md5>]}}`, the dates in
/// seconds since the epoch.
const String photoHashesDocument = 'photo_hashes';
const int _version = 1;

/// How many photos are remembered: as many as one scan lists at most
/// (watcher.dart backfillQueryLimit), about 200 KB. The ones taken last stay.
const int photoHashesKept = 2000;

/// How long ago a remembered photo was taken at most: the longest look-back
/// window (30 days, watcher.dart clampLookbackDays) and a day, whatever the
/// window is set to now, since Photo Coverage has one of its own. It is what
/// docs/PRIVACY.md promises ([PhotoHashMemory.prune]).
const Duration photoHashesMaxAge = Duration(days: 31);

/// How far ahead of the clock a remembered photo may be dated. One dated by
/// a clock that was days ahead would otherwise stay among the newest for
/// ever.
const Duration photoHashesFutureSlack = Duration(days: 1);

/// A photo changed less than this before its read began is not remembered.
/// The library dates a change by the second, so a second change within that
/// same second would leave both dates as they are, over other bytes.
const Duration photoHashSettled = Duration(seconds: 2);

/// What is remembered of one photo.
typedef _Read = ({int created, int changed, String md5});

final RegExp _md5Shape = RegExp(r'^[0-9a-f]{32}$');

int _secondsOf(DateTime t) => t.millisecondsSinceEpoch ~/ 1000;

class PhotoHashMemory {
  PhotoHashMemory({required this._store, DateTime Function()? clock})
      : _clock = clock ?? DateTime.now;

  final LocalNoBackupStore _store;
  final DateTime Function() _clock;

  /// The document as last read or written; null: to be read.
  Future<Map<String, _Read>>? _document;

  /// Remembered here and not in the document yet, as far as this engine
  /// knows.
  final Map<String, _Read> _added = {};

  /// Writes go one after the other.
  Future<void> _saving = Future.value();

  /// The document is read again before the next answer: a scan begins, and
  /// the other engine may have written since the last one.
  void reload() => _document = null;

  /// The md5 of [asset]'s original bytes, as they were when a photo with its
  /// id and its dates was read; null when that is not known. Never throws.
  Future<String?> hashOf(LibraryAsset asset) async {
    final dates = libraryDatesOf(asset);
    if (dates == null) return null;
    final read = _added[asset.id] ?? (await (_document ??= _read()))[asset.id];
    return read != null &&
            read.created == dates.created &&
            read.changed == dates.changed
        ? read.md5
        : null;
  }

  /// [asset]'s bytes, whose reading began at [readFrom], have the md5
  /// [hash]. Nothing is remembered of a photo the library does not date, or
  /// of one changed just before ([photoHashSettled]; one dated ahead of the
  /// clock is no different). In the document only after [save].
  void remember(LibraryAsset asset, String hash, {required DateTime readFrom}) {
    final dates = libraryDatesOf(asset);
    if (dates == null || asset.id.isEmpty || !_md5Shape.hasMatch(hash)) return;
    if (_secondsOf(readFrom) - dates.changed <= photoHashSettled.inSeconds) {
      return;
    }
    _added[asset.id] =
        (created: dates.created, changed: dates.changed, md5: hash);
  }

  /// Writes what [remember] added, at the end of a scan: once, whatever the
  /// number of photos, and not at all when the document holds it already. A
  /// write that fails is tried again by the next scan. Never throws.
  Future<void> save() => _saving = _saving.then((_) async {
        if (_added.isNotEmpty) await _write();
      });

  /// Takes the photos past [photoHashesMaxAge] out of the document. [save]
  /// does so only when a photo was read, and none may ever be again: with
  /// Watch Camera Roll switched off, or Photo Coverage opened just once.
  /// Writes nothing when none has to go. Never throws.
  Future<void> prune() => _saving = _saving.then((_) => _write());

  /// [prune] now and at each return to the app, which an iPhone can hold
  /// for weeks. Called once, by the app's own engine (di.dart).
  void pruneWhileOpen() {
    WidgetsBinding.instance.addObserver(_PruneAtReturn(this));
    unawaited(prune());
  }

  Future<void> _write() async {
    final added = Map.of(_added);
    // Over what is there now, not over this engine's older copy of it.
    final stored = await _read();
    final kept = _pruned({...stored, ...added});
    if (!mapEquals(kept, stored)) {
      final landed = await _store.write(
          photoHashesDocument,
          {
            'photos': {
              for (final MapEntry(key: id, value: read) in kept.entries)
                id: [read.created, read.changed, read.md5],
            },
          },
          version: _version);
      if (!landed) return;
    }
    _document = Future.value(kept);
    _added.removeWhere((id, read) => read == added[id]);
  }

  /// [all] without the photos taken before any look-back window or dated
  /// far ahead, and of the rest the [photoHashesKept] taken last.
  Map<String, _Read> _pruned(Map<String, _Read> all) {
    final now = _secondsOf(_clock());
    final kept = [
      for (final entry in all.entries)
        if (now - entry.value.created <= photoHashesMaxAge.inSeconds &&
            entry.value.created - now <= photoHashesFutureSlack.inSeconds)
          entry,
    ];
    if (kept.length > photoHashesKept) {
      kept
        ..sort((a, b) => b.value.created.compareTo(a.value.created))
        ..length = photoHashesKept;
    }
    return Map.fromEntries(kept);
  }

  /// The document's entries, each one that is not whole left out; none when
  /// there is no document, or it cannot be read ([LocalNoBackupStore.read]).
  Future<Map<String, _Read>> _read() async {
    final document = await _store.read(photoHashesDocument, version: _version);
    return {
      if (document['photos'] case final Map<Object?, Object?> photos)
        for (final MapEntry(key: id, value: entry) in photos.entries)
          if (id is String && id.isNotEmpty)
            if (entry case [final int created, final int changed, final String md5]
                when created > 0 && changed > 0 && _md5Shape.hasMatch(md5))
              id: (created: created, changed: changed, md5: md5),
    };
  }
}

class _PruneAtReturn with WidgetsBindingObserver {
  _PruneAtReturn(this._memory);
  final PhotoHashMemory _memory;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_memory.prune());
  }
}
