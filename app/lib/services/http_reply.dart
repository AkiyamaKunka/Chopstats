/// Reads the replies of the AI services and of the user's own server.
library;

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

/// The most that is read of one reply, in bytes after decompression. The
/// answers are far below it: a photo's numbers are a few KB, and a
/// restaurant lookup is planned with 20,000 tokens of search results. It is
/// not set higher because the reply is parsed next, and a crafted list of
/// empty objects then takes about 80 times its size in memory.
const int kMaxReplyBytes = 4 * 1024 * 1024;

/// [reply] with its body, for `client.send(request).then(readReply)`. A time
/// limit put after that covers the body too: one that stalls half way must
/// not hang the caller.
///
/// A body over [kMaxReplyBytes] is not read to its end: the connection is
/// dropped, and the reply comes back with its status and `null` for a body.
/// That is JSON without an answer in it, which every caller already treats
/// as a reply of the wrong shape: the photo or the paid lookup is not sent
/// again. (An empty body reads as a Wi-Fi sign-in page, and those are asked
/// again until the service answers.)
///
/// The bytes are counted as they are unpacked, since 400 KB of gzip can hold
/// 400 MB.
Future<http.Response> readReply(http.StreamedResponse reply) async {
  var size = 0;
  final body = await http.ByteStream(reply.stream.takeWhile((chunk) {
    size += chunk.length;
    return size <= kMaxReplyBytes;
  })).toBytes();
  return http.Response.bytes(
      size <= kMaxReplyBytes ? body : utf8.encode('null'), reply.statusCode,
      request: reply.request,
      headers: reply.headers,
      isRedirect: reply.isRedirect,
      persistentConnection: reply.persistentConnection,
      reasonPhrase: reply.reasonPhrase);
}

/// Sends [request] and reads its reply ([readReply]), both within [limit].
///
/// At the limit the request is closed and a [TimeoutException] thrown. A
/// time limit alone only stops the waiting: the upload would go on, using
/// the phone's connection and data for an answer that nobody reads.
Future<http.Response> sendWithin(
    http.Client client, http.Request request, Duration limit) async {
  final gaveUp = Completer<void>();
  final sent = http.AbortableRequest(request.method, request.url,
      abortTrigger: gaveUp.future)
    ..followRedirects = request.followRedirects
    ..maxRedirects = request.maxRedirects
    ..persistentConnection = request.persistentConnection
    ..headers.addAll(request.headers)
    ..bodyBytes = request.bodyBytes;
  try {
    return await client.send(sent).then(readReply).timeout(limit);
  } on TimeoutException {
    gaveUp.complete();
    rethrow;
  }
}

/// How long [reply] asks to wait before the next request: its Retry-After
/// header in seconds, the form the AI services and the own server send.
/// Null: none, or one that names a date.
Duration? retryAfterOf(http.BaseResponse reply) {
  final seconds = int.tryParse(reply.headers['retry-after']?.trim() ?? '');
  return seconds == null || seconds <= 0 ? null : Duration(seconds: seconds);
}
