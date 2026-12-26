/// "Show me that meal": a tap on a Logged meals card (both phones), a meal
/// logged with the + Log button, whichever way, or cut by the leftovers
/// logged there (add_flow.dart; one described in words is logged later, and
/// asks once its row or the View of its message is tapped), the View on the
/// snackbar that answers a photo picked in the app once its screen was
/// closed (both phones) and, on Android, the View after a shared photo was
/// logged ask the app shell to go to the meal (HomeShell): Today, the meal
/// on screen and briefly ringed, or that day in History for a meal dated
/// another day. A tap on the cards' group summary (Android) asks for the
/// day of the group's newest meal, with nothing ringed ([MealReveal.dayOf]).
///
/// A tap on the daily summary's card (both phones) asks for the day the
/// card describes ([MealReveal.day]), again with nothing ringed.
///
/// The shell goes there at once when it can: the screens open over the
/// tabs that Back would close without asking (a History day, a Settings
/// page, an editor with nothing changed) are closed for it. Nothing is
/// closed or covered while a screen holds unsaved changes or runs its own
/// Save or Delete (its discard guard), a dialog, sheet or menu is open, or
/// a text field has the focus (but not the one of Search meals, whose words
/// are nothing to lose):
/// the request waits until that ends, if that is within
/// [MealReveals.waitLimit]. The View action is offered only while the
/// shell could go there at once ([MealReveals.canShowNow]), and is taken
/// away when that stops ([MealReveals.availability]).
library;

import 'package:flutter/foundation.dart'
    show ChangeNotifier, Listenable, VoidCallback, immutable;

import '../services/report/notifications.dart' show ReportNotifier;
import 'format.dart' show isoDate;
import 'photo_pipeline.dart' show PhotoOutcome, PhotoOutcomeKind;

/// One meal to show, by its id in the meals table: the meal itself,
/// ringed, or only its day ([MealReveal.dayOf]). Or a day by its date
/// ([MealReveal.day]).
@immutable
class MealReveal {
  const MealReveal(int this.mealId)
      : ring = true,
        day = null;

  /// The day [mealId] is dated on now, nothing ringed: what a tap on the
  /// Logged meals cards' group summary asks for, naming the group's newest
  /// card (ReportNotifier.mealGroupPayloadFor; PR80-B2, 2026-11-23). The
  /// shell goes there as for that meal, over the same screens and with
  /// the same wait: Today for a meal of today, else that day in History,
  /// and Today when the meal is gone. That day lists the meals the cards
  /// announce, also for a group left in the shade past midnight; Today,
  /// which the group first opened, lists none of them by then (PR80-B2
  /// review). Not the one meal ringed: the tap was on the group, and a
  /// tap on any line of the collapsed group is the summary's. A group
  /// whose meals span two days opens only the newest card's day; each
  /// card of the expanded group still goes to its own meal.
  const MealReveal.dayOf(int this.mealId)
      : ring = false,
        day = null;

  /// The day [day], nothing ringed: what a tap on the daily summary's card
  /// asks for, by the day the card describes
  /// (ReportNotifier.dayFromPayload). Today on that day. The card is often
  /// read the next morning, when Today is a new, empty day: then the day it
  /// describes opens in History, one with no meals too, whose page has the
  /// button that adds one.
  const MealReveal.day(String this.day)
      : mealId = null,
        ring = false;

  /// Null for [MealReveal.day].
  final int? mealId;

  /// The date (YYYY-MM-DD) of [MealReveal.day]; null for the others, whose
  /// meal says which day it is on.
  final String? day;

  /// Whether the meal itself is brought on screen and briefly ringed (a
  /// card, the View on a message); false for [MealReveal.dayOf] and
  /// [MealReveal.day].
  final bool ring;

  static const String _prefix = 'meal:';

