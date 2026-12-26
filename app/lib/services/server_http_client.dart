/// The one way a request reaches the user's own server.
///
/// ServerAnalyzer, ServerLookupClient and the Garmin fetch each send
/// through an [HttpsOnlyServerClient] wrapped around whatever client they
/// were given. It is the choke point for the https rule
/// (core/server_transport.dart): a request whose address the app sends
/// nothing to — not https:// while the switch is on; a debug build keeps
/// http:// to the phone itself — never reaches the network, so a server
/// method added later cannot send to such an address by forgetting a
/// check. The per-method checks in those three stay only where they word
/// what the user sees.
///
/// It is the choke point for the upload key too: a request carrying
/// X-API-Key goes only to the host the key is saved for, and only with
/// that key's text as it is saved at the moment of the request
/// (AppSettings.serverKeyFor). Each request reads the saved address and key
/// as it is built, so with the address changed before the key (the address
/// field saves as the key field is tapped, and the Restaurant nutrition
/// group asks the new address what it supports at once) the previous
/// server's key went to the new host (review of PR 74). Checking the host
/// alone still let a request built with the previous key, whose address was
/// read after a wait (a leftover estimate decoding, or waiting out a busy
/// server, as a setup link was confirmed), go to the new host once the new
/// key was bound there. The text of a key saved for one host now goes to no
/// other, whichever path sends and whenever it read the key. The key and
/// its host are stored and read as one value (AppSettings), so the
/// background run, whose address may have been read before a change, never
/// holds a key paired with another key's host either.
///
/// It also turns redirects off. dart:io follows a 3xx by itself and
/// copies every header but Authorization and Cookie onto the next
/// request, so an https:// server (or something answering for it) that
/// redirected to an http:// address got the X-API-Key upload key sent
/// there in clear, and the reply read there taken as the server's
/// (review of the privacy lane, finding 3). With redirects off a 3xx is
/// an answer like any other: the callers already read it as a portal or
/// proxy page, never as the server.
///
/// A handshake that fails the same way every time is named
/// ([ServerHandshakeException]): a certificate that fails verification
/// (settings-5), or an answer that is not TLS at all (an http port at an
/// https:// address). dart:io's HandshakeException passes through
/// package:http unwrapped, and the analyzer took each for a dropped
/// connection, retried in place. Verification itself is untouched.
///
/// And nothing goes to the server in the mainland edition, which has none
/// (core/mainland_edition.dart mainlandRefuses).
library;

import 'dart:io' show CertificateException, HandshakeException, TlsException;

import 'package:http/http.dart' as http;

import '../core/mainland_edition.dart' show mainlandRefuses;
import '../core/server_transport.dart'
    show
        kServerKeyOtherHostMessage,
        kServerNeedsHttpsMessage,
        serverAddressRefused,
        serverCertificateMessage,
        serverNotHttpsMessage;
import 'connect_limit.dart';

/// Raised instead of sending a request to an address the app sends
/// nothing to. A ClientException, so every caller's transport handling
/// treats it as a request that could not be made.
class ServerNeedsHttpsException extends http.ClientException {
  ServerNeedsHttpsException(Uri url) : super(kServerNeedsHttpsMessage, url);
}

/// Raised instead of sending the upload key to a host it was not saved
/// for. A ClientException, like [ServerNeedsHttpsException].
class ServerKeyOtherHostException extends http.ClientException {
  ServerKeyOtherHostException(Uri url)
      : super(kServerKeyOtherHostMessage, url);
}

/// Raised when the TLS handshake with the address fails in a way the same
/// request 5 s later fails again: [ServerCertificateException] or
/// [ServerNotHttpsException]. A ClientException, so every caller's
/// transport handling still treats it as a request that could not be made;
/// the analyzer reads it as one a retry in place cannot fix (the photo is
/// kept for a later scan). [message] is the line for it with the system's
/// own reason after it, on one line.
abstract class ServerHandshakeException extends http.ClientException {
  ServerHandshakeException(String line, Uri url, TlsException cause)
      : super('$line (${(cause.osError?.message ?? cause.message).trim()})',
            url);
}

