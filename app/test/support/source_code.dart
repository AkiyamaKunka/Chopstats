/// Reading the app's own source text in a gate test: Dart, Swift and Kotlin
/// files with their comments taken out, and the braced body of a block.
///
/// A gate that greps raw source is satisfied by a commented-out line and
/// tripped by a comment that names the thing it looks for. [codeOf] keeps
/// string literals and drops `//` and (nested) `/* */` comments, so pins
/// match code only. It is a lexer for this repo's sources, not a parser:
/// quotes, triple quotes, escapes and Dart raw strings are handled; string
/// interpolation is kept as it is written.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The app's root: the nearest directory up from the test run's working
/// directory that has a pubspec.yaml.
Directory appRoot() {
  var dir = Directory.current;
  while (!File('${dir.path}/pubspec.yaml').existsSync()) {
    dir = dir.parent;
  }
  return dir;
}

/// The text of [path], relative to [appRoot].
String appSource(String path) {
  final file = File('${appRoot().path}/$path');
  expect(file.existsSync(), isTrue, reason: '${file.path} missing');
  return file.readAsStringSync();
}

bool _identifierChar(String c) => RegExp(r'[A-Za-z0-9_$]').hasMatch(c);

/// The end (exclusive) of the string literal that opens at [i] in [s].
int _stringEnd(String s, int i) {
  final quote = s[i];
  final triple = s.startsWith(quote * 3, i);
  final close = triple ? quote * 3 : quote;
  final raw = i > 0 &&
      s[i - 1] == 'r' &&
      (i < 2 || !_identifierChar(s[i - 2]));
  var j = i + close.length;
  while (j < s.length && !s.startsWith(close, j)) {
    if (!raw && s[j] == r'\') j++;
    j++;
  }
  return j + close.length > s.length ? s.length : j + close.length;
}

/// [source] without its comments; string literals and line breaks kept,
/// so line-based reading still works.
String codeOf(String source) {
  final out = StringBuffer();
  var i = 0;
  while (i < source.length) {
    final c = source[i];
    if (c == '"' || c == "'") {
      final end = _stringEnd(source, i);
      out.write(source.substring(i, end));
      i = end;
    } else if (source.startsWith('//', i)) {
      final end = source.indexOf('\n', i);
      i = end < 0 ? source.length : end;
    } else if (source.startsWith('/*', i)) {
      var depth = 1;
      var j = i + 2;
      while (j < source.length && depth > 0) {
        if (source.startsWith('/*', j)) {
          depth++;
          j += 2;
        } else if (source.startsWith('*/', j)) {
          depth--;
          j += 2;
        } else {
          if (source[j] == '\n') out.write('\n');
          j++;
        }
      }
      out.write(' ');
      i = j;
    } else {
      out.write(c);
      i++;
    }
  }
  return out.toString();
}

/// The string literals of [source], without their quotes and without the
/// ones in comments. Literals with only white space between them come as
/// one, as Dart joins them.
List<String> stringsOf(String source) {
  final code = codeOf(source);
  final out = <String>[];
  var joined = false;
  var i = 0;
  while (i < code.length) {
    final c = code[i];
    if (c != '"' && c != "'") {
      if (c.trim().isNotEmpty) joined = false;
      i++;
      continue;
    }
    final quotes = code.startsWith(c * 3, i) ? 3 : 1;
    final end = _stringEnd(code, i);
    final text = code.substring(i + quotes, end - quotes);
    if (joined) {
      out.last += text;
    } else {
      out.add(text);
    }
    joined = true;
    i = end;
  }
  return out;
}

/// [code] with every run of whitespace made one space.
String squeezed(String code) => code.replaceAll(RegExp(r'\s+'), ' ').trim();

/// The braced block that opens at the first `{` at or after [from] in
/// [code] (from [codeOf]), braces included. Braces inside string literals
/// do not count.
String braceBlock(String code, int from) {
  final open = code.indexOf('{', from);
  expect(open, isNot(-1), reason: 'no block after offset $from');
  var depth = 0;
  var i = open;
  while (i < code.length) {
    final c = code[i];
    if (c == '"' || c == "'") {
      i = _stringEnd(code, i);
      continue;
    }
    if (c == '{') depth++;
    if (c == '}' && --depth == 0) return code.substring(open, i + 1);
    i++;
  }
  fail('the block at offset $open never closes');
}

/// The body of the one declaration in [code] that starts with [opening]
/// (its first `{` after it, through the matching `}`). Fails when
/// [opening] is missing or appears more than once.
String blockAfter(String code, String opening) {
  expect(opening.allMatches(code), hasLength(1),
      reason: '"$opening" should appear exactly once');
  return braceBlock(code, code.indexOf(opening) + opening.length);
}