  /// The payload of a Logged meals card for this meal
  /// (ReportNotifier.showMealCard): handed back by the plugin, on both
  /// phones, when the card is tapped. For [MealReveal.dayOf], the group
  /// summary's, as the notifier posts it after the card of [mealId]. Not
  /// for [MealReveal.day]: the notifier writes the daily card's, with its
  /// slot (ReportNotifier.dailySlotPayload).
  String get payload {
    assert(mealId != null, "the notifier writes the daily card's payload");
    final card = '$_prefix$mealId';
    return ring ? card : ReportNotifier.mealGroupPayloadFor(card);
  }

  /// The meal a card's [payload] names, the day of the meal the group
  /// summary's names ([MealReveal.dayOf]), or the day the daily summary's
  /// card describes ([MealReveal.day]); null for any other payload (a
  /// notice's none, a daily card's that names no day, anything malformed).
  static MealReveal? fromPayload(String? payload) {
    if (payload == null) return null;
    final day = ReportNotifier.dayFromPayload(payload);
    if (day != null) return MealReveal.day(isoDate(day));
    const group = ReportNotifier.mealGroupPayloadPrefix;
    if (payload.startsWith(group)) {
      final id = _cardMeal(payload.substring(group.length));
      return id == null ? null : MealReveal.dayOf(id);
    }
    final id = _cardMeal(payload);
    return id == null ? null : MealReveal(id);
  }

  /// The id of the meal a card's own payload names.
  static int? _cardMeal(String payload) {
    if (!payload.startsWith(_prefix)) return null;
    final digits = payload.substring(_prefix.length);
    if (!RegExp(r'^[0-9]{1,15}$').hasMatch(digits)) return null;
    final id = int.parse(digits);
    return id > 0 ? id : null;
  }

  @override
  bool operator ==(Object other) =>
      other is MealReveal &&
      other.mealId == mealId &&
      other.day == day &&
      other.ring == ring;

  @override
  int get hashCode => Object.hash(mealId, day, ring);

  @override
  String toString() => day != null
      ? 'MealReveal.day($day)'
      : ring
          ? 'MealReveal($mealId)'
          : 'MealReveal.dayOf($mealId)';
}

/// The meal a shared photo's verdict [o] logged or changed, for the View
/// on its snackbar: the new meal, or the meal its leftovers were deducted
/// from. Null for any other verdict, and for a photo that was not shared
/// (PhotoOutcome.shared): one picked in the add flow, or one the automatic
/// scan logged.
MealReveal? revealForShared(PhotoOutcome o) {
  if (!o.shared) return null;
  return revealForMeal(o);
}

/// The meal a verdict [o] logged or changed: the new meal of a save, or
/// the meal a leftover photo cut. Null for every other verdict, or without
/// a meal id.
MealReveal? revealForMeal(PhotoOutcome o) {
  if (o.kind != PhotoOutcomeKind.saved &&
      o.kind != PhotoOutcomeKind.leftoverApplied) {
    return null;
  }
  final id = o.mealId;
  return id == null || id <= 0 ? null : MealReveal(id);
}

/// Taps on this app's cards (both phones), turned into [MealReveal]
/// requests: [onTap] for one tapped while this engine runs
/// (ReportNotifier's onTap), [launch] for the one that started it. A
/// Logged meals card's payload names its meal, the cards' group summary
/// (Android) asks for the day of the group's newest meal
/// ([MealReveal.dayOf]), and the daily summary's card for the day it
/// describes ([MealReveal.day]); a notice asks for nothing and opens the
/// app where it was left.
///
/// One tap, one request: when Android recreates the activity for a tap
/// (its process had been stopped), the tap arrives as a new intent before
/// this engine listens, and the plugin hands it to [onTap] as soon as it
/// listens, during its init, and also reports it as the launch. So the
/// launch is not read once [onTap] has had a tap. On iPhone the plugin
/// keeps a tap that came before its init as the launch only.
class MealCardTaps {
  MealCardTaps(this._reveals);

  final MealReveals _reveals;
  bool _tapped = false;

  /// A card tapped while this engine runs.
  void onTap(String? payload) {
    _tapped = true;
    final reveal = MealReveal.fromPayload(payload);
    if (reveal != null) _reveals.request(reveal);
  }

