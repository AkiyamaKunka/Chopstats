/// The last group of Settings: where to get help, and which version this
/// is. In the mainland edition (core/mainland_edition.dart) also which AI
/// model the app uses and, once it has one, its filing number: both have to
/// be shown there.
///
/// The rows only lead to pages in the browser. The app itself asks no
/// server whether a newer version is out: the App Store and Google Play
/// say so on their own, and the Android build from GitHub, which no store
/// updates, points to the releases.
library;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';

import '../../../core/app_channel.dart' show photoLibraryInBuild;
import '../../../core/mainland_edition.dart';
import '../../../services/backup/backup_files.dart' show kAppVersion;
import '../../l10n.dart';
import '../../provider_names.dart' show providerLabel;
import '../../widgets/grouped.dart';

const _repo = 'https://github.com/AkiyamaKunka/Chopstats';

/// Where Help & Feedback leads. On iPhone the support page, the one the
/// App Store page links to; on Android the README's questions, because the
/// support page describes the iPhone app. In Chinese, the Chinese part of
/// either. In the mainland edition the page of its own [site], once there is
/// one; the parameter is for the test.
Uri helpPageUri({required bool zh, String site = mainlandSite}) =>
    Uri.parse(switch ((
      defaultTargetPlatform == TargetPlatform.android,
      zh
    )) {
      _ when mainlandEdition && site.isNotEmpty => '$site/help.html',
      (false, false) => '$_repo/blob/main/docs/SUPPORT.md',
      (false, true) => '$_repo/blob/main/docs/SUPPORT.md#中文',
      (true, false) => '$_repo/blob/main/README.md#questions',
      (true, true) => '$_repo/blob/main/README.zh-CN.md#常见问题',
    });

/// The newest version for Android, with its APK.
final Uri releasesPageUri = Uri.parse('$_repo/releases/latest');

/// Where a filing number can be looked up; its row has to lead there.
final Uri filingPageUri = Uri.parse('https://beian.miit.gov.cn/');

class AboutSection extends StatelessWidget {
  const AboutSection(
      {super.key,
      required this.onOpenPage,
      this.filingNumber = mainlandFilingNumber});

  /// Opens a page in the browser; the Settings screen owns the opener, and
  /// says the page's address when it cannot be opened.
  final void Function(Uri page) onOpenPage;

  /// The mainland edition's filing number; '' = no row. A test gives one.
  final String filingNumber;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final help = helpPageUri(zh: l.localeName.startsWith('zh'));
    final releases = defaultTargetPlatform == TargetPlatform.android &&
            photoLibraryInBuild
        ? releasesPageUri
        : null;
    return GroupedSection(
      children: [
        GroupedRow(
          key: const Key('helpRow'),
          icon: Icons.help_outline,
          iconColor: scheme.primary,
          title: l.settingsRowHelp,
          onTap: () => onOpenPage(help),
          linkUrl: help,
        ),
        GroupedRow(
          key: const Key('versionRow'),
          icon: Icons.info_outline,
          iconColor: scheme.secondary,
          title: l.settingsRowVersion,
          value: kAppVersion,
          subtitle: releases == null ? null : Text(l.versionNewOnGitHub),
          onTap: releases == null ? null : () => onOpenPage(releases),
          linkUrl: releases,
        ),
        if (mainlandEdition) ...[
          GroupedRow(
            key: const Key('aiModelRow'),
            icon: Icons.auto_awesome_outlined,
            iconColor: scheme.tertiary,
            title: l.aiModelRowMainland,
            value: mainlandProviders.map(providerLabel).join(' · '),
          ),
          if (filingNumber.isNotEmpty)
            GroupedRow(
              key: const Key('filingRow'),
              icon: Icons.verified_outlined,
              iconColor: scheme.primary,
              title: l.filingRowMainland,
              value: filingNumber,
              onTap: () => onOpenPage(filingPageUri),
              linkUrl: filingPageUri,
            ),
        ],
      ],
    );
  }
}
