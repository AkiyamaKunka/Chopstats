/// Whether the user still allows a send that a call is about to make.
///
/// A photo is decoded before it is sent, and a photo or a message that meets
/// a busy service is sent again after a wait; the waits of one call add up to
/// a minute or two. Someone who presses Stop Sharing meanwhile is told that
/// nothing more is sent. So a call that began with the user's consent asks
/// for it once more after the decode and after each wait. When the consent is
/// gone the call ends with the failure it already has, or with
/// [sendNotAllowedMessage] when nothing was sent yet.
library;

import '../settings/app_settings.dart';
import 'platform_decode.dart' show isHeadlessEngine;

/// What a call answers when the consent was withdrawn before its first send.
/// The photo pipeline gives its own outcome for it, as for a photo whose
/// recipient was not allowed when its turn came.
const String sendNotAllowedMessage =
    'Nothing was sent: this AI service is not allowed to receive your '
    'photos. Chopstats asks first the next time you add one.';

/// The consent of one call, from its start.
///
/// A call that began without a consent is not judged here: whether it may
/// start at all is decided before the analyzer is called (the questions of
/// ui/ai_consent.dart, and AiSendGate at each photo's send).
class ConsentWatch {
  /// [_settings] as the call starts: the recipient is the one chosen then,
  /// also when the user picks another provider or plan during a wait.
  ConsentWatch(this._settings) : _route = _settings.activeAiConsentRoute {
    _given = _settings.hasAiConsent(_route);
  }

  final AppSettings _settings;
  final String _route;
  late final bool _given;

  /// Whether the call may send. The background engine reads the answer
  /// from disk first, as AiSendGate does: the app open beside it may have
  /// withdrawn the consent. The app's own engine holds the answer itself and
  /// never re-reads it ([AppSettings.reloadAiConsent]).
  Future<bool> stillGiven() async {
    if (!_given) return true;
    if (isHeadlessEngine) {
      try {
        await _settings.reloadAiConsent();
      } catch (_) {
        // Cannot be re-read: this engine's own copy decides.
      }
    }
    return _settings.hasAiConsent(_route);
  }
}
