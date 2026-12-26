/// What a photo step (Recent photos, Leftovers) says when Chopstats may see
/// only some of the photos, or none. iPhone only: without full access
/// Android's own picker is the photo step.
library;

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/material.dart';

import '../../services/photo/photo_library.dart'
    show PhotoAccessFix, reselectPhotoAccess;
import '../l10n.dart';

/// Whether the phone's own dialog can widen the app's photo access without
/// leaving the app: Android 14 and later. On an iPhone only the Settings app
/// gives access to every photo.
bool get fixesPhotoAccessInPlace =>
    defaultTargetPlatform == TargetPlatform.android;

/// The way to full photo access for Watch Camera Roll: on Android the
/// reselect dialog, or system settings ([open]) when it cannot help (no
/// access before or after it: a permanent denial, below Android 14, an
/// error); on iPhone system settings.
Future<void> fixPhotoAccess(Future<void> Function()? open) async {
  if (fixesPhotoAccessInPlace &&
      await reselectPhotoAccess() != PhotoAccessFix.openSettings) {
    return;
  }
  await open?.call();
}

/// Says why photos are missing and offers the rest. Shown above the photos
/// AND in place of "no recent photos": with none chosen, the camera roll is
/// not empty.
class LimitedPhotosNote extends StatefulWidget {
  const LimitedPhotosNote(
      {super.key,
      required this.onChosen,
      required this.openSystemSettings,
      this.padding = const EdgeInsets.fromLTRB(12, 8, 12, 0)});

  /// The user is back from choosing photos: they are to be listed again.
  final VoidCallback onChosen;
  final Future<void> Function()? openSystemSettings;
  final EdgeInsetsGeometry padding;

  @override
  State<LimitedPhotosNote> createState() => _LimitedPhotosNoteState();
}

class _LimitedPhotosNoteState extends State<LimitedPhotosNote> {
  /// Set from the tap until Apple's page is closed again. A second tap before
  /// it has come up would put another one on top of it.
  bool _choosing = false;

  /// Apple's page for choosing which photos Chopstats may see, or system
  /// settings when it can't be shown. The call comes back when the page
  /// closes.
  Future<void> _chooseMore() async {
    if (_choosing) return;
    _choosing = true;
    try {
      if (await reselectPhotoAccess() == PhotoAccessFix.openSettings) {
        await widget.openSystemSettings?.call();
      }
    } finally {
      _choosing = false;
    }
    if (mounted) widget.onChosen();
  }

  @override
  Widget build(BuildContext context) {
    final open = widget.openSystemSettings;
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final style = TextButton.styleFrom(padding: EdgeInsets.zero);
    return Padding(
      padding: widget.padding,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.photo_library_outlined, size: 16, color: muted),
          const SizedBox(width: 8),
          // Buttons UNDER the text, not beside it: at large text sizes a
          // side-by-side button would squeeze the sentence to nothing.
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  context.l10n.addPhotosLimited,
                  style: Theme.of(context)
                      .textTheme
                      .bodySmall
                      ?.copyWith(color: muted),
                ),
                TextButton(
                  key: const Key('addPhotosChooseMore'),
                  style: style,
                  onPressed: _chooseMore,
                  child: Text(context.l10n.addPhotosChooseMore),
                ),
                if (open != null)
                  TextButton(
                    key: const Key('addPhotosLimitedSettings'),
                    style: style,
                    onPressed: () => open(),
                    child: Text(context.l10n.openSystemSettings),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// No photo may be seen: says so, with the way to change it and the one that
/// needs no access. Not "no recent photos": once iOS no longer asks, that was
/// a dead end.
class PhotosDeniedNote extends StatelessWidget {
  const PhotosDeniedNote(
      {super.key,
      required this.textKey,
      required this.settingsKey,
      required this.openSystemSettings});

  final Key textKey;
  final Key settingsKey;
  final Future<void> Function()? openSystemSettings;

  @override
  Widget build(BuildContext context) {
    final open = openSystemSettings;
    return Center(
      // Scrolls at large text, where it is taller than a small phone.
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          children: [
            Text(
              context.l10n.photoPermissionDenied,
              key: textKey,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              context.l10n.photoPermissionShareInstead,
              key: const Key('photoPermissionShareInstead'),
              textAlign: TextAlign.center,
            ),
            if (open != null) ...[
              const SizedBox(height: 12),
              FilledButton.tonal(
                key: settingsKey,
                onPressed: () => open(),
                child: Text(context.l10n.openSystemSettings),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
