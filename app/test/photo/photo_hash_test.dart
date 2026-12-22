// Dedup identity (spec §6.2): md5 of ORIGINAL bytes, normalized lowercase.
import 'dart:convert';

import 'package:calorie_tracker/core/coerce.dart';
import 'package:calorie_tracker/services/photo/photo_hash.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('known md5 vectors, lowercase hex', () {
    expect(originalBytesMd5(utf8.encode('abc')),
        '900150983cd24fb0d6963f7d28e17f72');
    expect(
        originalBytesMd5(const []), 'd41d8cd98f00b204e9800998ecf8427e');
  });

  // md5 fills up its last 64-byte block, and ends it with the length: 55
  // bytes are the most that fit in one block with both, 119 in two. The
  // ledger knows a photo by this hash for good, so no version of the crypto
  // package may give another one. The values are Python's hashlib's.
  test('known md5 of bytes 0, 1, 2 … at each way the last block fills up',
      () {
    const known = {
      55: '6912ee65fff2d9f9ce2508cddf8bcda0',
      56: '51fdd1acda72405dfdfa03fcb85896d7',
      63: '48a6295221902e8e0938f773a7185e72',
      64: 'b2d3f56bc197fd985d5965079b5e7148',
      65: '8bd7053801c768420faf816fadba971c',
      119: '1c772251899a7ff007400b888d6b2042',
      120: 'b7ba1efc6022e9ed272f00b8831e26e6',
      128: '37eff01866ba3f538421b30b7cbefcac',
      4096: '2bcd3c4de20c918e19fab5c36249c70d',
      100000: '7007d9ba10b9a5e64a9f92df87e94a06',
    };
    for (final MapEntry(key: length, value: md5) in known.entries) {
      expect(originalBytesMd5(List.generate(length, (i) => i & 0xff)), md5,
          reason: '$length bytes');
    }
  });

  test('already normalized: idempotent under normalizeImageHash (§2.2)', () {
    final h = originalBytesMd5(utf8.encode('meal photo bytes'));
    expect(normalizeImageHash(h), h);
    expect(h, matches(RegExp(r'^[0-9a-f]{32}$')));
  });

  test('byte-identical inputs collide, different inputs do not', () {
    final a = originalBytesMd5([1, 2, 3]);
    expect(originalBytesMd5([1, 2, 3]), a);
    expect(originalBytesMd5([1, 2, 4]), isNot(a));
  });
}
