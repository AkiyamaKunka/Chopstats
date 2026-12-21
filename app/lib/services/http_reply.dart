/// Reads the replies of the AI services and of the user's own server.
library;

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
