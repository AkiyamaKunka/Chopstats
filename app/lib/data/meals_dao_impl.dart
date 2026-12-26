/// Sqflite implementation of the [MealsDao] contract (spec §2).
///
/// All pinned decisions (reservation tree, duplicate window, coercions,
/// export shaping) are delegated to the pure functions in meals_logic.dart;
/// this file only does SQL plumbing and transaction boundaries.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;
import 'package:sqflite/sqflite.dart';

import '../core/coerce.dart';
import '../core/contracts.dart';
import '../core/leftover_logic.dart' show allLeftoverPhotosOf;
import '../core/meal_search.dart' show MealName;
import '../core/near_copy.dart';
import '../core/photo_marks.dart';
import '../core/picture_header.dart';
import 'db.dart';
import 'meals_logic.dart';

/// Integration factory: opens the singleton database and returns the DAO.
Future<MealsDao> createMealsDao() async => SqfliteMealsDao(await appDatabase());

/// [createMealsDao] for the app's start, with the launch sweep: any
/// 'processing' ledger row at launch is a crashed run, reclaimed before the
/// services start (spec §2.3 single-process simplification). Both can be
/// done again, so a failure comes as [FoodLogNotOpened], and main.dart
/// offers another try.
Future<MealsDao> openFoodLog() async {
  try {
    final dao = await createMealsDao();
    await dao.reclaimStaleProcessing();
    return dao;
  } catch (e, stack) {
    Error.throwWithStackTrace(
        FoodLogNotOpened(e, storageFull: await noRoomForLog(e)), stack);
  }
}

/// What an import made of a corrected meal of the file that is here already.
enum _Correction { none, taken, differs }

