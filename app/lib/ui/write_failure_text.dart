/// What a screen says when a write to the food log failed.
///
/// "Try again" does not help while the phone's storage is full: every try
/// ends the same way until there is room. So that is said instead, whatever
/// was being written.
library;

import '../data/db.dart' show isStorageFull;
import '../l10n/app_localizations.dart';

/// [otherwise], the screen's own sentence for a write that failed with
/// [error], unless the phone's storage is full.
String writeFailedText(AppLocalizations l, Object error, String otherwise) =>
    isStorageFull(error) ? l.errStorageFull : otherwise;
