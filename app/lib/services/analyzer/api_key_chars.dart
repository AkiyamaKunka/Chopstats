/// A pasted API key that no request can carry (hunt h3-keysafe).
///
/// Every provider whose key the user pastes sends it in a request header
/// (Gemini in the address, percent-encoded). dart:io refuses a header value
/// with a character outside printable ASCII before anything leaves the
/// phone, and the FormatException it throws QUOTES the value: the key. A
/// zero-width or no-break space copied from a web page, an accented letter,
/// an emoji, a tab or a line break inside a key therefore failed as a
/// dropped connection, three tries and 15 s of waits per photo, under a
/// "network" line, with exception text that held the key. No provider's key
/// has such a character, or a space, so the analyzers check the key before
/// they build a request and fail at once, with no retry, with
/// [apiKeyUnsendableMessage], which never contains the key. The stored key
/// is not changed. The own server's upload key has its own check
/// (core/server_transport.dart).
library;

/// Whether [key], as it is sent (trimmed), holds only visible ASCII: `!`
/// to `~`, so no space, tab, line break or other control character, and
/// nothing past 0x7E.
bool apiKeySendable(String key) =>
    key.codeUnits.every((c) => c > 0x20 && c < 0x7F);

/// Where each key-paste provider's key is copied from, by provider id: the
/// sites the Settings key field's footer names (apiKeyFooter* in the ARB
/// files).
const Map<String, String> apiKeySites = {
  'gemini': 'aistudio.google.com/apikey',
  'openai': 'platform.openai.com/api-keys',
  'anthropic': 'console.anthropic.com',
  'qwen': 'bailian.console.aliyun.com',
  'doubao': 'console.volcengine.com/ark',
  'glm': 'open.bigmodel.cn',
  'deepseek': 'platform.deepseek.com',
  'xai': 'console.x.ai',
  'openrouter': 'openrouter.ai/keys',
};

/// The words [isApiKeyUnsendableMessage] and classifyAnalysisError
/// (core/outcome_kind.dart) know the line by.
const String _unsendableMarker = 'has a character no request can carry';

/// What a send with a key no request can carry reports, in English like
/// the analyzers' other lines; [provider] is the provider's label, [site]
/// its [apiKeySites] entry. It never quotes the key. classifyAnalysisError
/// gives it a kind of its own (AnalysisErrorKind.unsendableKey): photos and
/// the chat say what is wrong with the key, in Test This Provider's words,
/// and the automatic scan pauses at it instead of failing every photo.
String apiKeyUnsendableMessage(String provider, String site) =>
    'The app rejected the API key before sending it to $provider: it '
    '$_unsendableMarker (an invisible space or a letter picked up by a '
    'copy, perhaps). Copy the key again from $site into Settings.';

/// Whether [message] is an [apiKeyUnsendableMessage].
bool isApiKeyUnsendableMessage(String? message) =>
    message != null && message.contains(_unsendableMarker);
