/// The app's own http client, with a limit on making the connection.
///
/// dart:io sets none, so a request to a machine that is switched off, or to
/// an address the network drops without a word, waited until the phone's
/// system gave up (more than a minute), and it is sent three times: a photo
/// said "Analyzing…" for about four minutes. The limits for the answer are
/// not changed: a server that took the connection may think for minutes.
library;

import 'dart:io' show HttpClient;

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart' show IOClient;

/// Long enough for a slow mobile network or a VPN; one that needs more is
/// tried again like any request that did not get through.
const Duration connectLimit = Duration(seconds: 20);

http.Client connectLimitedClient() =>
    IOClient(HttpClient()..connectionTimeout = connectLimit);
