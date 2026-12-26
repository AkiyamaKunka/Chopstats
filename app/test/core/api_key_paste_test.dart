/// The key out of what was copied with it, and whose key it is. Every key
/// here is made up.
library;

import 'package:calorie_tracker/core/api_key_paste.dart';
import 'package:flutter_test/flutter_test.dart';

const _gemini = 'AIza' 'SyD-EXAMPLE0123456789abcdefghijklmn';
const _geminiNew = 'AQ.Ab8RN6-EXAMPLE0123456789abcdefghijklmnopqrstu';
const _claude = 'sk-ant-api03-EXAMPLE_0123456789abcdefghijABCDEFGHIJ-AA';
const _openai = 'sk-proj-EXAMPLE_0123456789abcdefghijABCDEFGHIJ';
const _router = 'sk-or-v1-EXAMPLE0123456789abcdef0123456789abcdef0123456789';
const _grok = 'xai-EXAMPLE0123456789abcdefghijABCDEFGHIJ';
const _deepseek = 'sk-EXAMPLE0123456789abcdef012345678';
const _glm = '0123456789abcdef0123456789abcdef.EXAMPLE012345678';
const _doubao = '01234567-89ab-cdef-0123-456789abcdef';

const _keys = [
  _gemini, _geminiNew, _claude, _openai, _router, _grok, _deepseek, //
  _glm, _doubao,
];

void main() {
  group('apiKeyFromPaste', () {
    test('a key on its own stays as it is', () {
      for (final key in _keys) {
        expect(apiKeyFromPaste(key), key);
      }
    });

    test('what was copied around a key is taken off', () {
      for (final key in _keys) {
        for (final copied in [
          '  $key  ',
          '$key\n',
          '\r\n$key\r\n',
          '\t$key',
          '"$key"',
          "'$key'",
          '`$key`',
          '\u201C$key\u201D',
          '\u2018$key\u2019',
          '「$key」',
          '"$key",',
          '$key;',
          '<$key>',
          '\u200B$key\uFEFF',
          '\u00A0$key\u00A0',
          'Bearer $key',
          'Authorization: Bearer $key',
          'API_KEY=$key',
          'export API_KEY="$key"',
          "API_KEY = '$key'",
          'api_key: $key',
          'API Key：$key',
          '"x-api-key": "$key",',
          'key $key',
        ]) {
          expect(apiKeyFromPaste(copied), key, reason: copied);
        }
      }
    });

    test('a key broken into lines is one key again', () {
      for (final key in [_claude, _openai, _router, _gemini]) {
        final half = key.length ~/ 2;
        expect(
            apiKeyFromPaste(
                '${key.substring(0, half)}\n${key.substring(half)}'),
            key);
      }
    });

    test('a line under a whole key does not become a part of it', () {
      for (final under in [
        'Passw0rd99',
        'gen-lang-client-0123456789',
        '2026-12-25',
        '1234567890',
        'summer2026',
      ]) {
        expect(apiKeyFromPaste('$_gemini\n$under'), _gemini, reason: under);
        // Whether something is missing from this one cannot be told.
        expect(apiKeyFromPaste('$_claude\n$under'), isNull, reason: under);
      }
    });

    test('a key right behind Chinese words is found', () {
      expect(apiKeyFromPaste('我的Key是$_gemini'), _gemini);
      expect(apiKeyFromPaste('我的Key是$_claude，请保存'), _claude);
    });

    test('a key in a sentence is found by how it begins', () {
      expect(apiKeyFromPaste('Here is my key, please keep it: $_claude thanks'),
          _claude);
      expect(apiKeyFromPaste('我的 Key 是 $_gemini，请保存'), _gemini);
      expect(apiKeyFromPaste('$_grok (made today, for the phone) $_grok'),
          _grok);
    });

    test('what cannot be a key is none', () {
      for (final copied in <String?>[
        null,
        '',
        '   \n ',
        'hello',
        'sk-short',
        'A longer sentence that somebody copied from a page about lunch.',
        'internationalization-and-localization',
        '1234567890123456789012345',
        '+1 (555) 010-1234 5550101234 555',
        'https://aistudio.google.com/apikey?project=0123456789',
        'aistudio.google.com/apikey0123456789',
        'platform1234567890.example.com',
        'someone.with.a.long.name2026@example.com',
        'IMG_20260102_030405678.jpeg',
        '早餐吃了两个包子和一杯豆浆，大约四百五十千卡，午饭还没吃',
        'x' * 6000,
      ]) {
        expect(apiKeyFromPaste(copied), isNull, reason: copied);
      }
    });

    test('of two keys neither is picked', () {
      expect(apiKeyFromPaste('$_claude $_gemini'), isNull);
      expect(apiKeyFromPaste('$_claude\n$_openai'), isNull);
      expect(apiKeyFromPaste('$_glm $_doubao'), isNull);
    });
  });

  test('isKeyOfAnother: a beginning the service never uses', () {
    for (final id in ['gemini', 'anthropic', 'openrouter', 'xai']) {
      expect(isKeyOfAnother(_deepseek, id), isTrue, reason: id);
      expect(isKeyOfAnother(_doubao, id), isFalse, reason: id);
    }
    for (final id in ['openai', 'deepseek', 'qwen']) {
      expect(isKeyOfAnother(_deepseek, id), isFalse, reason: id);
      expect(isKeyOfAnother(_claude, id), isTrue, reason: id);
    }
    expect(isKeyOfAnother(_gemini, 'gemini'), isFalse);
    expect(isKeyOfAnother(_geminiNew, 'gemini'), isFalse);
    expect(isKeyOfAnother('sk-0123', 'gemini'), isFalse);
  });

  group('apiKeyOwner', () {
    test('names the service only where its keys have a beginning of their '
        'own', () {
      expect({for (final key in _keys) key: apiKeyOwner(key)}, {
        _gemini: 'gemini',
        _geminiNew: 'gemini',
        _claude: 'anthropic',
        _openai: 'openai',
        _router: 'openrouter',
        _grok: 'xai',
        _deepseek: null,
        _glm: null,
        _doubao: null,
      });
    });

    test('says nothing of a key that is not typed to the end', () {
      expect(apiKeyOwner('sk-ant-api03-made'), isNull);
      expect(apiKeyOwner('AIza'), isNull);
      expect(apiKeyOwner(''), isNull);
    });
  });
}
