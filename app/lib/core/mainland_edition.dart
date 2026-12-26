/// The mainland edition: what the app is on an iPhone whose App Store
/// country is mainland China. The only AI services there are those of
/// [mainlandProviders]. Everywhere else nothing changes, and an Android
/// phone never has the edition.
///
/// It is one app for every country, and an App Store country can change:
/// what the user chose and saved before stays as it is stored, and is in
/// use again when the country is another one (AppSettings.provider).
///
/// services/store/storefront.dart asks the App Store, and AppSettings keeps
/// the answer.
library;

import 'package:flutter/foundation.dart';

/// Off: the edition is on nowhere, the App Store is never asked, and nothing
/// about it is stored. Turned on in the release that goes to the mainland's
/// App Store.
const bool mainlandEditionReleased = false;

/// The edition's AI services, as AiProvider names; the first is the one in
/// use while none has a key. A service is added here, with its host in
/// [mainlandHosts], once the edition may offer it.
const List<String> mainlandProviders = ['qwen'];

/// The hosts [mainlandProviders] answer at ([mainlandRefuses]).
const List<String> mainlandHosts = ['dashscope.aliyuncs.com'];

/// The app's filing number, for About. Filled in when it is granted; '' = no
/// row.
const String mainlandFilingNumber = '';

/// The base address of the edition's help and privacy pages, without a slash
/// at the end. Not on the domain of the app's filing, where a web page needs
/// a filing of its own. Filled in when they are up; '' = the GitHub pages, as
/// everywhere.
const String mainlandSite = '';

/// Only for a developer's own build: `--dart-define=CHOPSTATS_MAINLAND=true`
/// turns the edition on whatever the App Store says. Never in a release
/// build ([mainlandForced]), and never passed by a script or a workflow.
const bool mainlandEditionForced = bool.fromEnvironment('CHOPSTATS_MAINLAND');

/// Tests only: the edition on or off whatever else is said here. Null
/// (always, outside tests) = [mainlandEdition] works it out.
@visibleForTesting
bool? debugMainlandEditionOverride;

/// Tests only: runs a test with [mainlandEditionReleased] in the other
/// position. Null (always, outside tests) = the constant.
@visibleForTesting
bool? debugMainlandEditionReleasedOverride;

/// The App Store's last known answer to whether its country is mainland
/// China; null while there is none. Set by AppSettings only, and each
/// engine has its own.
bool? mainlandStoreAnswer;

/// Whether the App Store is asked for its country at all: on an iPhone, once
/// the edition is released.
bool get asksAppStoreCountry =>
    (debugMainlandEditionReleasedOverride ?? mainlandEditionReleased) &&
    defaultTargetPlatform == TargetPlatform.iOS;

/// Whether the app is the mainland edition right now.
bool get mainlandEdition =>
    debugMainlandEditionOverride ??
    (mainlandForced() ||
        (asksAppStoreCountry && (mainlandStoreAnswer ?? false)));

/// Whether [mainlandEditionForced] counts. The parameters are for its test.
@visibleForTesting
bool mainlandForced(
        {bool defined = mainlandEditionForced, bool release = kReleaseMode}) =>
    defined && !release;

/// Whether the edition lets no request go to [url]: any host but those of
/// its own AI services, the user's own server among them. Asked at each
/// request, where one leaves the app (MultiProviderAnalyzer,
/// HttpsOnlyServerClient).
bool mainlandRefuses(Uri url) =>
    mainlandEdition && !mainlandHosts.contains(url.host);
