/// The mainland edition's one dialog of its own (core/mainland_edition.dart),
/// over the first screen: where the food log is kept, which company gets
/// photos and descriptions, and that it gets none before the user allows it.
/// It asks for nothing itself: that question is the consent dialog's
/// (ai_consent.dart), at the first use.
///
/// The app shell shows it, once, before its other questions (app.dart).
library;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart' as launcher;

import '../core/mainland_edition.dart' show mainlandEdition;
import 'l10n.dart';
import 'screens/settings_screen.dart' show privacyPolicyUri;
import 'services.dart' show OwedNotice;
import 'theme/app_dialog.dart';

/// Set once the dialog was closed on this phone.
const String mainlandNoticeSeenPrefsKey = 'mainland_edition.notice_seen';

/// The dialog as the shell owes it. Outside the edition it is never owed,
/// and nothing about it is stored. [setUpKept] as in [OwedNotice];
/// [onClosed] hears that it was closed.
OwedNotice mainlandNotice(SharedPreferences prefs,
        {bool Function()? setUpKept, VoidCallback? onClosed}) =>
    OwedNotice(
        pending: () =>
            mainlandEdition &&
            !(prefs.getBool(mainlandNoticeSeenPrefsKey) ?? false),
        shown: () async {
          final stored = prefs.setBool(mainlandNoticeSeenPrefsKey, true);
          onClosed?.call();
          await stored;
        },
        setUpKept: setUpKept);

/// Shows the dialog; done once it is closed. A tap beside it does not close
/// it. [setUpKept]: it also says that the AI service set up before is kept.
/// [openUrl] stands in for the browser in tests.
Future<void> showMainlandNotice(BuildContext context,
        {bool setUpKept = false, Future<bool> Function(Uri url)? openUrl}) =>
    showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) =>
            _MainlandNotice(setUpKept: setUpKept, openUrl: openUrl));

class _MainlandNotice extends StatefulWidget {
  const _MainlandNotice({required this.setUpKept, this.openUrl});
  final bool setUpKept;
  final Future<bool> Function(Uri url)? openUrl;

  @override
  State<_MainlandNotice> createState() => _MainlandNoticeState();
}

class _MainlandNoticeState extends State<_MainlandNotice> {
  /// The privacy policy's address, once the browser did not open it: said
  /// here, as a message under a dialog cannot be read.
  String? _address;

  Future<void> _openPrivacyPolicy() async {
    final page = privacyPolicyUri;
    final open = widget.openUrl ??
        (uri) => launcher.launchUrl(uri,
            mode: launcher.LaunchMode.externalApplication);
    var opened = false;
    try {
      opened = await open(page);
    } catch (_) {}
    if (opened || !mounted) return;
    setState(() => _address = page.toString());
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final address = _address;
    return appAlertDialog(
      key: const Key('mainlandNotice'),
      title: Text(l.firstLaunchTitleMainland),
      // The policy's link stands under the text, so the dialog has one
      // button: the one that goes on.
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text([
            l.firstLaunchBodyMainland,
            if (widget.setUpKept) l.firstLaunchKeptMainland,
            if (address != null) l.privacyOpenFailed(address),
          ].join('\n\n')),
          MergeSemantics(
            child: Semantics(
              link: true,
              child: TextButton(
                  key: const Key('mainlandNoticePrivacy'),
                  isSemanticButton: false,
                  style: TextButton.styleFrom(
                      padding: EdgeInsets.zero,
                      alignment: AlignmentDirectional.centerStart),
                  onPressed: _openPrivacyPolicy,
                  child: Text(l.settingsRowPrivacy)),
            ),
          ),
        ],
      ),
      actions: [
        FilledButton(
            key: const Key('mainlandNoticeOk'),
            onPressed: () => Navigator.of(context).pop(),
            child: Text(l.firstLaunchButtonMainland)),
      ],
    );
  }
}
