// sendWithin over a real connection, in a file of its own: a widget test
// binding answers every HttpClient with a 400.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:calorie_tracker/services/http_reply.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

void main() {
  test('no answer within the limit: the request is closed, not only given up '
      'on', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    final received = StringBuffer();
    final hungUp = Completer<void>();
    server.listen((socket) {
      // Reads the request and never answers.
      socket.listen((bytes) => received.write(utf8.decode(bytes)),
          onError: (Object _) {}, onDone: () {
        socket.destroy();
        hungUp.complete();
      });
    });
    final client = http.Client();
    addTearDown(client.close);
    final request = http.Request('POST',
        Uri.parse('http://${server.address.host}:${server.port}/'))
      ..headers['X-Test'] = 'kept'
      ..body = 'photo';
    await expectLater(
        sendWithin(client, request, const Duration(milliseconds: 500)),
        throwsA(isA<TimeoutException>()));
    await hungUp.future.timeout(const Duration(seconds: 10));
    expect('$received'.toLowerCase(), contains('x-test: kept'));
    expect('$received', endsWith('photo'));
  });

  test('an answer in time is read as ever', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((req) async {
      final said = await utf8.decodeStream(req);
      req.response
        ..statusCode = 201
        ..write('got $said');
      await req.response.close();
    });
    final client = http.Client();
    addTearDown(client.close);
    final reply = await sendWithin(
        client,
        http.Request('POST',
            Uri.parse('http://${server.address.host}:${server.port}/'))
          ..body = 'photo',
        const Duration(seconds: 30));
    expect((reply.statusCode, reply.body), (201, 'got photo'));
  });
}