/// The address's https certificate fails verification (expired, from an
/// authority the phone does not trust, for another host, or the phone's
/// date is wrong): [serverCertificateMessage], which names the host asked.
class ServerCertificateException extends ServerHandshakeException {
  ServerCertificateException(Uri url, TlsException cause)
      : super(serverCertificateMessage(url.host), url, cause);

  /// Whether [e] is a certificate that failed verification, as dart:io
  /// reports it: a CertificateException, or a HandshakeException whose
  /// reason is BoringSSL's CERTIFICATE_VERIFY_FAILED. Any other TLS failure
  /// (a handshake cut off by the network) is not.
  static bool isCertificateFailure(Object e) =>
      e is CertificateException ||
      (e is HandshakeException &&
          e.toString().contains('CERTIFICATE_VERIFY_FAILED'));
}

/// What answered at the address does not speak TLS at all: an http port
/// at an https:// address, or a Wi-Fi sign-in page answering in plain
/// text ([serverNotHttpsMessage], naming the host asked).
class ServerNotHttpsException extends ServerHandshakeException {
  ServerNotHttpsException(Uri url, TlsException cause)
      : super(serverNotHttpsMessage(url.host), url, cause);

  /// Whether [e] is such an answer, as dart:io reports it: a
  /// HandshakeException whose reason is BoringSSL's WRONG_VERSION_NUMBER
  /// (the first bytes back were not a TLS record, e.g. 'HTTP/1.1 400').
  /// A handshake cut off ('Connection terminated during handshake') is
  /// not: that may be the network, and a retry may get through.
  static bool isNotTls(Object e) =>
      e is HandshakeException &&
      e.toString().contains('WRONG_VERSION_NUMBER');
}

class HttpsOnlyServerClient extends http.BaseClient {
  HttpsOnlyServerClient(this._inner, {required this.keyFor});

  /// [client] (a new http.Client when null) behind the https rule and the
  /// key's host; one that already is an [HttpsOnlyServerClient] as it is.
  static HttpsOnlyServerClient wrap(http.Client? client,
          {required String? Function(String host) keyFor}) =>
      client is HttpsOnlyServerClient
          ? client
          : HttpsOnlyServerClient(client ?? connectLimitedClient(), keyFor: keyFor);

  final http.Client _inner;

  /// Reads the text of the upload key that may go to a host (AppSettings
  /// .serverKeyFor: the saved key while it is bound to that host; null when
  /// none may: no key, another host's, or one not bound yet), at each
  /// request. Required, so no call site can leave the key unchecked.
  final String? Function(String host) keyFor;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (serverAddressRefused(request.url.toString())) {
      throw ServerNeedsHttpsException(request.url);
    }
    // By its host: the Test page looks up the address of whichever AI
    // service is in use through this client too.
    if (mainlandRefuses(request.url)) {
      throw http.ClientException(
          'Not sent: not offered in this edition', request.url);
    }
    // Any spelling of the header (package:http's own map ignores case; a
    // request type with another map might not).
    final sent = [
      for (final MapEntry(:key, :value) in request.headers.entries)
        if (key.toLowerCase() == 'x-api-key') value,
    ];
    if (sent.isNotEmpty) {
      final allowed = keyFor(request.url.host.toLowerCase());
      if (allowed == null || sent.any((v) => v != allowed)) {
        throw ServerKeyOtherHostException(request.url);
      }
    }
    request.followRedirects = false;
    try {
      return await _inner.send(request);
    } on TlsException catch (e) {
      if (ServerCertificateException.isCertificateFailure(e)) {
        throw ServerCertificateException(request.url, e);
      }
      if (ServerNotHttpsException.isNotTls(e)) {
        throw ServerNotHttpsException(request.url, e);
      }
      rethrow;
    }
  }

  /// Not passed on: the client given may be shared with the other
  /// providers (MultiProviderAnalyzer hands one to all of them).
  @override
  void close() {}
}