  /// The card whose tap started this engine, read once the notifier is
  /// initialized ([launchPayload]: ReportNotifier.launchPayload).
  Future<void> launch(Future<String?> Function() launchPayload) async {
    if (_tapped) return;
    final payload = await launchPayload();
    if (_tapped) return; // a newer tap came meanwhile: it wins
    final reveal = MealReveal.fromPayload(payload);
    if (reveal != null) _reveals.request(reveal);
  }
}

/// Carries [MealReveal] requests to the app shell, which [attach]es once it
/// is up. One request waits at a time, the newest: a request made before
/// the shell is up (a cold start from a card), or while it cannot show it
/// (unsaved changes or a question open over it, or typing), is kept until
/// the shell takes it, for at most [waitLimit].
class MealReveals {
  MealReveals({DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;

  /// How long a request waits for the shell: a user who tapped a card
  /// while an editor held unsaved changes, a question was open or they
  /// were typing, and is still there a minute later, has moved on. They
  /// are not taken to the meal when that ends.
  static const Duration waitLimit = Duration(seconds: 60);

  final _Signal _availability = _Signal();

  /// Tells when [canShowNow] may have changed: a screen came or went over
  /// the tabs, one held or let go of unsaved changes, or the focus moved
  /// (the shell's [availabilityChanged]). The View on a message listens
  /// while it is up, and is taken away once it is no longer offered.
  Listenable get availability => _availability;

  /// The shell: [canShowNow] may have changed.
  void availabilityChanged() => _availability.ping();

  ({MealReveal reveal, DateTime at})? _waiting;
  VoidCallback? _wake;
  bool Function()? _canShow;

  /// Asks the shell to show [reveal]. It replaces any request still
  /// waiting.
  void request(MealReveal reveal) {
    _waiting = (reveal: reveal, at: _clock());
    try {
      _wake?.call();
    } catch (_) {
      // The shell asks again when it is next back on top.
    }
  }

  /// The request waiting to be shown, unless it waited longer than
  /// [waitLimit]: then it is dropped.
  MealReveal? get waiting {
    final w = _waiting;
    if (w == null) return null;
    final age = _clock().difference(w.at);
    if (age > waitLimit || age.isNegative) {
      _waiting = null;
      return null;
    }
    return w.reveal;
  }

  /// How many requests the shell has taken. A flow that is closed for one
  /// of them reads here that the app is on its way to another meal than its
  /// own: the request itself no longer waits by then.
  int get taken => _taken;
  int _taken = 0;

  /// Takes [waiting] (the shell shows it now).
  MealReveal? take() {
    final r = waiting;
    _waiting = null;
    if (r != null) _taken++;
    return r;
  }

  /// The app is on its way somewhere else: the user picked a shortcut of the
  /// app icon, and the screens over the tabs close for it. A request still
  /// waiting is dropped, and a flow closed with them reads in [taken] that it
  /// asks for no meal of its own.
  void giveWay() {
    _waiting = null;
    _taken++;
  }

  /// Whether the shell could show a meal right now: it is up, nothing open
  /// over it holds unsaved changes or asks a question, and nobody is
  /// typing. The View action is offered only then. False with no shell, or
  /// when the shell cannot say.
  bool get canShowNow {
    try {
      return _canShow?.call() ?? false;
    } catch (_) {
      return false;
    }
  }

  /// The shell is up: [wake] is called for each request (and now, for one
  /// already waiting), and [canShowNow] answers [MealReveals.canShowNow].
  void attach(VoidCallback wake, {required bool Function() canShowNow}) {
    _wake = wake;
    _canShow = canShowNow;
    if (_waiting != null) wake();
  }

  /// The shell that attached [wake] is going.
  void detach(VoidCallback wake) {
    // ==, not identical: two tear-offs of one method are equal only.
    if (_wake != wake) return;
    _wake = null;
    _canShow = null;
  }
}

/// [MealReveals.availability]: notifyListeners is protected.
class _Signal extends ChangeNotifier {
  void ping() => notifyListeners();
}
