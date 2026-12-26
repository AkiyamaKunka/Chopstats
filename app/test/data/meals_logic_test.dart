/// Pinning tests for the data layer's pure decision logic (spec §2, §3.5).
///
/// The SQL plumbing in meals_dao_impl.dart needs a platform sqflite channel,
/// so DB round-trips are exercised on-device; every pinned DECISION —
/// reservation tree, duplicate window, coercions, date windows, export
/// shape — lives in meals_logic.dart and is verified here.
library;

import 'dart:convert';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/data/meals_logic.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 7, 17, 12, 0, 0);

  group('reservation decision tree (spec §2.3, database.py:205-268)', () {
    ReserveDecision decide({
      bool hashEmpty = false,
      bool mealRowExists = false,
      String? ledgerStatus,
      DateTime? lastSeen,
      bool reclaimDeliberate = false,
    }) =>
        decideReservation(
          hashEmpty: hashEmpty,
          mealRowExists: mealRowExists,
          ledgerStatus: ledgerStatus,
          ledgerLastSeenAt: lastSeen,
          reclaimDeliberate: reclaimDeliberate,
          now: now,
        );

    test('empty hash is a trivial success (nothing to reserve)', () {
      expect(decide(hashEmpty: true), ReserveDecision.allowNoop);
      // The backstop must not even matter for an empty hash.
      expect(decide(hashEmpty: true, mealRowExists: true),
          ReserveDecision.allowNoop);
    });

    test('meals-table backstop refuses even without a ledger row', () {
      expect(decide(mealRowExists: true), ReserveDecision.refuse);
      // Backstop wins over an otherwise-reclaimable ledger row.
      expect(
          decide(
              mealRowExists: true,
              ledgerStatus: 'failed',
              reclaimDeliberate: true),
          ReserveDecision.refuse);
      // And a stray 'processing' row beside a real meal is a VERDICT, not
      // an analysis in flight — reading it as in flight would park the
      // background frontier in front of that photo forever.
      expect(
          decide(
              mealRowExists: true,
              ledgerStatus: 'processing',
              lastSeen: now.subtract(const Duration(minutes: 5))),
          ReserveDecision.refuse);
    });

    test('no ledger row inserts a fresh processing reservation', () {
      expect(decide(), ReserveDecision.insert);
    });

    test('fresh processing row blocks everyone, deliberate or not — as IN '
        'FLIGHT, never as a verdict', () {
      // iOS can expire a background run mid-analysis; its row then stays
      // 'processing' until the launch sweep. Both callers are refused, but
      // the refusal must say "somebody is on it" so nothing passes over the
      // photo (2026-10-07).
      final fresh = now.subtract(const Duration(minutes: 5));
      expect(decide(ledgerStatus: 'processing', lastSeen: fresh),
          ReserveDecision.refuseInFlight);
      expect(
          decide(
              ledgerStatus: 'processing',
              lastSeen: fresh,
              reclaimDeliberate: true),
          ReserveDecision.refuseInFlight);
    });

    test('processing goes stale strictly after 30 minutes, not the '
        'server\'s 6 hours', () {
      // A run iOS killed mid-analysis leaves its row behind, and warm
      // resumes, background runs and deliberate picks never sweep: under
      // the server's 6 h the photo stayed refused for hours (2026-10-12).
      // The longest live hold is ~15.3 min (3 × 5-min server deadline);
      // reclaiming a live run past this age is harmless (ownership stamp).
      for (final reclaimDeliberate in [false, true]) {
        expect(
            decide(
                ledgerStatus: 'processing',
                lastSeen: now.subtract(const Duration(minutes: 29)),
                reclaimDeliberate: reclaimDeliberate),
            ReserveDecision.refuseInFlight);
        expect(
            decide(
                ledgerStatus: 'processing',
                lastSeen: now.subtract(appProcessingStaleAge),
                reclaimDeliberate: reclaimDeliberate),
            ReserveDecision.refuseInFlight);
        expect(
            decide(
                ledgerStatus: 'processing',
                lastSeen: now.subtract(const Duration(minutes: 31)),
                reclaimDeliberate: reclaimDeliberate),
            ReserveDecision.reclaim);
      }
    });

    test('a processing row stamped far in the FUTURE is stale (the wall '
        'clock moved back: a westbound flight)', () {
      // last_seen_at is local wall-clock text: an orphan left at Shanghai
      // 20:00 reads as 10 h ahead once the phone shows Chicago time.
      expect(
          decide(
              ledgerStatus: 'processing',
              lastSeen: now.add(const Duration(hours: 10))),
          ReserveDecision.reclaim);
      expect(
          decide(
              ledgerStatus: 'processing',
              lastSeen: now.add(const Duration(minutes: 5))),
          ReserveDecision.refuseInFlight);
    });

    test('processing with unparseable last_seen_at reads as stale', () {
      expect(decide(ledgerStatus: 'processing', lastSeen: null),
          ReserveDecision.reclaim);
    });

    test('deliberate re-add reclaims failed, skipped, and deleted', () {
      for (final status in ['failed', 'skipped', 'deleted']) {
        expect(decide(ledgerStatus: status, reclaimDeliberate: true),
            ReserveDecision.reclaim,
            reason: status);
      }
    });

    test('automated intake is strict: no reclaim of any tombstone', () {
      for (final status in ['failed', 'skipped', 'deleted', 'saved']) {
        expect(decide(ledgerStatus: status), ReserveDecision.refuse,
            reason: status);
      }
    });

    test('saved rows are never reclaimable, even deliberately', () {
      expect(decide(ledgerStatus: 'saved', reclaimDeliberate: true),
          ReserveDecision.refuse);
    });
  });

  group('5-minute duplicate window (spec §2.3, telegram_bot.py:2854-2872)', () {
    test('same-hash meal 4 minutes old is a duplicate', () {
      final rows = [
        {
          'timestamp':
              now.subtract(const Duration(minutes: 4)).toIso8601String(),
        },
      ];
      expect(hasDuplicateInWindow(rows, now), isTrue);
    });

    test('same-hash meal 6 minutes old is not a duplicate', () {
      final rows = [
        {
          'timestamp':
              now.subtract(const Duration(minutes: 6)).toIso8601String(),
        },
      ];
      expect(hasDuplicateInWindow(rows, now), isFalse);
    });

    test('missing or blank timestamp counts as a duplicate', () {
      expect(hasDuplicateInWindow([{'timestamp': null}], now), isTrue);
      expect(hasDuplicateInWindow([{'timestamp': '   '}], now), isTrue);
    });

    test('unparseable timestamp does NOT count as a duplicate', () {
      expect(
          hasDuplicateInWindow([{'timestamp': 'not-a-date'}], now), isFalse);
    });

    test('one stale row plus one fresh row is still a duplicate', () {
      final rows = [
        {
          'timestamp':
              now.subtract(const Duration(hours: 3)).toIso8601String(),
        },
        {
          'timestamp':
              now.subtract(const Duration(minutes: 1)).toIso8601String(),
        },
      ];
      expect(hasDuplicateInWindow(rows, now), isTrue);
    });

    test('no rows means no duplicate', () {
      expect(hasDuplicateInWindow(const [], now), isFalse);
    });
  });

  group('is_food Python truthiness (spec §3.5, database.py:453-461)', () {
    test('falsy: false, 0, 0.0, "", [], {}, null', () {
      for (final v in [false, 0, 0.0, '', <dynamic>[], <String, dynamic>{}, null]) {
        expect(isFoodTruthy(v), isFalse, reason: '$v');
      }
    });

    test('truthy: true, 1, non-empty strings ("yes", even "false"), lists', () {
      for (final v in [true, 1, -1, 0.5, 'yes', 'false', '0', [1], {'a': 1}]) {
        expect(isFoodTruthy(v), isTrue, reason: '$v');
      }
    });

    test('NaN is truthy, as in Python', () {
      expect(isFoodTruthy(double.nan), isTrue);
    });
  });

  group('stored-analysis coercion (spec §2.2, database.py:428-437)', () {
    test('object JSON parses to its map', () {
      expect(coerceStoredAnalysis('{"is_food": true, "total_calories": 450}'),
          {'is_food': true, 'total_calories': 450});
    });

    test('non-object JSON literals coerce to {}', () {
      for (final poison in ['null', '"text"', '[1,2]', '42', 'true']) {
        expect(coerceStoredAnalysis(poison), isEmpty, reason: poison);
      }
    });

    test('invalid JSON and non-string input coerce to {}', () {
      expect(coerceStoredAnalysis('{broken'), isEmpty);
      expect(coerceStoredAnalysis(null), isEmpty);
      expect(coerceStoredAnalysis(7), isEmpty);
      expect(coerceStoredAnalysis(''), isEmpty);
    });
  });

  group('date windows (spec §1.2, §5.3)', () {
    test('isoDate zero-pads', () {
      expect(isoDate(DateTime(2026, 7, 5)), '2026-07-05');
    });

    test('7-day window including today starts at today-6', () {
      expect(windowStartDate(DateTime(2026, 7, 17), 7), '2026-07-11');
    });

    test('window start crosses month boundaries', () {
      expect(windowStartDate(DateTime(2026, 7, 3), 7), '2026-06-27');
    });

    test('1-day window is today itself', () {
      expect(windowStartDate(DateTime(2026, 7, 17), 1), '2026-07-17');
    });
  });

  group('row → Meal mapping (spec §2.2)', () {
    test('corrected 0/1 reads back as bool, hash normalizes, analysis coerces',
        () {
      final meal = mealFromRow({
        'id': 3,
        'chat_id': 1,
        'date': '2026-07-17',
        'time': '07:42 PM',
        'timestamp': '2026-07-17T19:42:00',
        'source': 'camera',
        'image_hash': '  ABCDEF0123  ',
        'file_id': null,
        'analysis': '"poison"',
        'corrected': 1,
      });
      expect(meal.id, 3);
      expect(meal.corrected, isTrue);
      expect(meal.imageHash, 'abcdef0123');
      expect(meal.fileId, '');
      expect(meal.analysis, isEmpty);
    });

    test('null-heavy row degrades to defaults, never throws', () {
      final meal = mealFromRow({'id': 9, 'analysis': null});
      expect(meal.corrected, isFalse);
      expect(meal.date, '');
      expect(meal.imageHash, '');
      expect(meal.analysis, isEmpty);
    });

    test('a corrected that is not a number reads as not corrected, never '
        'throws (2026-12-12)', () {
      for (final stored in ['true', '', 'x']) {
        expect(mealFromRow({'id': 9, 'corrected': stored}).corrected, isFalse,
            reason: stored);
      }
      expect(mealFromRow({'id': 9, 'corrected': 0}).corrected, isFalse);
      expect(mealFromRow({'id': 9, 'corrected': 2}).corrected, isTrue);
    });
  });

  group('export envelope shaping (spec §8, MealsDao.exportJson)', () {
    test('versioned envelope carries all tables and rows untouched', () {
      final tables = {
        'meals': [
          {'id': 1, 'analysis': '{}'},
        ],
        'photo_ingestions': <Map<String, Object?>>[],
      };
      final envelope =
          buildExportEnvelope(tables, DateTime(2026, 7, 17, 8, 30));
      expect(envelope['format'], 'calorie_tracker_export');
      expect(envelope['version'], 2);
      expect(envelope['exported_at'], '2026-07-17T08:30:00.000');
      expect(envelope['tables'], same(tables));
      expect((envelope['tables'] as Map)['meals'], hasLength(1));
    });
  });

  group('importableRow: what one row of an import file writes (2026-12-12)',
      () {
    // The shape PRAGMA table_info gives: lower-case name → declared type.
    const columns = {
      'chat_id': 'INTEGER',
      'date': 'TEXT',
      'weight_kg': 'REAL',
      'corrected': 'BOOLEAN',
      'note': 'TEXT',
    };

    // A key is pasted into the INSERT as SQL text (sqflite quotes only SQL
    // keywords), so only this schema's own column names may reach it
    // (hunt r3import-1, 2026-12-13).
    test('a key with no column here refuses the row; a known one is '
        'matched whatever its case and written as the schema spells it', () {
      expect(
          importableRow(
              {'chat_id': 1, 'Date': '2026-07-30', 'edited_at': 'x'}, columns),
          isNull);
      expect(importableRow({'chat_id': 1, 'Date': '2026-07-30'}, columns),
          {'chat_id': 1, 'date': '2026-07-30'});
      expect(importableRow({'WEIGHT_KG': '72.4'}, columns),
          {'weight_kg': 72.4});
    });

    test('a key that is SQL, or a column name with a space or a quote, '
        'refuses the row', () {
      for (final key in [
        'chat_id, date) SELECT chat_id, date FROM body_weight WHERE ? --',
        ' date',
        'date ',
        'date"',
        '"date"',
        '[date]',
        'date\u0000',
      ]) {
        expect(importableRow({'chat_id': 1, key: '2026-07-30'}, columns),
            isNull,
            reason: key);
      }
    });

    test('two keys that name one column (differing only in case) refuse '
        'the row', () {
      expect(
          importableRow(
              {'chat_id': 1, 'date': '2026-07-30', 'DATE': '2026-07-29'},
              columns),
          isNull);
      expect(importableRow({'Note': 'a', 'nOTE': 'a'}, columns), isNull);
    });

    test('a number column takes null, a number, true or false as 1 or 0, '
        'and text that reads as a number, as that number', () {
      expect(
          importableRow({
            'chat_id': '1',
            'weight_kg': ' 72.4 ',
            'corrected': true,
            'note': '72.4 kg',
          }, columns),
          {
            'chat_id': 1.0,
            'weight_kg': 72.4,
            'corrected': 1,
            'note': '72.4 kg',
          });
      expect(
          importableRow(
              {'chat_id': 1, 'weight_kg': null, 'corrected': false}, columns),
          {'chat_id': 1, 'weight_kg': null, 'corrected': 0});
      expect(importableRow({'weight_kg': '7.24e1'}, columns),
          {'weight_kg': 72.4});
    });

    test('other text, a list or an object in a number column refuses the '
        'row', () {
      for (final bad in <Object>[
        '72.4 kg',
        '80cm',
        'true',
        '',
        '0x10',
        'Infinity',
        '1e999',
        [72.4],
        {'kg': 72.4},
      ]) {
        expect(importableRow({'chat_id': 1, 'weight_kg': bad}, columns),
            isNull,
            reason: '$bad');
      }
    });

    test('a number that is not finite refuses the row, in any column', () {
      for (final bad in [
        double.infinity,
        double.negativeInfinity,
        double.nan,
      ]) {
        for (final column in ['weight_kg', 'note']) {
          expect(importableRow({'chat_id': 1, column: bad}, columns), isNull,
              reason: '$column: $bad');
        }
      }
    });

    // sqflite takes null, numbers, text and bytes. On the phone it bound a
    // list as bytes (sqflite_android SqlCommand.toValue, sqflite_darwin
    // toSqlValue), and the readers' text casts then threw: the whole Body
    // tab, or that day's meals. ffi refuses a list at the insert itself, so
    // the import tests could not see it; this check is where it is pinned.
    test('a list or an object refuses the row in a text column too', () {
      const weighIn = {
        'chat_id': 'INTEGER',
        'date': 'TEXT',
        'weight_kg': 'REAL',
        'source': 'TEXT',
        'logged_at': 'TEXT',
      };
      expect(
          importableRow({
            'chat_id': 1,
            'date': '2026-07-30',
            'weight_kg': 72.4,
            'source': [1],
            'logged_at': '2026-07-30T08:00:00',
          }, weighIn),
          isNull);
      const meal = {
        'chat_id': 'INTEGER',
        'date': 'TEXT',
        'time': 'TEXT',
        'timestamp': 'TEXT',
        'analysis': 'TEXT',
      };
      expect(
          importableRow({
            'chat_id': 1,
            'date': '2026-07-30',
            'time': {'h': 13},
            'timestamp': '2026-07-30T13:00:00.000',
            'analysis': '{"is_food":true,"total_calories":300}',
          }, meal),
          isNull);
      for (final bad in <Object>[
        [1],
        [13, 0],
        ['manual'],
        <Object?>[],
        {'h': 13},
        <String, Object?>{},
      ]) {
        for (final column in ['date', 'note']) {
          expect(importableRow({'chat_id': 1, column: bad}, columns), isNull,
              reason: '$column: $bad');
        }
      }
    });

    test('a text column still takes text, a number, true or false, and '
        'null as they are; a key with no column refuses even a list', () {
      // SQLite stores a number in a text column as text, and sqflite binds
      // true or false as 1 or 0. A key with no column: kExportFormat.
      expect(
          importableRow({
            'chat_id': 1,
            'date': '2026-07-30',
            'note': 5,
          }, columns),
          {'chat_id': 1, 'date': '2026-07-30', 'note': 5});
      expect(importableRow({'note': true, 'date': null}, columns),
          {'note': true, 'date': null});
      expect(importableRow({'chat_id': 1, 'added_later': [1]}, columns),
          isNull);
    });
  });

  group('importedDate: the day a row of an import file belongs to', () {
    test('a month or day written without its zero gets it', () {
      for (final (written, stored) in const [
        ('2026-09-03', '2026-09-03'),
        ('2026-9-3', '2026-09-03'),
        ('2026-09-3', '2026-09-03'),
        ('2026-9-03', '2026-09-03'),
        ('2026-10-1', '2026-10-01'),
        ('2024-2-29', '2024-02-29'),
        (' 2026-9-3 ', '2026-09-03'),
      ]) {
        expect(importedDate(written), stored, reason: written);
      }
    });

    test('anything that names no calendar day is null', () {
      for (final bad in <Object?>[
        // DateTime rolls these over into a day the file does not name.
        '2026-02-30',
        '2026-2-29',
        '2026-13-1',
        '2026-0-5',
        '2026-9-0',
        '2026-9-31',
        '2026/9/3',
        '3-9-2026',
        '26-9-3',
        '20026-9-3',
        '2026-009-03',
        '2026-9',
        '2026-9-3T08:00:00',
        'yesterday',
        '',
        20260903,
        true,
        null,
      ]) {
        expect(importedDate(bad), isNull, reason: '$bad');
      }
    });
  });

  group('exportEncodable: what an export writes for a stored Infinity', () {
    test('a number that is not finite is written as null', () {
      final row = {
        'a': double.infinity,
        'b': double.negativeInfinity,
        'c': 1.5,
      };
      expect(jsonEncode(row, toEncodable: exportEncodable),
          '{"a":null,"b":null,"c":1.5}');
    });

    test('anything else jsonEncode cannot write still throws', () {
      expect(
          () => jsonEncode({'a': DateTime(2026)}, toEncodable: exportEncodable),
          throwsA(isA<JsonUnsupportedObjectError>()));
    });
  });

  group('parseExportEnvelope refusals carry WHY (2026-10-07)', () {
    // The settings screen maps each ExportRefusal to a sentence in the
    // user's language; the English message stays for logs and for the
    // conformance suite's isA<FormatException>() checks.
    ExportFormatException refusal(String json) {
      try {
        parseExportEnvelope(json);
      } on ExportFormatException catch (e) {
        return e;
      }
      fail('expected a refusal for $json');
    }

    test('each refusal has its kind and its English message', () {
      expect(refusal('hello').refusal, ExportRefusal.notJson);
      expect(refusal('hello').message, 'That file is not JSON.');
      expect(refusal('[1,2]').refusal, ExportRefusal.notExport);
      expect(refusal('{"format":"someone_elses_app"}').refusal,
          ExportRefusal.wrongFormatTag);
      expect(
          refusal('{"format":"$kExportFormat","version":"v1","tables":{}}')
              .refusal,
          ExportRefusal.badVersion);
      expect(
          refusal('{"format":"$kExportFormat","version":1,"tables":"nope"}')
              .refusal,
          ExportRefusal.noTables);
      // Every export has its tables, empty ones too: without any it is
      // damaged, not "nothing new".
      expect(
          refusal('{"format":"$kExportFormat","version":1,"tables":{}}')
              .refusal,
          ExportRefusal.noTables);
    });

    test('a refusal is still a FormatException for every existing catcher',
        () {
      expect(() => parseExportEnvelope('hello'),
          throwsA(isA<FormatException>()));
    });
  });

  group('constants pinned by the spec', () {
    test('spec §2.3 / §2 values', () {
      expect(localChatId, 1);
      expect(appProcessingStaleAge, const Duration(minutes: 30));
      expect(duplicateWindowMinutes, 5);
    });

    test('IngestionStatus enum names match the ledger status strings', () {
      expect(IngestionStatus.values.map((s) => s.name),
          ['processing', 'saved', 'skipped', 'failed', 'deleted']);
    });
  });
}