class SqfliteMealsDao
    implements
        MealsDao,
        ActivityLog,
        NearCopyStore,
        PhotoMarkStore,
        InterruptedPhotoStore {
  SqfliteMealsDao(this._db, {DateTime Function()? clock})
      : _clock = clock ?? DateTime.now;

  final Database _db;

  /// Injectable clock so time-window behavior is testable on-device.
  final DateTime Function() _clock;

  // ---------------------------------------------------------------- meals

  @override
  Future<int> saveMeal(Meal meal,
          {IngestionStatus? markStatus, String? ownerStamp}) =>
      saveMealWithOutcome(meal, markStatus: markStatus, ownerStamp: ownerStamp)
          .then((r) => r.id);

  @override
  Future<MealSaveResult> saveMealWithOutcome(Meal meal,
      {IngestionStatus? markStatus, String? ownerStamp}) {
    final hash = normalizeImageHash(meal.imageHash);
    // Spec §2.3: the meal INSERT and the ledger mark are ONE transaction
    // (database.py:158-189, the atomic save).
    return _db.transaction((txn) async {
      // A run that lost its reservation while suspended saves NOTHING —
      // checked inside this transaction, so no reclaim can slip between
      // the check and the insert (see PhotoReservationResult).
      if (ownerStamp != null && hash.isNotEmpty) {
        await _requireHeld(txn, hash, ownerStamp);
      }
      // Spec §2.3 app simplification (3) — the meals-table backstop — is
      // mirrored here at SAVE time, not only in reservePhotoHash. The
      // reservation runs BEFORE the 10–60 s analysis, and that await sits
      // outside any transaction, so an import (Settings ▸ 导入数据, right
      // below 监控相册) can land the exported meal for this very hash in
      // the gap: importJson sees no meals row and inserts one, and skips
      // the exported ledger row because our 'processing' row exists.
      // Without this check the pipeline's saveMeal(markStatus: saved)
      // then inserted a SECOND meal for the hash (2026-10-07). Two meals
      // rows per (chat, hash) is never legitimate; deleteMeal removes the
      // row before tombstoning, so a deliberate re-add still inserts. Only
      // the 'saved' mark takes this path — a null markStatus is a plain
      // insert (the reclaim suite seeds a row beside a stray ledger entry).
      if (hash.isNotEmpty && markStatus == IngestionStatus.saved) {
        final existing = await txn.query('meals',
            columns: const ['id'],
            where: 'chat_id = ? AND image_hash = ?',
            whereArgs: [meal.chatId, hash],
            limit: 1);
        if (existing.isNotEmpty) {
          final existingId = existing.first['id'] as int;
          await _upsertLedger(txn, hash, IngestionStatus.saved,
              mealId: existingId, source: meal.source);
          return (id: existingId, inserted: false);
        }
      }
      final id = await txn.insert('meals', _newRow(meal, hash));
      // Spec §2.2: empty-after-normalization hash → ledger writes skipped.
      if (markStatus != null && hash.isNotEmpty) {
        await _upsertLedger(
          txn,
          hash,
          markStatus,
          // meal_id is set only by the 'saved' mark (spec §2.3 status table).
          mealId: markStatus == IngestionStatus.saved ? id : null,
          source: meal.source,
        );
      }
      return (id: id, inserted: true);
    });
  }

  @override
  Future<List<int>> saveMeals(List<Meal> meals) =>
      _db.transaction((txn) async => [
            for (final meal in meals)
              await txn.insert(
                  'meals', _newRow(meal, normalizeImageHash(meal.imageHash))),
          ]);

  /// [meal] as a new row; [hash] is its normalized image hash.
  static Map<String, Object?> _newRow(Meal meal, String hash) => {
        'chat_id': meal.chatId,
        'date': meal.date,
        'time': meal.time,
        'timestamp': meal.timestamp,
        'source': meal.source,
        'image_hash': hash,
        'file_id': meal.fileId,
        // Spec §2.2: analysis is stored as JSON text (json.dumps parity).
        // finiteAnalysis: jsonEncode throws on NaN/Infinity (Python's
        // json.dumps doesn't) — a model reply carrying 1e400 must save
        // with the safeNumber fallback, not silently drop the meal.
        'analysis': jsonEncode(finiteAnalysis(meal.analysis)),
        'corrected': meal.corrected ? 1 : 0,
      };

  // ------------------------------------------------- compare-and-set (R6a)

  @override
  Future<MealSnapshot?> mealSnapshot(int mealId) async {
    final rows = await _db.query('meals',
        where: 'id = ? AND chat_id = ?',
        whereArgs: [mealId, localChatId],
        limit: 1);
    if (rows.isEmpty) return null;
    final row = rows.first;
    final meal = mealFromRow(row);
    // The column is TEXT NOT NULL (TEXT affinity stores any number as
    // text), so a String is what comes back; anything else stringified
    // simply never compares equal — the write fails closed.
    final raw = row['analysis'];
    return (
      meal: meal,
      rawAnalysis: raw is String ? raw : '$raw',
      corrected: meal.corrected,
    );
  }

  /// The row a compare-and-set may still write: this meal, its analysis
  /// column exactly the text the writer read.
  static const String _unchangedWhere =
      'id = ? AND chat_id = ? AND analysis = ?';

  @override
  Future<bool> applyAssist(int mealId,
      {required String expectedRaw,
      required Map<String, dynamic> analysis}) async {
    // corrected=0 in the same conditional UPDATE: a meal the user edited
    // is theirs, whatever text it holds. corrected is not in the SET list.
    final updated = await _db.update(
      'meals',
      {'analysis': jsonEncode(finiteAnalysis(analysis))},
      where: '$_unchangedWhere AND IFNULL(corrected, 0) = 0',
      whereArgs: [mealId, localChatId, expectedRaw],
    );
    return updated > 0;
  }

  @override
  Future<bool> updateMealAnalysisIfUnchanged(int mealId,
      {required String expectedRaw,
      required Map<String, dynamic> analysis}) async {
    // Spec §2.4: a correction rewrites the analysis JSON and sets
    // corrected=1 (database.py:567-576).
    final updated = await _db.update(
      'meals',
      {'analysis': jsonEncode(finiteAnalysis(analysis)), 'corrected': 1},
      where: _unchangedWhere,
      whereArgs: [mealId, localChatId, expectedRaw],
    );
    return updated > 0;
  }

  @override
  Future<bool> updateMealFieldsIfUnchanged(int mealId,
      {required String expectedRaw,
      Map<String, dynamic>? analysis,
      String? date,
      String? time}) async {
    final values = <String, Object?>{'corrected': 1};
    if (analysis != null) {
      values['analysis'] = jsonEncode(finiteAnalysis(analysis));
    }
    if (date != null) values['date'] = date;
    if (time != null) values['time'] = time;
    // timestamp is NOT touched: it records when the row was ingested, while
    // date/time are the user-facing meal moment (spec §2.2).
    final updated = await _db.update(
      'meals',
      values,
      where: _unchangedWhere,
      whereArgs: [mealId, localChatId, expectedRaw],
    );
    return updated > 0;
  }

  @override
  Future<void> deleteMeal(int mealId) async {
    // Spec §2.4: delete the row; a non-empty image_hash tombstones the ledger
    // row to status='deleted', meal_id=NULL (database.py:578-597) — this is
    // what stops the §6 backfill scan from resurrecting the photo.
    await _db.transaction((txn) async {
      final rows = await txn.query(
        'meals',
        columns: ['image_hash', 'analysis'],
        where: 'id = ? AND chat_id = ?',
        whereArgs: [mealId, localChatId],
        limit: 1,
      );
      if (rows.isEmpty) return;
      final hash = normalizeImageHash(rows.first['image_hash'] as String?);
      final leftoverPhotos = _leftoverPhotosOf(rows.first['analysis']);
      await txn.delete(
        'meals',
        where: 'id = ? AND chat_id = ?',
        whereArgs: [mealId, localChatId],
      );
      // App-only thumb rides the meal row's lifecycle.
      await txn.delete('meal_thumbs',
          where: 'meal_id = ?', whereArgs: [mealId]);
      if (hash.isNotEmpty) {
        await txn.update(
          'photo_ingestions',
          {'status': IngestionStatus.deleted.name, 'meal_id': null},
          where: 'chat_id = ? AND image_hash = ?',
          whereArgs: [localChatId, hash],
        );
      }
      // App-only: the hashes an EDITED copy of this meal's photo was
      // ledgered under (reservePhotoHash's asset rule) name the meal too.
      // Left 'saved', they would point at a meal that is gone, and refuse
      // a deliberate re-add of that copy as already logged.
      await txn.update(
        'photo_ingestions',
        {'status': IngestionStatus.deleted.name, 'meal_id': null},
        where: 'chat_id = ? AND status = ? AND meal_id = ?',
        whereArgs: [localChatId, IngestionStatus.saved.name, mealId],
      );
      // App-only: a leftover photo deducted from this meal is 'skipped'
      // and named only in the meal's leftover block, which goes with the
      // row. Left 'skipped', Photo Coverage listed it as "not food" and
      // its bulk Analyze again logged the uneaten remains as a meal of
      // their own (h1212 r2leftovers-4). 'deleted' is the user's decision
      // it already is: the scan refuses it, a deliberate pick still
      // reclaims it. Only a 'skipped' row: never another meal's 'saved'
      // photo, a live 'processing' row or a 'failed' one.
      for (final leftoverPhoto in leftoverPhotos) {
        if (leftoverPhoto == hash) continue;
        await txn.update(
          'photo_ingestions',
          {'status': IngestionStatus.deleted.name, 'meal_id': null},
          where: 'chat_id = ? AND image_hash = ? AND status = ?',
          whereArgs: [
            localChatId,
            leftoverPhoto,
            IngestionStatus.skipped.name,
          ],
        );
      }
    });
  }

  /// The leftover photos a stored meal [analysis] records
  /// ([allLeftoverPhotosOf]); none for any other shape. Stored analyses are
  /// untrusted, and an unreadable one must never stop its meal's delete.
  static Set<String> _leftoverPhotosOf(Object? analysis) {
    try {
      return allLeftoverPhotosOf(coerceStoredAnalysis(analysis));
    } catch (_) {
      return const {};
    }
  }

  @override
  Future<List<Meal>> mealsBetween(String startDate, String endDate) async {
    final rows = await _db.query(
      'meals',
      where: 'chat_id = ? AND date >= ? AND date <= ?',
      whereArgs: [localChatId, startDate, endDate],
      orderBy: 'timestamp ASC',
    );
    // Readers get every row (views filter is_food themselves); analysis is
    // coerced per spec §2.2 inside mealFromRow.
    return rows.map(mealFromRow).toList();
  }

  /// Bytes, from an old import, are no clock: one such meal kept every other
  /// one out of Search.
  static String _storedClock(Map<String, Object?> row) =>
      switch (row['time']) {
        final String time => time,
        _ => '',
      };

  /// Meals per page of [_mealPages]: a month is one read, and years of them
  /// leave the event loop room to draw a frame between two pages.
  static const int _mealsPage = 250;

  /// The last read [dayIntakes] started, still under way or done, with what
  /// it was asked for and the change counter it started under. All years of a
  /// long log take a while to decode, and History asks for them at every tap
  /// on its tab, and twice at once when a day's page closes.
  ({String? from, String? to, int change, Future<List<DayIntake>> days})?
      _lastDays;

  @override
  Future<List<DayIntake>> dayIntakes({String? from, String? to}) async {
    for (var read = 1;; read++) {
      final change = await _recordsChange();
      // No counter: nothing says how long an answer holds, so none is shared.
      if (change == null) return _readDayIntakes(from, to);
      var last = _lastDays;
      if (last == null ||
          last.change != change ||
          last.from != from ||
          last.to != to) {
        last = _lastDays = (
          from: from,
          to: to,
          change: change,
          days: _readDayIntakes(from, to),
        );
      }
      final List<DayIntake> days;
      try {
        days = await last.days;
      } catch (_) {
        _lastDays = null; // or Retry would get this answer again
        rethrow;
      }
      // Something was written while the pages were read, and a meal moved to
      // another day meanwhile can be on both days or on neither: read again.
      // Three times at most, as a photo scan can keep writing; the write that
      // came last makes its own screen read again.
      if (read == 3 || change == await _recordsChange()) return days;
    }
  }

  Future<List<DayIntake>> _readDayIntakes(String? from, String? to) async {
    final days = <String, DayIntake>{};
    await for (final page in _mealPages(
        const ['id', 'date', 'time', 'analysis'],
        from: from,
        to: to)) {
      for (final row in page) {
        addToDayIntakes(days, row['date'] as String,
            coerceStoredAnalysis(row['analysis']),
            time: _storedClock(row));
      }
    }
    return List.unmodifiable(days.values);
  }

  /// The meals dated [from]..[to] (null: no bound), a page at a time in
  /// (date, id) order, which idx_chat_date gives without a sort. Each page
  /// starts after the last row of the one before, so a meal added or deleted
  /// meanwhile moves no other meal across a page's edge. [columns] holds the
  /// two it is ordered by.
  Stream<List<Map<String, Object?>>> _mealPages(List<String> columns,
      {String? from, String? to}) async* {
    var date = from ?? '';
    var id = 0;
    while (true) {
      final rows = await _db.query(
        'meals',
        columns: columns,
        where: 'chat_id = ? AND date >= ? AND date <= ? '
            'AND (date > ? OR id > ?)',
        // No bound is the last text there is, not no condition: a date an
        // old import stored as bytes sorts after all text, and no other read
        // returns that row either.
        whereArgs: [localChatId, date, to ?? '\u{10FFFF}', date, id],
        orderBy: 'date, id',
        limit: _mealsPage,
      );
      yield rows;
      if (rows.length < _mealsPage) return;
      date = rows.last['date'] as String;
      id = rows.last['id'] as int;
    }
  }

  /// The last answer of [mealNames] and the change counter it holds for:
  /// Search asks again each time it opens and after every meal looked at.
  (int, List<MealName>)? _lastNames;

  @override
  Future<List<MealName>> mealNames() async {
    for (var read = 1;; read++) {
      final change = await _recordsChange();
      final last = _lastNames;
      if (last != null && last.$1 == change) return [...last.$2];
      // By id: a meal moved to a later day while the pages are read comes
      // twice, and where it was read last is where it is.
      final names = <int, MealName>{};
      await for (final page
          in _mealPages(const ['id', 'date', 'time', 'analysis'])) {
        for (final row in page) {
          final id = row['id'] as int;
          final name = mealNameOf(id, row['date'] as String,
              _storedClock(row), coerceStoredAnalysis(row['analysis']));
          if (name != null) names[id] = name;
        }
      }
      // One moved to an earlier day meanwhile was missed: read again, three
      // times at most, as [dayIntakes].
      if (read == 3 || change == await _recordsChange()) {
        final list = names.values.toList()..sort(MealName.newestFirst);
        if (change != null) _lastNames = (change, list);
        return [...list];
      }
    }
  }

  /// The counter every write to an exported table bumps (db.dart), from any
  /// engine; null when its row is missing.
  Future<int?> _recordsChange() async {
    final rows =
        await _db.query('data_changes', columns: const ['records'], limit: 1);
    return rows.isEmpty ? null : (rows.first['records'] as num?)?.toInt();
  }

  @override
  Future<List<Meal>> recentMeals({int days = 7}) async {
    // Spec §1.2: last N calendar days INCLUDING today, is_food only (Python
    // truthiness), ordered by timestamp ascending (database.py:439-444).
    final now = _clock();
    final rows = await _db.query(
      'meals',
      where: 'chat_id = ? AND date >= ? AND date <= ?',
      whereArgs: [localChatId, windowStartDate(now, days), isoDate(now)],
      orderBy: 'timestamp ASC',
    );
    return rows
        .map(mealFromRow)
        .where((m) => isFoodTruthy(m.analysis['is_food']))
        .toList();
  }

  // ------------------------------------------------------- photo ledger

  @override
  Future<bool> isDuplicatePhoto(String imageHash) async {
    final hash = normalizeImageHash(imageHash);
    if (hash.isEmpty) return false;
    // Spec §2.3 pre-reservation dedup: same hash, a meal from TODAY, within
    // the 5-minute window (telegram_bot.py:2854-2872).
    final now = _clock();
    final rows = await _db.query(
      'meals',
      columns: ['timestamp'],
      where: 'chat_id = ? AND image_hash = ? AND date = ?',
      whereArgs: [localChatId, hash, isoDate(now)],
    );
    return hasDuplicateInWindow(rows, now);
  }

  @override
  Future<PhotoReservationResult> reservePhotoHash(String imageHash,
      {required String source,
      bool reclaimDeliberate = false,
      bool separateMeal = false,
      String assetId = '',
      DateTime? capturedAt}) {
    final hash = normalizeImageHash(imageHash);
    // Spec §2.3 step 1: empty hash → nothing to reserve.
    if (hash.isEmpty) {
      return Future.value((kind: PhotoReservation.reserved, stamp: null));
    }
    // One transaction stands in for the server's row-locked decision tree —
    // sufficient in a single-process app (spec §2.3 app simplification).
    return _db.transaction((txn) async {
      final mealRows = await txn.query(
        'meals',
        columns: ['id'],
        where: 'chat_id = ? AND image_hash = ?',
        whereArgs: [localChatId, hash],
        limit: 1,
      );
      final ledgerRows = await txn.query(
        'photo_ingestions',
        where: 'chat_id = ? AND image_hash = ?',
        whereArgs: [localChatId, hash],
        limit: 1,
      );
      final now = _clock();
      // The run's ownership stamp: exactly what lands in last_seen_at.
      final stamp = now.toIso8601String();
      final ledger = ledgerRows.isEmpty ? null : ledgerRows.first;
      var decision = decideReservation(
        hashEmpty: false,
        mealRowExists: mealRows.isNotEmpty,
        ledgerStatus:
            ledger == null ? null : (ledger['status'] as String?) ?? '',
        ledgerLastSeenAt: ledger == null
            ? null
            : DateTime.tryParse((ledger['last_seen_at'] as String?) ?? ''),
        reclaimDeliberate: reclaimDeliberate,
        now: now,
      );
      // App-only: a DELIBERATE add reclaims an orphan 'saved' row — one
      // that names no meal while no meal has the hash. It cannot mean
      // "already logged". The asset rule's edited-copy rows become exactly
      // that after an export/import (import drops meal_id and re-links by
      // hash only, which the edited copy's hash matches nothing by), so
      // deleting the meal could not free them and a deliberate re-add was
      // refused as "already logged" for a meal that no longer exists.
      // It also reclaims a row that does name a meal once the user asked for
      // a meal of this photo's own: with no meal of the hash, the one named
      // is another file's.
      // Automatic intake stays strict. decideReservation (the server port)
      // is unchanged.
      if (reclaimDeliberate &&
          decision == ReserveDecision.refuse &&
          mealRows.isEmpty &&
          ledger?['status'] == IngestionStatus.saved.name &&
          (separateMeal || ledger?['meal_id'] == null)) {
        decision = ReserveDecision.reclaim;
      }
      // App-only asset rule (see the contract): automatic intake about to
      // take a NEW hash first asks whether the photo's asset already is a
      // meal. Editing a logged photo in Photos changes its bytes, and the
      // next launch's catch-up offered it as a new photo: a second meal,
      // or a leftover cut of the first. Ledgering the new hash for that
      // meal keeps the coverage check counting it as logged.
      if (!reclaimDeliberate &&
          (decision == ReserveDecision.insert ||
              decision == ReserveDecision.reclaim)) {
        final mealId = await _mealOfAsset(txn, assetId, capturedAt);
        if (mealId != null) {
          await _upsertLedger(txn, hash, IngestionStatus.saved,
              mealId: mealId, source: source);
          return (kind: PhotoReservation.claimed, stamp: null);
        }
      }
      switch (decision) {
        case ReserveDecision.allowNoop:
          return (kind: PhotoReservation.reserved, stamp: null);
        case ReserveDecision.refuse:
          return (kind: PhotoReservation.claimed, stamp: null);
        case ReserveDecision.refuseInFlight:
          return (kind: PhotoReservation.inFlight, stamp: null);
        case ReserveDecision.reclaim:
          // database.py:242-254: row → processing, meal_id=NULL,
          // last_seen_at=now, source updated.
          await txn.update(
            'photo_ingestions',
            {
              'status': IngestionStatus.processing.name,
              'meal_id': null,
              'last_seen_at': stamp,
              'source': source,
            },
            where: 'chat_id = ? AND image_hash = ?',
            whereArgs: [localChatId, hash],
          );
          return (kind: PhotoReservation.reserved, stamp: stamp);
        case ReserveDecision.insert:
          // database.py:259-265: fresh reservation.
          await txn.insert('photo_ingestions', {
            'chat_id': localChatId,
            'image_hash': hash,
            'first_seen_at': stamp,
            'last_seen_at': stamp,
            'source': source,
            'status': IngestionStatus.processing.name,
            'meal_id': null,
          });
          return (kind: PhotoReservation.reserved, stamp: stamp);
      }
    });
  }

  /// The meal [assetId] already became, dated within a day of [capturedAt]
  /// (the meal's date is the capture day in the zone the photo was taken
  /// in, which can sit a day off the device's); null when there is none.
  /// idx_chat_date keeps it one small range read.
  Future<int?> _mealOfAsset(
      DatabaseExecutor executor, String assetId, DateTime? capturedAt) async {
    if (assetId.isEmpty || capturedAt == null) return null;
    final c = capturedAt;
    final rows = await executor.query(
      'meals',
      columns: const ['id'],
      where: 'chat_id = ? AND date >= ? AND date <= ? AND file_id = ?',
      whereArgs: [
        localChatId,
        isoDate(DateTime(c.year, c.month, c.day - 1)),
        isoDate(DateTime(c.year, c.month, c.day + 1)),
        assetId,
      ],
      orderBy: 'id ASC',
      limit: 1,
    );
    return rows.isEmpty ? null : (rows.first['id'] as num).toInt();
  }

  @override
  Future<void> markPhotoHash(String imageHash, IngestionStatus status,
      {int? mealId, String? ownerStamp}) async {
    final hash = normalizeImageHash(imageHash);
    if (hash.isEmpty) return; // spec §2.2: no hash → ledger no-op
    if (ownerStamp == null) {
      await _upsertLedger(_db, hash, status, mealId: mealId);
      return;
    }
    final updated =
        await _settleHeld(_db, hash, status, ownerStamp, mealId: mealId);
    if (updated == 0) throw const ReservationLost();
  }

  /// Settles the 'processing' row [stamp] still holds as [status], in ONE
  /// conditional UPDATE (the check and the write cannot be split); the rows
  /// written, 0 when the reservation is lost. A 'skipped' or 'failed'
  /// verdict yields to a meal of the photo that is here by now: an import
  /// that landed while the photo was analyzed brought the other phone's
  /// meal, and the meal outranks the verdict, as importJson's repair and
  /// the meals-table backstop of reservePhotoHash read it. Without this the
  /// row stayed (failed or skipped, no meal) beside the meal on Today until
  /// some later import (h1213 r3db-1 review).
  ///
  /// A 'saved' verdict yields the other way: the meal [mealId] it names can
  /// have been deleted since it was found. [deleteMeal] could not see this
  /// row yet, and left 'saved' it would call the photo logged for good, so
  /// it is written as deleteMeal leaves the rows of its meal.
  Future<int> _settleHeld(DatabaseExecutor executor, String hash,
      IngestionStatus status, String stamp, {int? mealId, DateTime? at}) {
    final held = [localChatId, hash, IngestionStatus.processing.name, stamp];
    final now = (at ?? _clock()).toIso8601String();
    if (status == IngestionStatus.saved && mealId != null) {
      const named = 'SELECT id FROM meals WHERE id = ? AND chat_id = ?';
      return executor.rawUpdate(
          'UPDATE photo_ingestions SET '
          'status = CASE WHEN EXISTS ($named) THEN ? ELSE ? END, '
          'meal_id = ($named), last_seen_at = ? '
          'WHERE $_heldWhere',
          [
            mealId, localChatId, status.name, IngestionStatus.deleted.name, //
            mealId, localChatId, now, ...held,
          ]);
    }
    if (status != IngestionStatus.skipped && status != IngestionStatus.failed) {
      return executor.update('photo_ingestions',
          {'status': status.name, 'meal_id': mealId, 'last_seen_at': now},
          where: _heldWhere, whereArgs: held);
    }
    return executor.rawUpdate(
        'UPDATE photo_ingestions SET '
        'status = CASE WHEN EXISTS ($_mealOfRow) THEN ? ELSE ? END, '
        'meal_id = IFNULL(($_mealOfRow ORDER BY m.id LIMIT 1), ?), '
        'last_seen_at = ? '
        'WHERE $_heldWhere',
        [IngestionStatus.saved.name, status.name, mealId, now, ...held]);
  }

  /// The meals of the photo_ingestions row being updated (same chat_id
  /// and image_hash), for a correlated subquery.
  static const String _mealOfRow = 'SELECT m.id FROM meals m '
      'WHERE m.chat_id = photo_ingestions.chat_id '
      'AND m.image_hash = photo_ingestions.image_hash';

  @override
  Future<bool> applyLeftoverVerdict(
      String imageHash, int mealId, Map<String, dynamic> analysis,
      {String? ownerStamp, String? expectedRaw}) async {
    final hash = normalizeImageHash(imageHash);
    try {
      await _leftoverVerdict(hash, mealId, analysis,
          ownerStamp: ownerStamp, expectedRaw: expectedRaw);
      return true;
    } on _MealChanged {
      return false;
    }
  }

  Future<void> _leftoverVerdict(
      String hash, int mealId, Map<String, dynamic> analysis,
      {String? ownerStamp, String? expectedRaw}) {
    return _db.transaction((txn) async {
      if (hash.isNotEmpty && ownerStamp == null) {
        await _upsertLedger(txn, hash, IngestionStatus.skipped);
      } else if (hash.isNotEmpty && ownerStamp != null) {
        // The same settle as markPhotoHash, inside this transaction: a
        // meal of the photo that an import brought meanwhile outranks the
        // tombstone (h1213 r4regress-2), a lost row cuts nothing, and a
        // failed meal update rolls the settle back.
        final updated = await _settleHeld(
            txn, hash, IngestionStatus.skipped, ownerStamp);
        if (updated == 0) throw const ReservationLost();
      }
      // After the stamp check: a photo that is no longer ours drops its
      // verdict (ReservationLost) whatever happened to the meal.
      final cut = await txn.update(
        'meals',
        {'analysis': jsonEncode(finiteAnalysis(analysis)), 'corrected': 1},
        where: expectedRaw == null ? 'id = ? AND chat_id = ?' : _unchangedWhere,
        whereArgs: [mealId, localChatId, ?expectedRaw],
      );
      // The meal changed since the caller read it: throwing rolls the
      // tombstone back with it, so the photo stays held for the re-based
      // retry.
      if (expectedRaw != null && cut == 0) throw const _MealChanged();
    });
  }

  @override
  Future<int> reofferUnsavedVerdicts({required String source}) => _db.delete(
        'photo_ingestions',
        where: 'chat_id = ? AND source = ? AND status IN (?, ?)',
        whereArgs: [
          localChatId,
          source,
          IngestionStatus.skipped.name,
          IngestionStatus.failed.name,
        ],
      );

  @override
  Future<void> releasePhotoHash(String imageHash, {String? ownerStamp}) async {
    final hash = normalizeImageHash(imageHash);
    if (hash.isEmpty) return;
    // Spec §2.3: release deletes ONLY rows still in 'processing'
    // (database.py:304-315) — never a saved/skipped/failed/deleted record.
    // With a stamp, only OUR processing row: a run that woke up after
    // another reclaimed the photo must not delete that run's live row.
    if (ownerStamp == null) {
      await _releaseProcessing(
          'chat_id = ? AND image_hash = ? AND status = ?',
          [localChatId, hash, IngestionStatus.processing.name]);
      return;
    }
    final released = await _releaseProcessing(_heldWhere,
        [localChatId, hash, IngestionStatus.processing.name, ownerStamp]);
    if (released == 0) throw const ReservationLost();
  }

  /// Releases the 'processing' rows [where] matches (it must match only
  /// 'processing' rows), in one transaction; the rows released. A row
  /// whose photo has a meal here by then is not deleted but settled
  /// 'saved' naming that meal, as [_settleHeld] settles a verdict: an
  /// import that landed while the photo was held brought the other phone's
  /// meal and skipped the file's own ledger row (ours was there). Deleted,
  /// that meal had no ledger row: Photo Coverage listed a photo on Today
  /// as not logged, and once the meal was deleted nothing tombstoned the
  /// photo, so the scan logged it again (h1213 r4regress review).
  Future<int> _releaseProcessing(String where, List<Object?> whereArgs) {
    return _db.transaction((txn) async {
      final kept = await txn.rawUpdate(
          'UPDATE photo_ingestions SET status = ?, '
          'meal_id = ($_mealOfRow ORDER BY m.id LIMIT 1), '
          'last_seen_at = ? '
          'WHERE $where AND EXISTS ($_mealOfRow)',
          [
            IngestionStatus.saved.name,
            _clock().toIso8601String(),
            ...whereArgs,
          ]);
      final deleted = await txn.delete('photo_ingestions',
          where: where, whereArgs: whereArgs);
      return kept + deleted;
    });
  }

  /// The ledger row a reservation stamp still holds: 'processing', and
  /// last_seen_at exactly as reservePhotoHash wrote it (every other write
  /// to the row restamps it).
  static const String _heldWhere =
      'chat_id = ? AND image_hash = ? AND status = ? AND last_seen_at = ?';

  Future<void> _requireHeld(
      DatabaseExecutor executor, String hash, String stamp) async {
    final rows = await executor.query('photo_ingestions',
        columns: const ['1'],
        where: _heldWhere,
        whereArgs: [localChatId, hash, IngestionStatus.processing.name, stamp],
        limit: 1);
    if (rows.isEmpty) throw const ReservationLost();
  }

  /// An automatic 'processing' row younger than this may belong to a LIVE
  /// run in the other isolate (the periodic background job vs. the
  /// foreground app) — sweeping it would double-analyze and double-log the
  /// photo. (A deliberate row is the app engine's own: a younger one is
  /// released at once, see [reclaimStaleProcessing].) Worst-case
  /// legitimate hold is ~15.3 min (ServerAnalyzer: 3 attempts × its 5-min
  /// deadline + backoffs). Warm paths reclaim on their own after
  /// appProcessingStaleAge (meals_logic.dart).
  ///
  /// Deliberately SHORTER than that 30 min: this sweep runs only when the
  /// main engine cold-launches, so every row it sees is either an orphan
  /// (the common case — iOS ends a background grant mid-analysis, and
  /// waiting 30 min would park the photo the owner just shot) or a
  /// headless background run that was suspended, or whose wall clock
  /// jumped forward, past 20 min. Sweeping that live run is safe since
  /// 2026-10-12: the row no longer matches the swept run's ownership stamp,
  /// so it drops its verdict (ReservationLost) and the photo is analyzed
  /// once more by whoever reserves it next — one redundant upload, never a
  /// second meal or a second announcement.
  static const Duration staleProcessingAge = Duration(minutes: 20);

  @override
  Future<void> reclaimStaleProcessing() async {
    // Spec §2.3 app simplification, adjusted for two realities the server
    // never had: (1) EMUI-class OSes routinely kill the process mid-
    // analysis, and (2) a background isolate may hold live reservations
    // while this launch sweep runs. Only rows stale for [staleProcessingAge]
    // are touched, but for the app engine's own deliberate rows (below).
    // AUTOMATED-watch rows are RELEASED (deleted) so the next
    // scan re-offers the photo — marking them 'failed' silently dropped
    // every interrupted photo forever (watch intake never reclaims failed;
    // observed live 2026-07-23: three of the user's photos burned this way).
    // A row whose photo has a meal here by now (an import landed it while
    // the photo was held) is settled 'saved' naming that meal by all three
    // writes below, never released or failed ([_releaseProcessing]).
    final cutoff =
        _clock().subtract(staleProcessingAge).toIso8601String();
    await _releaseProcessing(
      'chat_id = ? AND status = ? AND source = ? AND last_seen_at < ?',
      [
        localChatId,
        IngestionStatus.processing.name,
        MealSource.appWatch,
        cutoff,
      ],
    );
    // DELIBERATE (app_photo) rows younger than that are RELEASED too (Q1,
    // Q9; review 2026-11-20). Only the app's engine reserves those (the
    // background run takes automatic photos only), and this sweep runs as
    // that engine starts, so the run that held one is gone: Back finished
    // its activity, or Android or iOS stopped its process, mid-analysis.
    // Left 'processing' it answered "still being analyzed" to every
    // deliberate add for half an hour (appProcessingStaleAge), and a
    // shared photo whose copy the share intake kept (it deletes a copy
    // only once its photo is settled) came back at this start only to be
    // told so. Released, not failed: 'failed' is settled for the automatic
    // intake, so a pick (or an iPhone share, whose copy is gone) killed
    // mid-analysis and reopened minutes later was never logged by Watch
    // Camera Roll, which reclaimed the row once stale while it stayed
    // 'processing' (2026-10-12: a run killed mid-analysis does not park
    // the photo). Released, it goes to whoever offers it next: the kept
    // share copy, a share again, or, for a photo in the phone's library, a
    // pick again and the launch catch-up. A run that was in fact alive
    // loses its row (ReservationLost): a deliberate one settles the
    // verdict it holds once more under a fresh reservation, with no second
    // upload, unless the photo is saved or held by another run by then
    // (PhotoPipeline._afterLost); never a second meal.
    await _releaseProcessing(
      'chat_id = ? AND status = ? AND source = ? AND last_seen_at >= ?',
      [
        localChatId,
        IngestionStatus.processing.name,
        MealSource.appPhoto,
        cutoff,
      ],
    );
    // Older DELIBERATE rows (picker/share) keep the spec behavior: mark
    // 'failed' so the user-visible retry path owns them. A deliberate add
    // reclaims a failed row, so a shared photo whose copy was kept, offered
    // again by the start-up sweep, still goes through (Q1, Q9). One whose
    // copy is gone waits for a share or pick again, or for Photo
    // Coverage's retry if it is also in the phone's library (not in the
    // Play build). One shared from another app (a chat app, a browser)
    // usually is not: only sharing it again logs it, and nothing says so.
    // A photo with a meal here is 'saved' for it instead, as _settleHeld
    // settles a held 'failed': left failed, Coverage listed it under
    // Failed, and its Retry was refused as already logged.
    await _db.rawUpdate(
        'UPDATE photo_ingestions SET '
        'status = CASE WHEN EXISTS ($_mealOfRow) THEN ? ELSE ? END, '
        'meal_id = ($_mealOfRow ORDER BY m.id LIMIT 1), '
        'last_seen_at = ? '
        'WHERE chat_id = ? AND status = ? AND last_seen_at < ?',
        [
          IngestionStatus.saved.name,
          IngestionStatus.failed.name,
          _clock().toIso8601String(),
          localChatId,
          IngestionStatus.processing.name,
          cutoff,
        ]);
    // The near-copy rule's rows past their 45 days (core/near_copy.dart),
    // whatever Skip near-copy photos says: off, no claim deletes them.
    await _pruneNearCopies(_db);
  }

  @override
  Future<void> releaseInterrupted(DateTime before) => _releaseProcessing(
        'chat_id = ? AND status = ? AND source = ? AND last_seen_at < ?',
        [
          localChatId,
          IngestionStatus.processing.name,
          MealSource.appWatch,
          before.toIso8601String(),
        ],
      );

  /// Shared ledger upsert: UPDATE the (chat_id, image_hash) row; if absent,
  /// INSERT it. Runs on a [DatabaseExecutor] so saveMeal can call it inside
  /// its transaction. A null [mealId] clears the column (tombstone rule).
  Future<void> _upsertLedger(
    DatabaseExecutor executor,
    String hash,
    IngestionStatus status, {
    int? mealId,
    String? source,
  }) async {
    final now = _clock().toIso8601String();
    final updated = await executor.update(
      'photo_ingestions',
      {
        'status': status.name,
        'meal_id': mealId,
        'last_seen_at': now,
        'source': ?source,
      },
      where: 'chat_id = ? AND image_hash = ?',
      whereArgs: [localChatId, hash],
    );
    if (updated == 0) {
      await executor.insert('photo_ingestions', {
        'chat_id': localChatId,
        'image_hash': hash,
        'first_seen_at': now,
        'last_seen_at': now,
        'source': source,
        'status': status.name,
        'meal_id': mealId,
      });
    }
  }

  // --------------------------------------------------------- near-copies

  /// Rows of near_copy_photos of photos taken more than [nearCopyKeep]
  /// before now go: at each claim, and at each launch whatever the switch
  /// says ([reclaimStaleProcessing]): with Skip near-copy photos or Watch
  /// Camera Roll off no claim runs, and the 45 days the policy promises
  /// must hold all the same (review, 2026-11-30).
  Future<void> _pruneNearCopies(DatabaseExecutor executor) =>
      executor.delete('near_copy_photos',
          where: 'chat_id = ? AND taken_ms < ?',
          whereArgs: [
            localChatId,
            _clock().subtract(nearCopyKeep).millisecondsSinceEpoch
          ]);

  /// The rows within [nearCopyWindow] of [takenAt] other than [hash],
  /// nearest in time first, each with its state read from the ledger row
  /// beside it. A live near-copy (its row names its original, and its own
  /// ledger row still says 'skipped') stands for that original: its state
  /// is read from the original's ledger row and claim, and its meal from
  /// the original's ledger row. Read from its own 'skipped' row, it was a
  /// verdict even when the original had none any more (let go after a
  /// deliberate try failed): that original, offered again, became a
  /// near-copy of itself, and a third shot one of a photo with no verdict
  /// (bug hunt 2026-12-12). A row whose photo is no near-copy any more
  /// stands for itself. idx_near_copy_photos_taken keeps it one small
  /// range read.
  Future<List<NearCopyNeighbour>> _nearNeighbours(
      DatabaseExecutor executor, String hash, DateTime takenAt) async {
    final at = takenAt.millisecondsSinceEpoch;
    final span = nearCopyWindow.inMilliseconds;
    final rows = await executor.rawQuery(
        'SELECT p.image_hash, p.asset_id, p.taken_ms, p.claimed_ms, '
        'p.copy_of, i.status AS ledger_status, '
        'i.meal_id AS ledger_meal_id, i.last_seen_at AS ledger_seen, '
        'o.status AS original_status, o.meal_id AS original_meal_id, '
        'o.last_seen_at AS original_seen, '
        'c.claimed_ms AS original_claimed_ms '
        'FROM near_copy_photos p LEFT JOIN photo_ingestions i '
        'ON i.chat_id = p.chat_id AND i.image_hash = p.image_hash '
        'LEFT JOIN photo_ingestions o '
        'ON o.chat_id = p.chat_id AND o.image_hash = p.copy_of '
        'LEFT JOIN near_copy_photos c '
        'ON c.chat_id = p.chat_id AND c.image_hash = p.copy_of '
        'WHERE p.chat_id = ? AND p.taken_ms >= ? AND p.taken_ms <= ? '
        'AND p.image_hash != ?',
        [localChatId, at - span, at + span, hash]);
    final now = _clock();
    // An unknown status (a foreign import, a later version) reads as
    // processing, as photoStatus reads it: "in flight, do not touch".
    IngestionStatus? statusOf(Object? raw) => raw is! String
        ? null
        : IngestionStatus.values.where((v) => v.name == raw).firstOrNull ??
            IngestionStatus.processing;
    final out = <NearCopyNeighbour>[];
    for (final row in rows) {
      final own = statusOf(row['ledger_status']);
      final claimedMs = (row['claimed_ms'] as num?)?.toInt() ?? 0;
      final copyOf = own == IngestionStatus.skipped
          ? row['copy_of'] as String?
          : null;
      final live = copyOf != null;
      final status = live ? statusOf(row['original_status']) : own;
      final state = nearCopyStateOf(
          ledger: status,
          ledgerSeenAt: DateTime.tryParse(
              (row[live ? 'original_seen' : 'ledger_seen'] as String?) ?? ''),
          claimedAt: DateTime.fromMillisecondsSinceEpoch(live
              ? (row['original_claimed_ms'] as num?)?.toInt() ?? claimedMs
              : claimedMs),
          now: now,
          processingStaleAge: appProcessingStaleAge);
      final int? mealId = status == IngestionStatus.saved
          ? (row[live ? 'original_meal_id' : 'ledger_meal_id'] as num?)
              ?.toInt()
          : null;
      out.add(NearCopyNeighbour(
          imageHash: row['image_hash'] as String,
          assetId: (row['asset_id'] as String?) ?? '',
          takenAt: DateTime.fromMillisecondsSinceEpoch(
              (row['taken_ms'] as num).toInt()),
          claimedAt: DateTime.fromMillisecondsSinceEpoch(claimedMs),
          state: state,
          copyOf: copyOf,
          mealId: mealId));
    }
    out.sort((a, b) => (a.takenAt.millisecondsSinceEpoch - at)
        .abs()
        .compareTo((b.takenAt.millisecondsSinceEpoch - at).abs()));
    return out;
  }

  @override
  Future<List<NearCopyNeighbour>> nearCopyNeighbours(
      String imageHash, DateTime takenAt) {
    final hash = normalizeImageHash(imageHash);
    return _nearNeighbours(_db, hash, takenAt);
  }

  @override
  Future<NearCopyDecision> claimNearCopy(NearCopyClaim claim) {
    final hash = normalizeImageHash(claim.imageHash);
    if (hash.isEmpty) return Future.value(nearCopySend);
    return _db.transaction((txn) async {
      final stamp = claim.ownerStamp;
      if (stamp != null) await _requireHeld(txn, hash, stamp);
      final now = _clock();
      await _pruneNearCopies(txn);
      final decision = claim.deliberate
          ? nearCopySend
          : decideNearCopy(
              hash,
              await _nearNeighbours(txn, hash, claim.takenAt),
              claim.looksNear);
      if (decision.action == NearCopyAction.wait) return decision;
      final copy = decision.action == NearCopyAction.copy;
      // Tried before, without an answer: its near-copies wait from its first
      // try (nearCopyWaitLimit), or a photo that is never answered would
      // hold them back for good. One the user picks again starts over.
      final tried = claim.deliberate || copy
          ? const <Map<String, Object?>>[]
          : await txn.query('near_copy_photos',
              columns: ['claimed_ms'],
              where: 'chat_id = ? AND image_hash = ? AND copy_of IS NULL',
              whereArgs: [localChatId, hash]);
      await txn.insert(
          'near_copy_photos',
          {
            'chat_id': localChatId,
            'image_hash': hash,
            'asset_id': claim.assetId,
            'taken_ms': claim.takenAt.millisecondsSinceEpoch,
            'claimed_ms': tried.firstOrNull?['claimed_ms'] ??
                now.millisecondsSinceEpoch,
            'copy_of': copy ? decision.of : null,
          },
          conflictAlgorithm: ConflictAlgorithm.replace);
      if (copy) {
        // Settled like any verdict, in this transaction: 'skipped', so no
        // engine checks the photo again; a deliberate add still reclaims
        // it (Log as a separate meal). A meal of the photo that an import
        // brought meanwhile outranks it ([_settleHeld]).
        if (stamp == null) {
          await _upsertLedger(txn, hash, IngestionStatus.skipped);
        } else {
          final updated =
              await _settleHeld(txn, hash, IngestionStatus.skipped, stamp,
                  at: now);
          if (updated == 0) throw const ReservationLost();
        }
      }
      return decision;
    });
  }

  /// A live near-copy: a row naming its original whose own ledger row
  /// still says 'skipped' (a deliberate add reclaims it, and its claim
  /// rewrites the row as no near-copy).
  static const String _liveCopy =
      'p.copy_of IS NOT NULL AND i.status = ?';

  @override
  Future<List<NearCopyPhoto>> nearCopiesOfMeal(int mealId) async {
    // The meal is read from the original's ledger row, not kept: deleted
    // and logged again, the photo's meal has a new id, and its near-copies
    // follow it. One entry per library photo, none for a photo of which a
    // row is no live near-copy any more (logged as a separate meal under
    // the md5 of an edit made since).
    final rows = await _db.rawQuery(
        'SELECT p.asset_id, MIN(p.image_hash) AS image_hash, '
        'MIN(p.taken_ms) AS taken_ms '
        'FROM near_copy_photos p JOIN photo_ingestions i '
        'ON i.chat_id = p.chat_id AND i.image_hash = p.image_hash '
        'JOIN photo_ingestions o '
        'ON o.chat_id = p.chat_id AND o.image_hash = p.copy_of '
        'WHERE p.chat_id = ? AND $_liveCopy AND o.status = ? AND o.meal_id = ? '
        'AND NOT EXISTS (SELECT 1 FROM near_copy_photos q '
        'LEFT JOIN photo_ingestions j '
        'ON j.chat_id = q.chat_id AND j.image_hash = q.image_hash '
        'WHERE q.chat_id = p.chat_id AND q.asset_id = p.asset_id '
        'AND (q.copy_of IS NULL OR j.status IS NULL OR j.status != ?)) '
        'GROUP BY p.asset_id ORDER BY MIN(p.taken_ms) ASC',
        [
          localChatId,
          IngestionStatus.skipped.name,
          IngestionStatus.saved.name,
          mealId,
          IngestionStatus.skipped.name,
        ]);
    return [
      for (final row in rows)
        NearCopyPhoto(
            imageHash: row['image_hash'] as String,
            assetId: (row['asset_id'] as String?) ?? '',
            takenAt: DateTime.fromMillisecondsSinceEpoch(
                (row['taken_ms'] as num).toInt())),
    ];
  }

  @override
  Future<String?> nearCopyOriginalOf(String imageHash) async {
    final hash = normalizeImageHash(imageHash);
    if (hash.isEmpty) return null;
    final rows = await _db.rawQuery(
        'SELECT p.copy_of FROM near_copy_photos p JOIN photo_ingestions i '
        'ON i.chat_id = p.chat_id AND i.image_hash = p.image_hash '
        'WHERE p.chat_id = ? AND p.image_hash = ? AND $_liveCopy LIMIT 1',
        [localChatId, hash, IngestionStatus.skipped.name]);
    return rows.isEmpty ? null : rows.first['copy_of'] as String?;
  }

  @override
  Future<Set<String>> settledAssetIds(List<String> assetIds) async {
    final settled = <String>{};
    const chunk = 500; // as [loggedAssetIds]
    for (var i = 0; i < assetIds.length; i += chunk) {
      final part = assetIds.sublist(
          i, i + chunk < assetIds.length ? i + chunk : assetIds.length);
      final rows = await _db.rawQuery(
          'SELECT DISTINCT p.asset_id FROM near_copy_photos p '
          'JOIN photo_ingestions i '
          'ON i.chat_id = p.chat_id AND i.image_hash = p.image_hash '
          'WHERE p.chat_id = ? AND i.status IN (?, ?, ?, ?) '
          'AND p.asset_id IN (${List.filled(part.length, '?').join(',')})',
          [
            localChatId,
            IngestionStatus.saved.name,
            IngestionStatus.skipped.name,
            IngestionStatus.failed.name,
            IngestionStatus.deleted.name,
            ...part,
          ]);
      settled.addAll([for (final row in rows) row['asset_id'] as String]);
    }
    return settled;
  }

  // --------------------------------------------------------- photo marks

  /// A meal that names the photo answers first (the lowest id, as
  /// [_mealOfAsset]), then the photo's newest near_copy_photos row, read
  /// with the ledger's rows for it and for the photo it copies. Chunked
  /// under SQLite's bound-parameter limit, as [loggedAssetIds].
  @override
  Future<Map<String, PhotoMark>> photoMarks(
      Map<String, DateTime> takenAtById) async {
    final ids = [
      for (final id in takenAtById.keys)
        if (id.isNotEmpty) id,
    ];
    final now = _clock();
    final marks = <String, PhotoMark>{};
    // The photos with nothing to log on them, by the md5 of the photo that
    // says so: a meal may still call it its leftovers.
    final skipped = <String, String>{};
    const chunk = 500;
    for (var i = 0; i < ids.length; i += chunk) {
      final part =
          ids.sublist(i, i + chunk < ids.length ? i + chunk : ids.length);
      final among = 'IN (${List.filled(part.length, '?').join(',')})';
      final meals = await _db.query(
        'meals',
        columns: const ['id', 'file_id', 'date'],
        where: 'chat_id = ? AND file_id $among',
        whereArgs: [localChatId, ...part],
        orderBy: 'id ASC',
      );
      for (final row in meals) {
        final id = row['file_id'] as String;
        if (!marks.containsKey(id) &&
            _isThePhoto(id, '${row['date']}', takenAtById[id]!)) {
          marks[id] = PhotoMark(PhotoMarkKind.logged,
              mealId: (row['id'] as num).toInt());
        }
      }
      // The meals are joined, not only their ids: a ledger row can name one
      // that is gone.
      final sent = await _db.rawQuery(
          'SELECT p.asset_id, p.image_hash, p.taken_ms, p.copy_of, '
          'i.status, i.last_seen_at, m.id AS meal_id, '
          'm.image_hash AS meal_hash, '
          'o.status AS original_status, n.id AS original_meal_id '
          'FROM near_copy_photos p LEFT JOIN photo_ingestions i '
          'ON i.chat_id = p.chat_id AND i.image_hash = p.image_hash '
          'LEFT JOIN meals m ON m.id = i.meal_id '
          'LEFT JOIN photo_ingestions o '
          'ON o.chat_id = p.chat_id AND o.image_hash = p.copy_of '
          'LEFT JOIN meals n ON n.id = o.meal_id '
          'WHERE p.chat_id = ? AND p.asset_id $among '
          'ORDER BY p.claimed_ms DESC',
          [localChatId, ...part]);
      final read = <String>{};
      for (final row in sent) {
        final id = row['asset_id'] as String;
        if (!read.add(id) || marks.containsKey(id)) continue;
        final day = isoDate(DateTime.fromMillisecondsSinceEpoch(
            (row['taken_ms'] as num).toInt()));
        if (!_isThePhoto(id, day, takenAtById[id]!)) continue;
        final copyOf = row['copy_of'] as String?;
        switch (_statusNamed(row['status'])) {
          case IngestionStatus.saved:
            // By the meal of another file when that has another md5: this one
            // has no meal of its own (photo_pipeline.dart otherFileReason).
            if (row['meal_id'] case final num meal) {
              marks[id] = PhotoMark(
                  row['meal_hash'] == row['image_hash']
                      ? PhotoMarkKind.logged
                      : PhotoMarkKind.nearCopy,
                  mealId: meal.toInt());
            }
          case IngestionStatus.skipped when copyOf == null:
            skipped[id] = row['image_hash'] as String;
          case IngestionStatus.skipped:
            switch (_statusNamed(row['original_status'])) {
              case IngestionStatus.saved:
                if (row['original_meal_id'] case final num meal) {
                  marks[id] =
                      PhotoMark(PhotoMarkKind.nearCopy, mealId: meal.toInt());
                }
              case IngestionStatus.skipped:
                skipped[id] = copyOf!;
              default: // the copy itself was never tried
            }
          case IngestionStatus.failed:
            marks[id] = const PhotoMark(PhotoMarkKind.failed);
          case IngestionStatus.processing:
            final seen = DateTime.tryParse('${row['last_seen_at']}');
            // As decideReservation reads it: an older row is a run that is
            // gone.
            if (seen != null &&
                now.difference(seen).abs() <= appProcessingStaleAge) {
              marks[id] = const PhotoMark(PhotoMarkKind.analyzing);
            }
          default: // deleted by the user, or let go
        }
      }
    }
    if (skipped.isEmpty) return marks;
    final first = [for (final id in skipped.keys) takenAtById[id]!]
        .reduce((a, b) => a.isBefore(b) ? a : b);
    final leftovers = await _leftoverPhotosFrom(
        isoDate(DateTime(first.year, first.month, first.day - 1)));
    return {
      ...marks,
      for (final MapEntry(key: id, value: hash) in skipped.entries)
        id: PhotoMark(leftovers.contains(hash)
            ? PhotoMarkKind.leftovers
            : PhotoMarkKind.noFood),
    };
  }

  /// Whether a row dated [day] about the library photo [assetId] is about
  /// the one taken at [takenAt]. An iPhone's id names one photo for good.
  /// Android's are small numbers that repeat on another phone, and a
  /// restored backup brings the old phone's: there the row counts only
  /// within a day of the photo, as in [_mealOfAsset].
  static bool _isThePhoto(String assetId, String day, DateTime takenAt) {
    if (int.tryParse(assetId) == null) return true;
    final t = takenAt;
    return day.compareTo(isoDate(DateTime(t.year, t.month, t.day - 1))) >= 0 &&
        day.compareTo(isoDate(DateTime(t.year, t.month, t.day + 1))) <= 0;
  }

  static IngestionStatus? _statusNamed(Object? raw) =>
      IngestionStatus.values.asNameMap()[raw];

  /// The leftover photos the meals dated [from] or later record, by md5
  /// ([_leftoverPhotosOf]). The LIKE only narrows the rows to decode.
  Future<Set<String>> _leftoverPhotosFrom(String from) async {
    final rows = await _db.query(
      'meals',
      columns: const ['analysis'],
      where: "chat_id = ? AND date >= ? AND analysis LIKE '%leftover_photo%'",
      whereArgs: [localChatId, from],
    );
    return {for (final row in rows) ..._leftoverPhotosOf(row['analysis'])};
  }

  // ------------------------------------------------------------- fitness

  @override
  Future<void> saveBodyWeight(String date, double kg,
      {String source = 'nl'}) async {
    // Spec §7.1/§4.7: one canonical weigh-in per user-local day; a re-log
    // overwrites the day's row (database.py:744-762). Source: 'nl' from
    // the executor (spec §4.7), 'manual' from the Body page (§9 — the
    // server's weigh-ins only ever arrive through chat).
    await _saveBodyDay('body_weight', date, {
      'weight_kg': kg,
      'source': source,
    });
  }

  /// Writes [values] to the row of [date] in [table] (body_weight or
  /// body_measurements, one row a day): an UPDATE, which leaves the row's
  /// id and note alone, and an INSERT when the day has no row yet, in one
  /// transaction. INSERT … ON CONFLICT DO UPDATE would say it in one
  /// statement, but SQLite knows that only since 3.24, and Android 7 to 10
  /// bring 3.9 to 3.22 (test/data/old_sqlite_test.dart).
  Future<void> _saveBodyDay(
      String table, String date, Map<String, Object?> values) async {
    final row = {...values, 'logged_at': _clock().toIso8601String()};
    await _db.transaction((txn) async {
      final updated = await txn.update(table, row,
          where: 'chat_id = ? AND date = ?', whereArgs: [localChatId, date]);
      if (updated > 0) return;
      await txn.insert(
          table, {'chat_id': localChatId, 'date': date, 'note': '', ...row});
    });
  }

  @override
  Future<List<WeightEntry>> listBodyWeights(
      String startDate, String endDate) async {
    final rows = await _db.query('body_weight',
        where: 'chat_id = ? AND date >= ? AND date <= ?',
        whereArgs: [localChatId, startDate, endDate],
        orderBy: 'date ASC');
    return [
      for (final r in rows)
        // A weight that is not a number (text such as '72.4 kg' an import
        // before 2026-12-12 could store) leaves its day out: the cast
        // threw, and the whole Body tab showed its load error.
        if (r['weight_kg'] case final num kg)
          WeightEntry(r['date'] as String, kg.toDouble(),
              source: (r['source'] as String?) ?? 'manual'),
    ];
  }

  @override
  Future<void> deleteBodyWeight(String date) async {
    await _db.delete('body_weight',
        where: 'chat_id = ? AND date = ?', whereArgs: [localChatId, date]);
  }

  @override
  Future<void> saveBodyMeasurements(String date,
      {double? waistCm, double? chestCm, double? hipCm}) async {
    // Full-row upsert, nulls included: the sheet is prefilled with the
    // existing row, so this is last-write-wins on the whole day (see the
    // contract doc). A row with nothing in it is a delete, not a save —
    // empty rows would render as blank history entries.
    if (waistCm == null && chestCm == null && hipCm == null) {
      await deleteBodyMeasurements(date);
      return;
    }
    await _saveBodyDay('body_measurements', date, {
      'waist_cm': waistCm,
      'chest_cm': chestCm,
      'hip_cm': hipCm,
    });
  }

  @override
  Future<List<BodyMeasurements>> listBodyMeasurements(
      String startDate, String endDate) async {
    final rows = await _db.query('body_measurements',
        where: 'chat_id = ? AND date >= ? AND date <= ?',
        whereArgs: [localChatId, startDate, endDate],
        orderBy: 'date ASC');
    // A girth that is not a number (text such as '80cm' an import before
    // 2026-12-12 could store) reads as no value: the cast threw, and the
    // whole Body tab showed its load error. The day still lists, so it
    // can be deleted.
    double? cm(Object? v) => v is num ? v.toDouble() : null;
    return [
      for (final r in rows)
        BodyMeasurements(r['date'] as String,
            waistCm: cm(r['waist_cm']),
            chestCm: cm(r['chest_cm']),
            hipCm: cm(r['hip_cm'])),
    ];
  }

  @override
  Future<void> deleteBodyMeasurements(String date) async {
    await _db.delete('body_measurements',
        where: 'chat_id = ? AND date = ?', whereArgs: [localChatId, date]);
  }

  @override
  Future<void> saveActivity(String date,
      {num? activeCalories, int? steps, double? distanceKm}) async {
    // Spec §4.8: one activities row, source/activity_type 'manual',
    // kcal/km stored as NULL when 0, steps ride in raw={"steps": n}
    // (telegram_bot.py:4142-4147). external_id stays NULL so manual rows
    // always insert (spec §2.1 UNIQUE-with-NULL rule).
    final kcal = (activeCalories ?? 0) > 0 ? activeCalories : null;
    final km = (distanceKm ?? 0) > 0 ? distanceKm : null;
    final stepCount = (steps ?? 0) > 0 ? steps : null;
    await _db.insert('activities', {
      'chat_id': localChatId,
      'date': date,
      'activity_type': 'manual',
      'source': 'manual',
      'active_calories': kcal,
      'distance_km': km,
      'raw': stepCount == null ? null : jsonEncode({'steps': stepCount}),
      'notes': '',
      'logged_at': _clock().toIso8601String(),
    });
  }

  @override
  Future<List<LoggedActivity>> activitiesOn(String date) async {
    final rows = await _db.query('activities',
        where: "chat_id = ? AND date = ? AND COALESCE(source, '') != 'garmin'",
        whereArgs: [localChatId, date],
        orderBy: 'id ASC');
    // An import stores what its file holds: a number that is none, or no
    // use, reads as not said.
    double? number(Object? v) =>
        v is num && v.isFinite && v > 0 ? v.toDouble() : null;
    int? steps(Object? raw) {
      try {
        final map = raw is String ? jsonDecode(raw) : null;
        return map is Map ? number(map['steps'])?.round() : null;
      } on FormatException {
        return null;
      }
    }

    return [
      for (final r in rows)
        LoggedActivity(r['id'] as int,
            kcal: number(r['active_calories']),
            steps: steps(r['raw']),
            km: number(r['distance_km'])),
    ];
  }

  @override
  Future<void> deleteActivity(int id) async {
    await _db.delete('activities',
        where: 'chat_id = ? AND id = ?', whereArgs: [localChatId, id]);
  }

  // -------------------------------------------------------------- export

  @override
  Future<({IngestionStatus status, int? mealId})?> photoStatus(
      String imageHash) async {
    final hash = normalizeImageHash(imageHash);
    if (hash.isEmpty) return null;
    final rows = await _db.query(
      'photo_ingestions',
      columns: ['status', 'meal_id'],
      where: 'chat_id = ? AND image_hash = ?',
      whereArgs: [localChatId, hash],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final raw = (rows.first['status'] as String?) ?? '';
    final status = IngestionStatus.values
        .where((v) => v.name == raw)
        .firstOrNull;
    // An unknown status string (foreign import, future version) reads as
    // processing: "in flight, do not touch" is the conservative bucket.
    return (
      status: status ?? IngestionStatus.processing,
      mealId: rows.first['meal_id'] as int?
    );
  }

  /// Chunked under SQLite's bound-parameter limit; a pass asks about a
  /// few hundred ids at most.
  @override
  Future<Set<String>> loggedAssetIds(List<String> assetIds) async {
    final wanted = {
      for (final id in assetIds)
        if (id.isNotEmpty) id,
    }.toList();
    final logged = <String>{};
    const chunk = 500;
    for (var i = 0; i < wanted.length; i += chunk) {
      final part = wanted.sublist(
          i, i + chunk < wanted.length ? i + chunk : wanted.length);
      final rows = await _db.query(
        'meals',
        columns: const ['file_id'],
        distinct: true,
        where: 'chat_id = ? AND file_id IN '
            '(${List.filled(part.length, '?').join(',')})',
        whereArgs: [localChatId, ...part],
      );
      for (final row in rows) {
        final id = row['file_id'];
        if (id is String && id.isNotEmpty) logged.add(id);
      }
    }
    return logged;
  }

  /// The LIKE only narrows the rows to decode (a 16-hex key carries no
  /// wildcard, and is matched however the JSON was spaced — an imported
  /// export may come from Python's json.dumps); the stored JSON decides.
  @override
  Future<List<int>> mealIdsWithShutterKey(
      String key, String fromDate, String toDate) async {
    if (!shutterKeyShape.hasMatch(key)) return const [];
    final rows = await _db.query(
      'meals',
      columns: const ['id', 'analysis'],
      where: 'chat_id = ? AND date >= ? AND date <= ? AND analysis LIKE ?',
      whereArgs: [localChatId, fromDate, toDate, '%$key%'],
      orderBy: 'id ASC',
    );
    return [
      for (final row in rows)
        if (analysisHasShutterKey(coerceStoredAnalysis(row['analysis']), key))
          (row['id'] as num).toInt(),
    ];
  }

  @override
  Future<void> saveMealThumb(int mealId, Uint8List jpeg) async {
    if (jpeg.isEmpty) return;
    await _db.transaction((txn) async {
      // The thumb is written AFTER the meal insert, outside that
      // transaction — a user deleting the meal in between must not leave
      // an immortal orphan blob (nothing else ever cleans this table).
      final exists = await txn.query('meals',
          columns: ['id'],
          where: 'id = ? AND chat_id = ?',
          whereArgs: [mealId, localChatId],
          limit: 1);
      if (exists.isEmpty) return;
      await txn.insert(
        'meal_thumbs',
        {'meal_id': mealId, 'jpeg': jpeg},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    });
  }

  @override
  Future<Uint8List?> mealThumb(int mealId) async {
    final rows = await _db.query('meal_thumbs',
        columns: ['jpeg'], where: 'meal_id = ?', whereArgs: [mealId], limit: 1);
    if (rows.isEmpty) return null;
    final blob = rows.first['jpeg'];
    // An import by an earlier version stored any small file that began like
    // a JPEG, however large the picture in it.
    return blob is Uint8List && isThumbJpeg(blob) ? blob : null;
  }

  @override
  Future<String> exportJson() async {
    final tables = <String, List<Map<String, Object?>>>{};
    for (final table in kExportTables) {
      tables[table] = await _db.query(table);
    }
    return jsonEncode(buildExportEnvelope(tables, _clock()),
        toEncodable: exportEncodable);
  }

  /// Above this many characters the envelope is decoded on a worker
  /// isolate: a year of meals is 1–2 MB of JSON, and jsonDecode on the UI
  /// isolate froze Settings for a second or two mid-import. Small payloads
  /// stay inline (no isolate spawn). The DB writes below are unchanged.
  static const int importParseOffIsolateChars = 64 * 1024;

  @override
  Future<ImportSummary> importJson(String json) async {
    final envelope = json.length > importParseOffIsolateChars
        ? await compute(parseExportEnvelope, json)
        : parseExportEnvelope(json); // throws FormatException
    final tables = envelope.tables;
    final added = <String, int>{};
    final skipped = <String, int>{};
    final refused = <String, int>{...envelope.unreadable};
    void refuse(String table) => refused[table] = (refused[table] ?? 0) + 1;
    var mealsSkippedDeleted = 0, mealsCorrected = 0, mealsDiffer = 0;
    var thumbsAdded = 0, thumbsSkipped = 0;
    var thumbsMatched = 0;

    await _db.transaction((txn) async {
      // The edited-meal check of [_importRowExists], read once (h1213
      // r3db-2); kept current as this import adds photoless meals.
      final photoless = (tables['meals']?.isNotEmpty ?? false)
          ? await _photolessStamps(txn)
          : <(int, String), bool>{};
      for (final table in kExportTables) {
        final fileRows = tables[table];
        if (fileRows == null) continue;
        final columns = await _columnTypes(txn, table);
        final entries = fileRows.length + (envelope.unreadable[table] ?? 0);
        var a = 0;
        var s = entries - fileRows.length;
        // The file's rows as this schema stores them: those that write
        // their date in full (or have none), and those whose date gets its
        // zeros here.
        final rows = <Map<String, Object?>>[];
        final padded = <Map<String, Object?>>[];
        for (final raw in fileRows) {
          // Only values this schema's readers and the export can take
          // (importableRow), on a real day (importedDate); a row that does
          // not fit is skipped.
          final row = importableRow(_withoutIds(table, raw), columns);
          final written = row?['date'];
          final date = importedDate(written);
          if (row == null || (written != null && date == null)) {
            s++;
            refuse(table);
          } else if (date == written) {
            rows.add(row);
          } else {
            row['date'] = date;
            padded.add(row);
          }
        }
        if (columns.containsKey('date')) {
          await _moveToTheirDays(txn, table, rows);
        }
        // A day has one weigh-in and one set of measurements, and the
        // first row takes it: one that writes the day in full, as the app
        // does, goes before one that does not.
        rows.addAll(padded);
        if (_importedInBatches.contains(table)) {
          a = await _importBatches(txn, table, rows);
          added[table] = a;
          skipped[table] = entries - a;
          continue;
        }
        final loggedHere = table == 'meals'
            ? await _loggedFromAnotherShot(txn, rows)
            : const <Map<String, Object?>, String?>{};
        // Meals not here yet, written many to a call: a few years of them
        // went a row at a time, with two lookups each, while every other
        // read of the app waited.
        final here = table == 'meals' ? await _MealsHere.read(txn) : null;
        final waiting = <_MealKey, Map<String, Object?>>{};
        Future<void> write() async {
          if (waiting.isEmpty) return;
          final meals = [...waiting.values];
          waiting.clear();
          for (final (i, id)
              in (await _insertRows(txn, table, meals)).indexed) {
            if (id == null) {
              s++;
              refuse(table);
              continue;
            }
            a++;
            await here!.note(txn, id, meals[i]);
            await _notePhotoless(txn, id, meals[i], photoless);
          }
        }

        for (final row in rows) {
          try {
            var known = false;
            if (here != null) {
              final key = _MealsHere.keyOf(row);
              if (key != null &&
                  !waiting.containsKey(key) &&
                  !loggedHere.containsKey(row)) {
                if (!here.has(key)) {
                  if (here.wasDeleted(key)) {
                    s++;
                    mealsSkippedDeleted++;
                    continue;
                  }
                  waiting[key] = row;
                  if (waiting.length == _importBatchRows) await write();
                  continue;
                }
                if (key.photo && row['corrected'] != 1) {
                  s++;
                  continue;
                }
              }
              // This one is looked up for itself, after those before it.
              await write();
              known = key != null && key.photo && here.has(key);
            }
            if (known || await _importRowExists(txn, table, row, photoless)) {
              if (table == 'meals') {
                switch (await _takeCorrection(txn, row, photoless, here!)) {
                  case _Correction.taken:
                    mealsCorrected++;
                  case _Correction.differs:
                    mealsDiffer++;
                  case _Correction.none:
                }
              }
              s++;
              continue;
            }
            // A photo meal the user deleted HERE stays deleted (1.7.0):
            // deleteMeal leaves the ledger row 'deleted' and no meal, and
            // an older backup or a second phone's file would otherwise
            // bring it back on every restore or combine.
            if (table == 'meals' && await _deletedHere(txn, row)) {
              s++;
              mealsSkippedDeleted++;
              continue;
            }
            // A plate logged here from another shot of it, which this
            // meal would count twice.
            if (loggedHere.containsKey(row)) {
              final plate = loggedHere[row];
              if (plate != null &&
                  await _takeCorrection(txn, row, photoless, here!,
                          photoHere: plate) ==
                      _Correction.taken) {
                mealsCorrected++;
              }
              s++;
              continue;
            }
            // OR IGNORE swallows EVERY constraint violation (NOT NULL
            // included) and returns 0 instead of throwing — counting
            // unconditionally would report rows that never landed, and
            // this summary is the user's only evidence the transfer
            // worked.
            final rowId = await txn.insert(table, row,
                conflictAlgorithm: ConflictAlgorithm.ignore);
            if (rowId > 0) {
              a++;
              if (here != null) {
                await here.note(txn, rowId, row);
                await _notePhotoless(txn, rowId, row, photoless);
              }
            } else {
              s++;
              refuse(table);
            }
          } catch (e) {
            // No room for this row, nor for the rest: SQLite has undone
            // the import by now, and the next statement would fail for
            // that, no longer saying why.
            if (isStorageFull(e)) rethrow;
            // A row whose shape does not fit this schema version is
            // skipped, never fatal: a partial import beats none. The
            // lookups above are inside too: a badly typed value (a number
            // for image_hash, a list for a date) threw from them and took
            // the whole import down. They only read, so nothing is half
            // written.
            s++;
            refuse(table);
          }
        }
        await write();
        added[table] = a;
        skipped[table] = s;
      }
      // Re-link every 'saved' ledger row that has no meal to the LOCAL
      // meal for the same photo. Without it an imported photo read as
      // (saved, null): the Leftovers flow could not see that a leftover
      // photo had already become its own meal and kept the double count,
      // and the coverage audit lost its meal link (run 7, B16). Old ids
      // are still never trusted; the link is this DB's own id. A row
      // with no matching meal keeps NULL (the subquery finds nothing).
      await txn.rawUpdate(
          'UPDATE photo_ingestions SET meal_id = ('
          'SELECT m.id FROM meals m '
          'WHERE m.chat_id = photo_ingestions.chat_id '
          'AND m.image_hash = photo_ingestions.image_hash '
          'ORDER BY m.id LIMIT 1) '
          'WHERE status = ? AND meal_id IS NULL '
          "AND IFNULL(image_hash, '') != ''",
          [IngestionStatus.saved.name]);
      // A photo this phone judged 'skipped' or 'failed' while the file's
      // phone logged it: the merge kept that meal, and the file's own
      // 'saved' row was skipped by identity (our row exists), so the old
      // verdict stayed beside the meal and Photo Coverage listed a photo
      // on Today as not food or failed (h1213 r3db-1). The meal outranks
      // the earlier verdict, as the meals-table backstop of
      // reservePhotoHash already reads it. This runs at every import (a
      // pictures-only file too) over EVERY such row with no meal link
      // whose photo has a meal here, not only meals this file brought: a
      // row an older build left so is repaired too. A verdict that lands
      // after the import yields at its own write ([_settleHeld]).
      // 'processing' and 'deleted' rows are never touched.
      await txn.rawUpdate(
          'UPDATE photo_ingestions SET status = ?, meal_id = ('
          'SELECT m.id FROM meals m '
          'WHERE m.chat_id = photo_ingestions.chat_id '
          'AND m.image_hash = photo_ingestions.image_hash '
          'ORDER BY m.id LIMIT 1) '
          'WHERE status IN (?, ?) AND meal_id IS NULL '
          "AND IFNULL(image_hash, '') != '' "
          'AND EXISTS (SELECT 1 FROM meals m '
          'WHERE m.chat_id = photo_ingestions.chat_id '
          'AND m.image_hash = photo_ingestions.image_hash)',
          [
            IngestionStatus.saved.name,
            IngestionStatus.skipped.name,
            IngestionStatus.failed.name,
          ]);
      // Pictures (1.7.0: iCloud Backup files and full exports), after the
      // meals so a file's own meals are here to match. Each goes onto the
      // LOCAL meal of the same photo (chat_id + image_hash) and never
      // replaces a picture already there.
      final pictures =
          tables['meal_thumbs'] ?? const <Map<String, Object?>>[];
      if (pictures.isNotEmpty) {
        final mealOf = await _photoMeals(txn);
        for (var i = 0; i < pictures.length; i += _importBatchThumbs) {
          final page = pictures.skip(i).take(_importBatchThumbs);
          final thumbs = [
            for (final raw in page) ?_thumbRow(raw, mealOf),
          ];
          final landed = (await _insertRows(txn, 'meal_thumbs', thumbs))
              .nonNulls
              .length;
          thumbsMatched += thumbs.length;
          thumbsAdded += landed;
          thumbsSkipped += page.length - landed;
        }
      }
    });
    final thumbRows = tables['meal_thumbs']?.length ?? 0;
    final onlyPictures = thumbRows > 0 &&
        kExportTables.every((t) => (tables[t] ?? const []).isEmpty);
    return ImportSummary(added, skipped,
        exportedAt: envelope.exportedAt,
        thumbsAdded: thumbsAdded,
        thumbsSkipped: thumbsSkipped,
        mealsSkippedDeleted: mealsSkippedDeleted,
        mealsCorrected: mealsCorrected,
        mealsDiffer: mealsDiffer,
        refused: refused,
        noMatchingMeals: onlyPictures && thumbsMatched == 0);
  }

  /// The tables whose own key is the import's identity: a ledger row is
  /// its photo's and a weigh-in or a set of measurements its day's
  /// (data/db.dart), so the insert itself finds that a row is already
  /// here. The other tables tell rows apart by more than a key
  /// ([_importIdentity]) and are looked up row by row.
  static const Set<String> _importedInBatches = {
    'photo_ingestions',
    'body_weight',
    'body_measurements',
  };

  /// How many rows of [_importedInBatches] go in one database call. The
  /// ledger has a row for every photo ever looked at, and each call is a
  /// round trip to the database's thread.
  static const int _importBatchRows = 200;

  /// Fewer pictures than that: each has up to 64 KB.
  static const int _importBatchThumbs = 40;

  /// Inserts [rows], a file's as this schema stores them, into a table of
  /// [_importedInBatches]; returns how many landed. The rest are here
  /// already, repeat an earlier one, or are refused by SQLite.
  static Future<int> _importBatches(DatabaseExecutor txn, String table,
      List<Map<String, Object?>> rows) async {
    var added = 0;
    for (var i = 0; i < rows.length; i += _importBatchRows) {
      final page = [...rows.skip(i).take(_importBatchRows)];
      added += (await _insertRows(txn, table, page)).nonNulls.length;
    }
    return added;
  }

  /// Inserts [rows] into [table] in one call to the database, in their
  /// order; for each its new id, or null when it is here already or SQLite
  /// refuses it. A phone without room for them throws, as an insert alone
  /// does.
  static Future<List<int?>> _insertRows(DatabaseExecutor txn, String table,
      List<Map<String, Object?>> rows) async {
    if (rows.isEmpty) return const [];
    final batch = txn.batch();
    final at = <int?>[];
    for (final row in rows) {
      try {
        batch.insert(table, row, conflictAlgorithm: ConflictAlgorithm.ignore);
        at.add(batch.length - 1);
      } catch (_) {
        // Skipped, never fatal, as in [importJson]: a row without a
        // single column, for which sqflite makes no insert.
        at.add(null);
      }
    }
    // A row SQLite refuses is skipped alone: the error is its result, and
    // the batch goes on. OR IGNORE gives a row it drops no id (null, -1
    // on Android), so what is counted is what landed.
    final results = await batch.commit(continueOnError: true);
    for (final result in results) {
      if (result != null && result is! int && isStorageFull(result)) {
        throw result;
      }
    }
    return [
      for (final i in at)
        switch (i == null ? null : results[i]) {
          final int id when id > 0 => id,
          _ => null,
        },
    ];
  }

  /// A copy of [raw] without the ids its phone gave it. The row's own id
  /// must NOT be reused: this DB has its own autoincrement sequence, and a
  /// colliding id would either fail or overwrite a real meal. meal_id
  /// references are dropped for the same reason (the ledger row still
  /// records the status); [importJson] rebuilds the links from chat_id +
  /// image_hash. A key names its column whatever its case (importableRow),
  /// so 'ID' and 'MEAL_ID' go too: 'ID' chose the meal's id, and at the
  /// int64 maximum no meal could be saved again.
  static Map<String, Object?> _withoutIds(
      String table, Map<String, Object?> raw) {
    final copy = Map<String, Object?>.from(raw)
      ..removeWhere((key, _) => key.toLowerCase() == 'id');
    if (table == 'photo_ingestions') {
      copy.removeWhere((key, _) => key.toLowerCase() == 'meal_id');
      copy['meal_id'] = null;
    }
    return copy;
  }

  /// [table]'s columns in this schema (PRAGMA table_info): each name in
  /// lower case → its declared type. [table] is one of kExportTables,
  /// never file text.
  static Future<Map<String, String>> _columnTypes(
          DatabaseExecutor txn, String table) async =>
      {
        for (final c in await txn.rawQuery('PRAGMA table_info($table)'))
          '${c['name']}'.toLowerCase(): '${c['type'] ?? ''}',
      };

  /// SQL: the row's date is written in full, as the app writes every day.
  static const String _dateInFull =
      "date GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]'";

  /// Moves [table]'s rows whose date is written without its zeros
  /// ('2026-9-3': an import of 1.9.0 or before stored a date as the file
  /// writes it) to the day it names, where every read looks for them. This
  /// runs before the file's rows are looked up, so each finds its copy
  /// here, however either one writes the day.
  ///
  /// A row its day has already stays as it is, or it would count twice:
  /// the same meal, workout or activity (as [_importRowExists] tells one),
  /// and any weigh-in or measurements, of which a day has one. So does a
  /// weigh-in or measurements when the file has other numbers for that day
  /// in a row written [inFull]: that one is the user's own entry.
  Future<void> _moveToTheirDays(DatabaseExecutor txn, String table,
      List<Map<String, Object?>> inFull) async {
    final rows = await txn.rawQuery('SELECT * FROM $table WHERE id IN '
        '(SELECT id FROM $table WHERE NOT $_dateInFull) ORDER BY id');
    if (rows.isEmpty) return;
    // The typed meals that are on their day: what the edited-meal check of
    // [_importRowExists] goes by, for a row that is not on its own.
    final photoless = table == 'meals'
        ? await _photolessStamps(txn, onTheirDay: true)
        : <(int, String), bool>{};
    final entries = {
      if (table == 'body_weight' || table == 'body_measurements')
        for (final r in inFull) (r['chat_id'], r['date']): r,
    };
    const numbers = ['weight_kg', 'waist_cm', 'chest_cm', 'hip_cm'];
    for (final stored in rows) {
      final day = importedDate(stored['date']);
      if (day == null) continue;
      final row = {...stored, 'date': day};
      final entry = entries[(row['chat_id'], day)];
      if (entry != null && numbers.any((c) => entry[c] != row[c])) continue;
      try {
        // A photo's meal is here once, so it always moves.
        final photo = ((row['image_hash'] as String?) ?? '').isNotEmpty;
        if (!photo && await _importRowExists(txn, table, row, photoless)) {
          continue;
        }
        final id = row['id'] as int;
        await txn.update(table, {'date': day},
            where: 'id = ?', whereArgs: [id]);
        if (table == 'meals' && !photo) {
          await _notePhotoless(txn, id, row, photoless);
        }
      } catch (e) {
        if (isStorageFull(e)) rethrow; // as in [importJson]
        // A badly typed value an earlier import stored: the row stays.
      }
    }
  }

  /// Whether [row] is a photo meal this phone deleted: its ledger row for
  /// the photo says 'deleted' and no meal of that photo is left (a
  /// deliberate re-add makes a new meal and marks the row 'saved' again).
  Future<bool> _deletedHere(
      DatabaseExecutor txn, Map<String, Object?> row) async {
    final hash = normalizeImageHash(row['image_hash'] as String?);
    if (hash.isEmpty) return false;
    final ledger = await txn.query('photo_ingestions',
        columns: const ['status'],
        where: 'chat_id = ? AND image_hash = ?',
        whereArgs: [row['chat_id'], hash],
        limit: 1);
    return ledger.isNotEmpty &&
        ledger.first['status'] == IngestionStatus.deleted.name;
  }

  /// The meals among [rows], a file's, of a plate logged here from another
  /// shot of it: this phone set their photo aside as a near-copy
  /// ([_liveCopy]) of one that has a meal here. Two phones that share a
  /// photo library can each log one shot of a plate and set the other
  /// aside, and both meals would count the plate twice.
  ///
  /// One of the file's meals of a plate is the meal here. Another is a meal
  /// of its own when the user logged it there (any source but the scan's,
  /// [MealSource.appWatch]), as a second helping is with Log as a separate
  /// meal: it is not among these, and comes in.
  ///
  /// Each is given with the photo of its plate's meal here, for
  /// [_takeCorrection]; null when the file has that photo's own meal too,
  /// which then is the one that speaks for it.
  ///
  /// What is logged here is read before a row is added, so the file's order
  /// decides nothing, and a photo without a meal here (deleted, not food,
  /// leftovers) keeps no meal out. No picture is compared: this phone's
  /// recorded near-copies are all it goes by.
  static Future<Map<Map<String, Object?>, String?>> _loggedFromAnotherShot(
      DatabaseExecutor txn, List<Map<String, Object?>> rows) async {
    final originalOf = {
      for (final r in await txn.rawQuery(
          'SELECT p.image_hash, p.copy_of FROM near_copy_photos p '
          'JOIN photo_ingestions i '
          'ON i.chat_id = p.chat_id AND i.image_hash = p.image_hash '
          'WHERE p.chat_id = ? AND $_liveCopy AND EXISTS '
          '(SELECT 1 FROM meals m '
          'WHERE m.chat_id = p.chat_id AND m.image_hash = p.copy_of)',
          [localChatId, IngestionStatus.skipped.name]))
        r['image_hash'] as String: r['copy_of'] as String,
    };
    final out = Map<Map<String, Object?>, String?>.identity();
    if (originalOf.isEmpty) return out;
    final originals = originalOf.values.toSet();
    // The plates (by the photo logged here) that one of the file's meals
    // is: the same photo's, or one the scan logged there.
    final plates = <String>{}, own = <String>{};
    final chosen = <(String, String, Map<String, Object?>)>[];
    for (final row in rows) {
      final photo = row['image_hash'];
      if (photo is! String || row['chat_id'] != localChatId) continue;
      final hash = normalizeImageHash(photo);
      final original = originalOf[hash];
      if (original == null) {
        if (originals.contains(hash)) {
          plates.add(hash);
          own.add(hash);
        }
      } else if (row['source'] == MealSource.appWatch) {
        plates.add(original);
        out[row] = original;
      } else {
        chosen.add((original, hash, row));
      }
    }
    // Of a plate the user alone logged there, the first shot is the meal
    // here.
    final first = <String, String>{};
    for (final (original, hash, row) in chosen) {
      if (plates.contains(original)) continue;
      if ((first[original] ??= hash) == hash) out[row] = original;
    }
    out.updateAll((_, original) => own.contains(original) ? null : original);
    return out;
  }

  /// The photo meals here by (chat_id, image_hash): the first of each.
  static Future<Map<(Object?, Object?), int>> _photoMeals(
          DatabaseExecutor txn) async =>
      {
        for (final r in await txn.rawQuery(
            'SELECT MIN(id) AS id, chat_id, image_hash FROM meals '
            "WHERE IFNULL(image_hash, '') != '' "
            'GROUP BY chat_id, image_hash'))
          (r['chat_id'], r['image_hash']): r['id'] as int,
      };

  /// One `meal_thumbs` row of a file, `{chat_id, image_hash, jpeg_b64}`, as
  /// it goes onto its meal here ([mealOf]); null for one without a meal
  /// here, or that is not base64 of a JPEG under 64 KB and no larger than a
  /// thumbnail ([isThumbJpeg]), or whose hash is not text.
  static Map<String, Object?>? _thumbRow(
      Map<String, Object?> raw, Map<(Object?, Object?), int> mealOf) {
    final rawHash = raw['image_hash'];
    final hash = rawHash is String ? normalizeImageHash(rawHash) : '';
    final chat = raw['chat_id'];
    final b64 = raw['jpeg_b64'];
    if (hash.isEmpty || chat is! int || b64 is! String) return null;
    if (b64.length > (_maxThumbBytes * 4 ~/ 3) + 8) return null;
    final meal = mealOf[(chat, hash)];
    if (meal == null) return null;
    final Uint8List jpeg;
    try {
      jpeg = base64Decode(b64);
    } on FormatException {
      return null;
    }
    if (jpeg.length > _maxThumbBytes || !isThumbJpeg(jpeg)) return null;
    return {'meal_id': meal, 'jpeg': jpeg};
  }

  /// services/backup/backup_format.dart kMaxThumbBytes (the data layer
  /// does not import the services).
  static const int _maxThumbBytes = 64 * 1024;

  @override
  Future<int> mealsLoggedByUser() async {
    // IS NOT: a row without a source counts.
    final rows = await _db.rawQuery(
        'SELECT COUNT(*) AS n FROM meals WHERE source IS NOT ?',
        [MealSource.appWatch]);
    return (rows.first['n'] as num?)?.toInt() ?? 0;
  }

  // ------------------------------------------------- iCloud Backup (1.7.0)

  @override
  Future<BackupCounts> backupCounts() async {
    final rows = await _db.rawQuery('SELECT '
        '(SELECT COUNT(*) FROM meals) AS meals, '
        '(SELECT COUNT(*) FROM body_weight) AS body_weight, '
        '(SELECT COUNT(*) FROM body_measurements) AS body_measurements, '
        '(SELECT COUNT(*) FROM workouts) AS workouts, '
        '(SELECT COUNT(*) FROM activities) AS activities, '
        '(SELECT COUNT(*) FROM meal_thumbs) AS thumbs, '
        "(SELECT MIN(date) FROM meals WHERE IFNULL(date, '') != '') "
        'AS first_date, '
        "(SELECT MAX(date) FROM meals WHERE IFNULL(date, '') != '') "
        'AS last_date, '
        '(SELECT records FROM data_changes WHERE id = 1) AS records_change, '
        '(SELECT thumbs FROM data_changes WHERE id = 1) AS thumbs_change');
    final r = rows.first;
    int n(String k) => (r[k] as num?)?.toInt() ?? 0;
    return BackupCounts(
      meals: n('meals'),
      bodyWeight: n('body_weight'),
      bodyMeasurements: n('body_measurements'),
      workouts: n('workouts'),
      activities: n('activities'),
      thumbs: n('thumbs'),
      firstDate: r['first_date'] as String?,
      lastDate: r['last_date'] as String?,
      recordsChange: n('records_change'),
      thumbsChange: n('thumbs_change'),
    );
  }

  @override
  Future<Map<String, List<Map<String, Object?>>>> backupRecordTables() =>
      _db.transaction((txn) async => {
            for (final table in kExportTables) table: await txn.query(table),
          });

  /// The photo meals whose pictures go into backup files: a picture
  /// without a photo hash could never be matched back on import.
  static const String _thumbJoin = 'FROM meal_thumbs t '
      'JOIN meals m ON m.id = t.meal_id '
      "WHERE IFNULL(m.image_hash, '') != '' AND LENGTH(m.date) >= 7";

  @override
  Future<Map<String, ThumbMonthPrint>> thumbMonthPrints() async {
    final rows = await _db.rawQuery(
        'SELECT substr(m.date, 1, 7) AS month, COUNT(*) AS n, '
        'SUM(LENGTH(t.jpeg)) AS bytes, MAX(t.meal_id) AS max_id '
        '$_thumbJoin GROUP BY month');
    return {
      for (final r in rows)
        if (r['month'] is String)
          r['month'] as String: ThumbMonthPrint(
              (r['n'] as num?)?.toInt() ?? 0,
              (r['bytes'] as num?)?.toInt() ?? 0,
              (r['max_id'] as num?)?.toInt() ?? 0),
    };
  }

  @override
  Future<List<BackupThumb>> thumbsForMonth(String month) async {
    final rows = await _db.rawQuery(
        'SELECT m.chat_id AS chat_id, m.image_hash AS image_hash, '
        't.jpeg AS jpeg $_thumbJoin AND substr(m.date, 1, 7) = ? '
        'ORDER BY m.id',
        [month]);
    return [
      for (final r in rows)
        if (r['jpeg'] is Uint8List)
          BackupThumb((r['chat_id'] as num?)?.toInt() ?? localChatId,
              normalizeImageHash(r['image_hash'] as String?), r['jpeg'] as Uint8List),
    ];
  }

  /// The photoless meals here, by (chat_id, timestamp) → whether one of
  /// them is corrected: what [_importRowExists]'s edited-meal check asks,
  /// read in one pass. No index has timestamp, so asking per file row
  /// walked every meal of the user for each typed meal of the file, and a
  /// restore or Combine grew with the square of the history inside the one
  /// transaction every other read waits for (h1213 r3db-2). Only keys that
  /// `chat_id = ? AND timestamp = ?` can match for an int and a text
  /// argument are kept: an integer chat_id and a text timestamp.
  /// [onTheirDay]: only those whose date is written in full
  /// ([_moveToTheirDays]).
  static Future<Map<(int, String), bool>> _photolessStamps(
      DatabaseExecutor txn,
      {bool onTheirDay = false}) async {
    final stamps = <(int, String), bool>{};
    _addPhotoless(
        stamps,
        await txn.rawQuery(
            'SELECT chat_id, timestamp, MAX(corrected = 1) AS c FROM meals '
            "WHERE IFNULL(image_hash, '') = '' "
            '${onTheirDay ? 'AND $_dateInFull ' : ''}'
            'GROUP BY chat_id, timestamp'));
    return stamps;
  }

  /// Adds the photoless meal [id] this import just inserted from [row] to
  /// [stamps], so a later row of the same file sees it as the per-row
  /// query did: from [row] itself in the usual shape (an int and a text
  /// are stored as they are), else read back as stored.
  static Future<void> _notePhotoless(DatabaseExecutor txn, int id,
      Map<String, Object?> row, Map<(int, String), bool> stamps) async {
    final hash = row['image_hash'];
    if (hash != null && hash != '') return;
    final chat = row['chat_id'], stamp = row['timestamp'];
    if (chat is int && stamp is String && _noSurrogates(stamp)) {
      final key = (chat, stamp);
      stamps[key] = (stamps[key] ?? false) || row['corrected'] == 1;
      return;
    }
    _addPhotoless(
        stamps,
        await txn.rawQuery(
            'SELECT chat_id, timestamp, corrected = 1 AS c FROM meals '
            "WHERE id = ? AND IFNULL(image_hash, '') = ''",
            [id]));
  }

  static void _addPhotoless(
      Map<(int, String), bool> stamps, List<Map<String, Object?>> rows) {
    for (final r in rows) {
      final chat = r['chat_id'], stamp = r['timestamp'];
      if (chat is! int || stamp is! String) continue;
      final key = (chat, stamp);
      stamps[key] = (stamps[key] ?? false) || r['c'] == 1;
    }
  }

  /// Whether [text] holds no UTF-16 surrogate: Dart's == on it is then
  /// SQLite's BINARY compare of the stored UTF-8 (a lone surrogate is
  /// replaced when it is stored, so only SQLite can compare it).
  static bool _noSurrogates(String text) {
    for (final unit in text.codeUnits) {
      if (unit >= 0xD800 && unit <= 0xDFFF) return false;
    }
    return true;
  }

  /// Whether [row] is already here: an edited photoless meal first, then
  /// the table's identity ([_importIdentity]). [photoless] is
  /// [_photolessStamps], kept current by the import.
  Future<bool> _importRowExists(DatabaseExecutor txn, String table,
      Map<String, Object?> row, Map<(int, String), bool> photoless) async {
    // A photoless meal that was EDITED after export no longer matches its
    // exported analysis text, so the analysis-based identity below missed
    // it and an old backup re-imported the stale copy as a second meal
    // (pressure-test find, 2026-08-03). Every edit path sets corrected=1
    // and never touches timestamp, so a corrected row sharing this row's
    // ingestion timestamp IS this meal, post-edit — and that proof reads
    // BOTH ways: the first version asked only whether the TARGET held the
    // corrected copy, so importing backups oldest-first (pre-edit copy
    // lands, then the edited export arrives corrected=1 with new analysis
    // text) still doubled the lunch (2026-10-07). Either side corrected is
    // enough. Two uncorrected text meals never take this branch: the
    // identity below decides them.
    if (table == 'meals' &&
        !(((row['image_hash'] as String?)?.isNotEmpty ?? false)) &&
        row['timestamp'] != null) {
      // Export rows carry corrected as 0/1; tolerate a bool just in case.
      final incomingCorrected =
          (row['corrected'] == 1 || row['corrected'] == true) ? 1 : 0;
      final chat = row['chat_id'], stamp = row['timestamp'];
      if (chat is int && stamp is String && _noSurrogates(stamp)) {
        // The usual shape: answered from the one read (h1213 r3db-2). An
        // incoming edit matches any photoless meal at the stamp; an
        // unedited copy needs an edited one.
        final anyCorrected = photoless[(chat, stamp)];
        if (anyCorrected != null && (incomingCorrected == 1 || anyCorrected)) {
          return true;
        }
      } else {
        // Any other shape keeps SQLite's own comparison rules.
        final edited = await txn.query('meals',
            columns: const ['id'],
            where: 'chat_id = ? AND timestamp = ? AND '
                'IFNULL(image_hash, \'\') = \'\' AND '
                '(corrected = 1 OR ? = 1)',
            whereArgs: [chat, stamp, incomingCorrected],
            limit: 1);
        if (edited.isNotEmpty) return true;
      }
    }
    final (where, args) = _importIdentity(table, row);
    final hit = await txn.query(table,
        columns: ['1'], where: where, whereArgs: args, limit: 1);
    return hit.isNotEmpty;
  }

  /// Puts the numbers the user corrected in the file's copy of a meal
  /// ([row], found here by [_importRowExists]) onto the meal here, when
  /// nobody has changed that one: on a new phone the photo scan may have
  /// logged the same photo again before a restore, and its estimate stayed,
  /// here and then in the next backup. Returns what came of it.
  ///
  /// The meal keeps its id, picture, source and ledger row; its day and
  /// time are the file's, as an edit can move those too. One edited here
  /// stays as it is, whatever the file says ([_Correction.differs] when its
  /// numbers are others), and so do several that share
  /// the photo or the stamp: which one was meant is not known. [photoHere]
  /// is the photo of the meal here when it is another shot of the plate
  /// ([_loggedFromAnotherShot]).
  static Future<_Correction> _takeCorrection(
      DatabaseExecutor txn,
      Map<String, Object?> row,
      Map<(int, String), bool> photoless,
      _MealsHere mealsHere,
      {String? photoHere}) async {
    if (row['corrected'] != 1) return _Correction.none;
    final analysis = row['analysis'], date = row['date'], time = row['time'];
    if (analysis is! String || date is! String || time is! String) {
      return _Correction.none;
    }
    final numbers = _totalsIn(analysis);
    if (numbers == null) return _Correction.none;
    // A file may write it as text, which is read as the number 1.0.
    final chat = switch (row['chat_id']) {
      final double d when d == d.roundToDouble() => d.toInt(),
      final other => other,
    };
    final stamp = row['timestamp'];
    final photo = photoHere ?? row['image_hash'];
    final hasPhoto = photo is String && photo.isNotEmpty;
    // No index has the stamp, so it is not asked for row by row.
    final typed = !hasPhoto && chat is int && stamp is String
        ? mealsHere.onlyTyped(chat, stamp)
        : null;
    if (!hasPhoto && typed == null) return _Correction.none;
    final here = await txn.query('meals',
        columns: const ['id', 'corrected', 'analysis'],
        where: hasPhoto ? 'chat_id = ? AND image_hash = ?' : 'id = ?',
        whereArgs: hasPhoto ? [chat, photo] : [typed],
        limit: 2);
    if (here.length != 1) return _Correction.none;
    if (here.single['corrected'] == 1) {
      final kept = here.single['analysis'];
      return kept is String && _totalsIn(kept) != numbers
          ? _Correction.differs
          : _Correction.none;
    }
    final id = here.single['id'] as int;
    final changed = await txn.update(
        'meals',
        {'analysis': analysis, 'date': date, 'time': time, 'corrected': 1},
        where: 'id = ?',
        whereArgs: [id]);
    if (changed > 0 && !hasPhoto) {
      await _notePhotoless(txn, id, row, photoless);
    }
    return changed > 0 ? _Correction.taken : _Correction.none;
  }

  /// The four totals of a stored analysis; null when it is none.
  static (num, num, num, num)? _totalsIn(String analysis) {
    try {
      final a = jsonDecode(analysis);
      if (a is! Map) return null;
      return (
        safeNumber(a['total_calories']),
        safeNumber(a['total_protein_g']),
        safeNumber(a['total_carbs_g']),
        safeNumber(a['total_fat_g']),
      );
    } on FormatException {
      return null;
    }
  }

  /// Identity per table — the dedup rule that makes re-importing the same
  /// file a no-op instead of doubling the user's calories: the WHERE clause
  /// and its arguments that find [row]'s copy here. A table without a rule
  /// matches nothing: the photo ledger, whose rows are not looked up
  /// ([_importedInBatches]).
  static (String, List<Object?>) _importIdentity(
      String table, Map<String, Object?> row) {
    // A column the file leaves out is stored as its schema DEFAULT
    // (data/db.dart), a null one as NULL (read as ''). Binding '' for an
    // absent column matched nothing, so each re-import added the row again.
    Object column(String name, String schemaDefault) =>
        row.containsKey(name) ? row[name] ?? '' : schemaDefault;
    return switch (table) {
      // A PHOTO meal's identity is its photo (chat+hash): editing its
      // numbers must NOT make an older backup re-import it as a second
      // meal. A PHOTOLESS meal has no such anchor, so it falls back to
      // date+time+analysis — which keeps two different same-minute text
      // meals distinct — plus the ingestion timestamp: `time` is only
      // minute-precise and user-editable, so the same hand-typed coffee
      // logged twice in one minute (or two backdated to the same clock
      // time) collapsed into one on import (run 7, B15). The timestamp is
      // written once on insert, never edited, and copied verbatim by
      // import, so re-importing the same file still dedupes. Bound as
      // '' when absent: a NULL bind never matches and would double meals.
      'meals' => ((row['image_hash'] as String?)?.isNotEmpty ?? false)
          ? (
              'chat_id = ? AND image_hash = ?',
              [row['chat_id'], row['image_hash']]
            )
          : (
              'chat_id = ? AND date = ? AND time = ? AND '
                  'IFNULL(image_hash, \'\') = \'\' AND analysis = ? AND '
                  'IFNULL(timestamp, \'\') = ?',
              [
                row['chat_id'],
                row['date'],
                row['time'],
                row['analysis'],
                row['timestamp'] ?? '',
              ]
            ),
      // A day has one. Asked by [_moveToTheirDays] only: the rows of a file
      // are not looked up ([_importedInBatches]).
      'body_weight' || 'body_measurements' => (
          'chat_id = ? AND date = ?',
          [row['chat_id'], row['date']]
        ),
      // NOT date alone: activities allows many rows per day (UNIQUE is
      // chat_id+source+external_id, and manual rows carry a NULL
      // external_id so each save inserts). Keying on the day would have
      // collapsed a morning walk and an evening run into one. logged_at
      // is the per-row stamp that makes two same-day manual rows distinct.
      'activities' => (
          'chat_id = ? AND date = ? AND IFNULL(source, \'\') = ? AND '
              'IFNULL(external_id, \'\') = ? AND '
              'IFNULL(logged_at, \'\') = ? AND '
              'IFNULL(active_calories, -1) = ? AND '
              'IFNULL(distance_km, -1) = ? AND IFNULL(raw, \'\') = ?',
          [
            row['chat_id'],
            row['date'],
            column('source', 'manual'),
            row['external_id'] ?? '',
            row['logged_at'] ?? '',
            // The NUMBERS too: two manual saves in the same second share a
            // logged_at, and a walk is not a run.
            row['active_calories'] ?? -1,
            row['distance_km'] ?? -1,
            row['raw'] ?? '',
          ]
        ),
      'fitness_profile' => ('chat_id = ?', [row['chat_id']]),
      'workouts' => (
          'chat_id = ? AND date = ? AND logged_at = ? AND '
              'IFNULL(workout_type, \'\') = ?',
          [
            row['chat_id'],
            row['date'],
            row['logged_at'],
            column('workout_type', 'strength'),
          ]
        ),
      _ => ('1 = 0', const <Object?>[]),
    };
  }
}

/// Thrown inside [SqfliteMealsDao.applyLeftoverVerdict]'s transaction when
/// the meal no longer holds the analysis text the caller read: rolls the
/// whole verdict back, and the method answers false.
class _MealChanged implements Exception {
  const _MealChanged();
}

/// What tells one meal of a file from another, for a row in the usual
/// shape: a photo meal's photo, a typed meal's stamp.
typedef _MealKey = ({bool photo, int chat, String text});

/// The meals here as an import asks for them, read once. It only ever says
/// that a meal is surely not here, or that its photo has one: anything less
/// plain is left to the lookups by row ([SqfliteMealsDao._importRowExists]).
class _MealsHere {
  final Set<_MealKey> _keys = {};

  /// Typed meals by key; null where several share it.
  final Map<_MealKey, int?> _typed = {};
  final Set<(int, String)> _deleted = {};

  static Future<_MealsHere> read(DatabaseExecutor txn) async {
    final here = _MealsHere();
    for (final r in await txn.rawQuery(
        'SELECT id, chat_id, image_hash, timestamp FROM meals')) {
      here._add(r['id'] as int, r);
    }
    for (final r in await txn.query('photo_ingestions',
        columns: const ['chat_id', 'image_hash'],
        where: 'status = ?',
        whereArgs: [IngestionStatus.deleted.name])) {
      if ((r['chat_id'], r['image_hash']) case (final int c, final String h)) {
        here._deleted.add((c, h));
      }
    }
    return here;
  }

  /// [row]'s key, or null when only SQLite can compare it.
  static _MealKey? keyOf(Map<String, Object?> row) {
    final chat = row['chat_id'], stamp = row['timestamp'];
    final hash = row['image_hash'];
    if (chat is! int || stamp is! String || (hash != null && hash is! String)) {
      return null;
    }
    final photo = hash is String && hash.isNotEmpty;
    final text = photo ? hash : stamp;
    return SqfliteMealsDao._noSurrogates(text)
        ? (photo: photo, chat: chat, text: text)
        : null;
  }

  bool has(_MealKey key) => _keys.contains(key);

  /// A photo meal the user deleted here (its ledger row says so).
  bool wasDeleted(_MealKey key) =>
      key.photo && _deleted.contains((key.chat, normalizeImageHash(key.text)));

  /// The one typed meal with this stamp; null when there is none or more
  /// than one.
  int? onlyTyped(int chat, String stamp) =>
      _typed[(photo: false, chat: chat, text: stamp)];

  /// The import added meal [id] from [row]; one in an odd shape is read
  /// back as it was stored.
  Future<void> note(
      DatabaseExecutor txn, int id, Map<String, Object?> row) async {
    if (keyOf(row) != null) return _add(id, row);
    for (final r in await txn.query('meals',
        columns: const ['chat_id', 'image_hash', 'timestamp'],
        where: 'id = ?',
        whereArgs: [id])) {
      _add(id, r);
    }
  }

  void _add(int id, Map<String, Object?> row) {
    final key = keyOf(row);
    if (key == null) return;
    final known = !_keys.add(key);
    if (!key.photo) _typed[key] = known ? null : id;
  }
}
