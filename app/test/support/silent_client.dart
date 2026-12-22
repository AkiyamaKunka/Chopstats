import 'dart:async';

import 'package:http/http.dart' as http;

/// A client whose requests never get an answer.
class SilentClient extends http.BaseClient {
  /// The requests made.
  int sent = 0;

  /// Those of them that the app closed.
  int closed = 0;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    sent++;
    final reply = Completer<http.StreamedResponse>();
    if (request case http.Abortable(:final abortTrigger?)) {
      unawaited(abortTrigger.then((_) {
        closed++;
        reply.completeError(http.RequestAbortedException(request.url));
      }));
    }
    return reply.future;
  }
}
