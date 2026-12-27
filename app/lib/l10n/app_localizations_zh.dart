// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Chinese (`zh`).
class AppLocalizationsZh extends AppLocalizations {
  AppLocalizationsZh([String locale = 'zh']) : super(locale);

  @override
  String get tabToday => '今天';

  @override
  String get tabHistory => '历史';

  @override
  String get tabBody => '身体';

  @override
  String get tabSettings => '设置';

  @override
  String kcalAmount(String kcal) {
    return '$kcal 千卡';
  }

  @override
  String mealItemLine(String name, String kcal) {
    return '$name：~$kcal';
  }

  @override
  String mealsToday(int count) {
    return '今天 $count 餐';
  }

  @override
  String get ringKcalToday => '千卡';

  @override
  String ringSemantics(String kcal) {
    return '今天已摄入 $kcal 千卡';
  }

  @override
  String ringSemanticsTypical(String kcal, String typical, String burnClause) {
    return '今天已摄入 $kcal 千卡，日常一天约 $typical 千卡$burnClause';
  }

  @override
  String ringSemanticsAboveTypical(
    String kcal,
    String typical,
    String burnClause,
  ) {
    return '今天已摄入 $kcal 千卡，日常一天约 $typical 千卡$burnClause（高于日常）';
  }

  @override
  String ringSemanticsBurn(String burn) {
    return '，含活动消耗 $burn 千卡';
  }

  @override
  String get privacyCopyAction => '复制';

  @override
  String todayTypicalLine(String kcal) {
    return '你平时一天 ~$kcal 千卡';
  }

  @override
  String get todayTypicalLater => '记录 3 天后，圆环会显示今天和平时的对比。';

  @override
  String todayPickedChecking(int current, int total) {
    String _temp0 = intl.Intl.pluralLogic(
      total,
      locale: localeName,
      other: '正在分析照片：第 $current 张，共 $total 张',
      one: '正在分析你选的照片',
    );
    return '$_temp0';
  }

  @override
  String get todayPickedNote => '分析好后会在这里显示结果。';

  @override
  String todayPickedWaiting(int count) {
    return '你选的 $count 张照片还没有分析';
  }

  @override
  String todayPickedRemove(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '不再记录这些照片',
      one: '不再记录这张照片',
    );
    return '$_temp0';
  }

  @override
  String todayPickedRemoved(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '不会再记录这些照片。',
      one: '不会再记录这张照片。',
    );
    return '$_temp0';
  }

  @override
  String get todayEmptyTitle => '今天还没有记录。';

  @override
  String get todayEmptyHint =>
      '点击下方「记录」，用照片、文字或手动输入添加一餐。打开「监控相册」后，新拍的食物照片会自动记录。';

  @override
  String get todayTurnOnWatch => '打开「监控相册」';

  @override
  String get todayEmptyHintWatching => '点击下方「记录」，用照片、文字或手动输入添加一餐。';

  @override
  String get todayEmptyHintWatchOn => '「监控相册」已打开，新拍的食物照片会自动记录。也可以点击下方「记录」添加一餐。';

  @override
  String get todayEmptyHintNoAi => '先设置一次 AI 服务，就能用照片或文字估算一餐。也可以点击下方「记录」手动输入。';

  @override
  String get setUpAi => '设置 AI';

  @override
  String get fabLog => '记录';

  @override
  String get shareDayTooltip => '把今天分享为图片';

  @override
  String get shareDayFailed => '没能把今天分享为图片，请再试一次。';

  @override
  String get shareThisDayTooltip => '把这一天分享为图片';

  @override
  String get shareThisDayFailed => '没能把这一天分享为图片，请再试一次。';

  @override
  String historyAverage(String kcal) {
    return '平均：约 $kcal 千卡 / 天';
  }

  @override
  String get historyAverageWithoutToday => '暂不含今天。';

  @override
  String historyAverageUnfinished(int days, String kcal) {
    return '有 $days 天记录很少，不计入的话约 $kcal。';
  }

  @override
  String historyAverageChange(String direction, String change, int days) {
    String _temp0 = intl.Intl.selectLogic(direction, {
      'up': '比之前 $days 天多 $change 千卡。',
      'down': '比之前 $days 天少 $change 千卡。',
      'other': '和之前 $days 天一样。',
    });
    return '$_temp0';
  }

  @override
  String get historyAveragePerDay => '日均';

  @override
  String get historyShowAverage => '显示平均值';

  @override
  String get historyGoToDay => '跳到某一天';

  @override
  String get historyNoMeals => '无记录';

  @override
  String historyEmpty(int days) {
    return '过去 $days 天没有记录。';
  }

  @override
  String get historyEmptyLog => '还没有记录。记录过的每一天都会列在这里。';

  @override
  String get historyRangeAll => '全部';

  @override
  String get historyBarsWeekly => '每根柱子代表一周的日均值，点一下可以看那一周。';

  @override
  String get historyBarsMonthly => '每根柱子代表一个月的日均值。';

  @override
  String historyChartSemantics(
    String from,
    String to,
    String highest,
    String highestOn,
    String lowest,
    String lowestOn,
  ) {
    return '$from到$to的热量图：最高 $highest（$highestOn），最低 $lowest（$lowestOn）';
  }

  @override
  String get historySearch => '搜索餐食';

  @override
  String get historySearchHint => '菜名、食材或餐厅';

  @override
  String historySearchFound(String meals, int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '最近一次是 $days 天前',
      one: '最近一次是昨天',
      zero: '最近一次是今天',
    );
    return '$meals，$_temp0';
  }

  @override
  String historySearchFoundOne(String meals, int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days 天前',
      one: '昨天',
      zero: '今天',
    );
    return '$meals，$_temp0';
  }

  @override
  String get historySearchInWords => '包含在其他词里';

  @override
  String historySearchNone(String query) {
    return '没有找到含「$query」的记录。';
  }

  @override
  String get retry => '重试';

  @override
  String get bodyWeightHeader => '体重';

  @override
  String get bodyMeasurementsHeader => '围度';

  @override
  String get bodyHistoryHeader => '历史';

  @override
  String bodyOnDate(String date) {
    return '$date';
  }

  @override
  String get bodyYesterday => '昨天';

  @override
  String bodyThanYesterday(String direction, String change) {
    String _temp0 = intl.Intl.selectLogic(direction, {
      'up': '比昨天多 $change',
      'down': '比昨天少 $change',
      'other': '和昨天一样',
    });
    return '$_temp0';
  }

  @override
  String bodyThanOn(String direction, String change, String date) {
    String _temp0 = intl.Intl.selectLogic(direction, {
      'up': '比 $date多 $change',
      'down': '比 $date少 $change',
      'other': '和 $date一样',
    });
    return '$_temp0';
  }

  @override
  String bodyLastYesterday(String weight) {
    return '上次：昨天 $weight';
  }

  @override
  String bodyLastOn(String weight, String date) {
    return '上次：$date $weight';
  }

  @override
  String bodyMonthAverage(String month, String average) {
    return '$month · 平均 $average';
  }

  @override
  String bodyMonthMean(String average) {
    return '平均 $average';
  }

  @override
  String bodyMonthWeighIns(int count) {
    return '称重 $count 次';
  }

  @override
  String bodyMonthMeasured(int count) {
    return '$count 天有围度记录';
  }

  @override
  String get bodyEarlierHeader => '更早';

  @override
  String bodyAsOf(String date) {
    return '截至 $date';
  }

  @override
  String bodyAsOfSince(String date, String since) {
    return '$date测量，和 $since相比';
  }

  @override
  String get bodyNoChange => '无变化';

  @override
  String get bodyAverageLabel => '7 天平均';

  @override
  String bodyAverageChange(String direction, String change) {
    String _temp0 = intl.Intl.selectLogic(direction, {
      'up': '比之前 7 天多 $change',
      'down': '比之前 7 天少 $change',
      'other': '和之前 7 天一样',
    });
    return '$_temp0';
  }

  @override
  String get bodyChartStarts => '再记一次体重，这里就会出现走势图。';

  @override
  String bodyRangeFew(int count, int days) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '过去 $days 天只有一次体重记录。',
      zero: '过去 $days 天没有体重记录。',
    );
    return '$_temp0';
  }

  @override
  String bodyChartSemantics(
    String from,
    String to,
    String highest,
    String lowest,
  ) {
    return '$from到$to的体重走势图：最高 $highest，最低 $lowest';
  }

  @override
  String bodyChartSemanticsAverage(
    String from,
    String to,
    String highest,
    String lowest,
    String first,
    String last,
  ) {
    return '$from到$to的体重走势图：最高 $highest，最低 $lowest，7 天平均从 $first 到 $last';
  }

  @override
  String get bodyWaist => '腰围';

  @override
  String get bodyChest => '胸围';

  @override
  String get bodyHip => '臀围';

  @override
  String get bodyWaistShort => '腰';

  @override
  String get bodyChestShort => '胸';

  @override
  String get bodyHipShort => '臀';

  @override
  String bodyChangeSpoken(String direction, String change) {
    String _temp0 = intl.Intl.selectLogic(direction, {
      'up': '增加 $change',
      'other': '减少 $change',
    });
    return '$_temp0';
  }

  @override
  String bodyRangeChange(String direction, String change, String date) {
    String _temp0 = intl.Intl.selectLogic(direction, {
      'up': '比 $date多 $change',
      'down': '比 $date少 $change',
      'other': '和 $date一样',
    });
    return '$_temp0';
  }

  @override
  String bodyRangeAverage(String direction, String change, String date) {
    String _temp0 = intl.Intl.selectLogic(direction, {
      'up': '7 天平均比 $date多 $change',
      'down': '7 天平均比 $date少 $change',
      'other': '7 天平均和 $date一样',
    });
    return '$_temp0';
  }

  @override
  String bodyGirthFew(int count, int days) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '过去 $days 天只量过一次。',
      zero: '过去 $days 天没有量过。',
    );
    return '$_temp0';
  }

  @override
  String bodyGirthChartSemantics(
    String name,
    String from,
    String to,
    String largest,
    String smallest,
  ) {
    return '$from到$to的$name走势图：最大 $largest，最小 $smallest';
  }

  @override
  String get bodyEmptyTitle => '还没有身体数据。';

  @override
  String get bodyEmptyHint => '点击「记录」，记下体重、腰围、胸围或臀围。';

  @override
  String get bodySheetLogTitle => '记录体重';

  @override
  String get bodySheetEditTitle => '编辑记录';

  @override
  String get bodySheetMeasurements => '围度（没量可不填）';

  @override
  String get bodySheetDate => '日期';

  @override
  String bodySheetSwitchTitle(String date) {
    return '切换到 $date？';
  }

  @override
  String get bodySheetSwitchBody => '那天已有记录。你在这里填写的内容尚未保存，切换后不会保留。';

  @override
  String get bodySheetDiscard => '放弃';

  @override
  String get bodyFieldWeight => '体重';

  @override
  String bodyFieldWithUnit(String label, String unit) {
    String _temp0 = intl.Intl.selectLogic(unit, {
      'kg': '公斤',
      'lb': '磅',
      'cm': '厘米',
      'other': '英寸',
    });
    return '$label，$_temp0';
  }

  @override
  String get save => '保存';

  @override
  String get saving => '保存中…';

  @override
  String bodyErrNotNumber(String label, String raw) {
    return '$label：「$raw」不是数字。';
  }

  @override
  String bodyErrBounds(String label, String min, String max) {
    return '$label需要在 $min 到 $max 之间。';
  }

  @override
  String get bodyErrEmpty => '请至少填写一项。';

  @override
  String bodyDeleteTitle(String date) {
    return '删除 $date？';
  }

  @override
  String bodyDeleteBody(String what) {
    return '将删除这一天记录的$what。';
  }

  @override
  String get bodyDeleteWeight => '体重';

  @override
  String get bodyDeleteMeasurements => '围度';

  @override
  String get bodyDeleteBoth => '体重和围度';

  @override
  String get cancel => '取消';

  @override
  String get delete => '删除';

  @override
  String get settingsWelcomeTitle => '设置 AI 服务，开始记录';

  @override
  String get settingsWelcomeBody =>
      '食物照片由 AI 服务识别。动筷日记用 API Key（类似密码）连接它：在该服务的网站上获取，粘贴进来后马上就能看到 Key 是否有效。\n之后打开「监控相册」，新的食物照片会自动记录。\n中国大陆用户请选择 DeepSeek 深度求索、Qwen 通义千问、Doubao 豆包或 GLM 智谱（GLM 默认模型免费）——Gemini、OpenAI、Claude、Grok 需要 VPN。';

  @override
  String get settingsSectionAi => 'AI';

  @override
  String get settingsAiFooterPaused =>
      '分析已暂停 — 已达 Gemini 当日上限（免费额度每天只能处理有限的请求）。新照片会保留并自动重试。想立即恢复：在 Google AI Studio 开通付费后运行「测试当前服务」，或在 AI 服务页更换模型、Key 或服务。';

  @override
  String get providerQuotaPaused =>
      '分析已暂停 — 已达 Gemini 当日上限（免费额度每天只能处理有限的请求）。新照片会保留并自动重试。想立即恢复：在 Google AI Studio 开通付费后运行「测试当前服务」，或更换 Key 或服务。';

  @override
  String providerQuotaPausedUntil(String time) {
    return '分析已暂停到 $time — 已达 Gemini 当日上限（免费额度每天只能处理有限的请求）。新照片会保留并自动重试。想立即恢复：在 Google AI Studio 开通付费后运行「测试当前服务」，或更换 Key 或服务。';
  }

  @override
  String get settingsAiFooter => '照片由你选择的服务分析。它的 Key 保存在这台手机上，只发送给该服务。';

  @override
  String get settingsRowAiProvider => 'AI 服务';

  @override
  String get settingsSectionPhotos => '照片';

  @override
  String get settingsRowWatch => '监控相册';

  @override
  String get settingsRowWatchGlasses => '包括 Meta 眼镜拍的照片';

  @override
  String get settingsRowMealCards => '自动记录后通知';

  @override
  String get mealCardsOffHint => '通知已关闭，自动记录后不会通知你。';

  @override
  String get mealCardsAllowHint => '允许通知后，自动记录了餐食才会通知你。';

  @override
  String get settingsRowSkipNearCopies => '跳过几乎相同的照片';

  @override
  String get watcherDisclosureTitle => '照片会发送给 AI 服务';

  @override
  String watcherDisclosureBody(String provider, int days) {
    return '开启监控相册后，相册里之后的新照片，以及最近 $days 天内的照片（包括不是食物的照片），都会发送给 $provider，由它判断是不是食物。每张照片都是一次 AI 请求，免费额度的每日上限可能在这第一次补扫中就用完；部分服务商的免费额度（例如 Gemini）可能会把这些照片用于改进其 AI 并由人工查看，请查看其条款或开通付费。你可以随时关闭。';
  }

  @override
  String get watcherDisclosureContinue => '继续';

  @override
  String get aiConsentTitle => '允许 AI 分析吗？';

  @override
  String get aiConsentUpdateTitle => '动筷日记发送的内容有更新';

  @override
  String get aiConsentUpdateLead =>
      '新增：凌晨 4 点前拍的照片，现在还会附带前一天餐食的简短摘要，便于识别深夜晚餐的剩菜。你允许之前，照片只附带当天的餐食；选择「暂不」会保持这样。';

  @override
  String aiConsentBody(String recipient) {
    return '动筷日记用 AI 服务估算热量。你允许后，动筷日记会把以下内容发送给 $recipient：\n• 你记录的每张照片，连同你的饮食偏好和当天其他已记录餐食的简短摘要（凌晨 4 点前拍的照片还包括前一天的餐食）\n• 剩菜照片，连同它对应的那一餐\n• 你为描述一餐输入的文字\n• 你为修正餐食输入的文字，连同最近 7 天的餐食\n• 你在「编辑这一餐」里为修正一餐写的说明，连同这一餐的描述、食物、数值和之前的说明（说明会随这一餐保存）\n\n动筷日记没有自己的服务器，开发者收不到其中任何内容。AI 公司按它自己的隐私政策和条款处理收到的内容。你允许之前不会发送任何内容，也可以随时在设置里停止。';
  }

  @override
  String aiConsentCompany(String provider) {
    String _temp0 = intl.Intl.selectLogic(provider, {
      'gemini': 'Google（Gemini）',
      'openai': 'OpenAI',
      'anthropic': 'Anthropic（Claude）',
      'xai': 'xAI（Grok）',
      'openrouter': 'OpenRouter',
      'deepseek': '深度求索（DeepSeek）',
      'qwen': '阿里云（通义千问）',
      'doubao': '火山引擎（豆包）',
      'glm': '智谱 AI（GLM）',
      'other': '你的 AI 服务',
    });
    return '$_temp0';
  }

  @override
  String aiConsentPlanCompany(String backend) {
    String _temp0 = intl.Intl.selectLogic(backend, {
      'glm': '智谱 AI（GLM）',
      'doubao': '火山引擎（豆包）',
      'other': 'Anthropic（Claude）',
    });
    return '$_temp0';
  }

  @override
  String get aiConsentRelayRecipient => 'OpenRouter，再由它转交给你所选模型的厂商';

  @override
  String aiConsentServerRecipient(String host, String company) {
    return '你自己的服务器（$host），再由它转交给 $company';
  }

  @override
  String aiConsentServerRecipientNoHost(String company) {
    return '你自己的服务器，再由它转交给 $company';
  }

  @override
  String aiConsentChinaNote(String company) {
    return '$company 在中国大陆的服务器上处理这些内容。';
  }

  @override
  String get aiConsentAllow => '允许';

  @override
  String get aiConsentNotNow => '暂不';

  @override
  String get aiConsentDeclined => '没有发送任何内容。';

  @override
  String get shareConsentDeclined => '分享的照片没有分析 — 没有发送任何内容。';

  @override
  String aiStopSharingRow(String provider) {
    return '停止发送给 $provider';
  }

  @override
  String aiStopSharingTitle(String provider) {
    return '停止发送给 $provider？';
  }

  @override
  String aiStopSharingBody(String provider) {
    return '动筷日记不再把照片和餐食文字发送给 $provider，「监控相册」也会关闭。已记录的餐食仍保存在这台手机上。下次使用 AI 分析时，动筷日记会再次征求你的同意。';
  }

  @override
  String get aiStopSharingConfirm => '停止发送';

  @override
  String aiStopSharingDone(String provider) {
    return '已停止 — 不再向 $provider 发送任何内容。';
  }

  @override
  String aiStopSharingBodyWithLookups(String provider) {
    return '动筷日记不再把照片、餐食文字和餐厅营养查询发送给 $provider，「监控相册」和餐厅营养查询都会关闭，未完成的查询会被取消。已记录的餐食仍保存在这台手机上。再向 $provider 发送任何内容之前，动筷日记会再次征求你的同意。';
  }

  @override
  String aiStopSharingDoneWithLookups(String provider) {
    return '已停止 — 不再向 $provider 发送任何内容，餐厅营养查询已关闭。';
  }

  @override
  String get settingsRowLookback => '检查之前的照片';

  @override
  String lookbackDays(int count) {
    return '$count 天';
  }

  @override
  String get settingsRowCoverage => '照片覆盖检查';

  @override
  String get settingsRowDailySummary => '每日总结';

  @override
  String get settingsRowReportTime => '总结时间';

  @override
  String get settingsRowNextSummary => '下次总结';

  @override
  String timeToday(String time) {
    return '今天 $time';
  }

  @override
  String timeTomorrow(String time) {
    return '明天 $time';
  }

  @override
  String get nextSummaryNone => '未安排';

  @override
  String get nextSummaryAfterMeal => '下次记录后';

  @override
  String get summaryMorningFooter => '时间设在中午 12 点之前时，总结的是前一天。';

  @override
  String timeYesterday(String time) {
    return '昨天 $time';
  }

  @override
  String get settingsRowBackgroundScan => '后台扫描';

  @override
  String get backgroundScanNever => '尚未运行';

  @override
  String get backgroundScanDisabled => '系统已关闭';

  @override
  String get backgroundScanRestricted => '电池受限';

  @override
  String get backgroundScanIosHint =>
      'iPhone 不允许动筷日记在你拍照时启动。新照片会在你打开应用时，或 iOS 给它一小段后台时间时检查（时间由 iOS 决定，可能相隔几个小时）。每段后台时间大约 30 秒，用你自己的服务器时通常只够检查一张照片。在多任务界面上滑关闭动筷日记后，就不会再有后台时间，直到你再次打开它。';

  @override
  String get backgroundScanStuck => '后台扫描卡住了 —— 打开一次动筷日记即可补上。';

  @override
  String backgroundScanHeldBack(String date) {
    return '$date以来没有后台扫描，可能是手机限制了动筷日记在后台运行。请在应用信息里把电池用量设为「无限制」；如果有「自启动」开关，也请打开。';
  }

  @override
  String get backgroundScanNotScheduled => '未安排';

  @override
  String get backgroundScanNotScheduledUnavailable =>
      '下一次后台扫描还没有安排上：iOS 目前不接受动筷日记的后台扫描申请。每次打开或离开应用时，它都会重新申请；在那之前，新照片会在你打开应用时记录。';

  @override
  String backgroundScanNotScheduledRefused(String code) {
    return '下一次后台扫描还没有安排上：iOS 拒绝了动筷日记的申请（$code）。每次打开或离开应用时，它都会重新申请；在那之前，新照片会在你打开应用时记录。';
  }

  @override
  String get settingsRowDietaryProfile => '饮食偏好';

  @override
  String get profileSet => '已设置';

  @override
  String get profileNotSet => '未设置';

  @override
  String get settingsSectionData => '你的数据';

  @override
  String get settingsDataFooter =>
      '导入会把导出的文件合并进这台手机，导入两次也不会让热量翻倍。导出的文件不包含目标、饮食偏好、单位、API Key 和其他设置。';

  @override
  String get settingsRowExport => '导出数据…';

  @override
  String get settingsRowImport => '导入数据…';

  @override
  String get settingsRowPrivacy => '隐私政策';

  @override
  String privacyOpenFailed(String url) {
    return '无法打开隐私政策，网址：$url';
  }

  @override
  String get settingsRowHelp => '帮助与反馈';

  @override
  String get settingsRowVersion => '版本';

  @override
  String get versionNewOnGitHub => '新版本在 GitHub 上发布';

  @override
  String pageOpenFailed(String url) {
    return '无法打开网页，网址：$url';
  }

  @override
  String get settingsRowLanguage => '语言';

  @override
  String get languageSystem => '跟随系统';

  @override
  String get languageSheetTitle => '语言';

  @override
  String get lookbackSheetTitle => '检查之前的照片';

  @override
  String get lookbackSheetHint =>
      '往回几天查找还没检查过的食物照片。因为暂停或没有网络而漏掉的照片，之后会补上，最多往回 30 天；如果超过 20 张，会改为在「今天」提示你。';

  @override
  String lookbackSheetHintSends(String provider) {
    return '天数调多后，新增那几天里还没检查过的照片也会发送给 $provider，每张一次 AI 请求。';
  }

  @override
  String lookbackSet(int count) {
    return '设为 $count 天';
  }

  @override
  String get providerPageTitle => 'AI 服务';

  @override
  String get connectionTypeHeader => '连接方式';

  @override
  String get connectionTypeFooter =>
      'API Key 保存在这台手机上。有的服务商提供免费额度，有的按次向你的账户计费。你自己的服务器用它上面配置的 AI 分析照片；这台手机只保存它的地址和上传密钥。';

  @override
  String get typeApiKey => 'API Key';

  @override
  String get typeSubscription => '你自己的服务器';

  @override
  String get testProvider => '测试当前服务';

  @override
  String get testProviderFooter => '测试会指出具体问题：配置、网络、Key、账户余额、返回格式或额度。';

  @override
  String get apiPageTitle => 'API Key';

  @override
  String get apiProviderHeader => '服务商';

  @override
  String get apiProviderFooter =>
      'Key 保存在这台手机上。有的服务商提供免费额度，有的按次计费。中国大陆请选择 DeepSeek、Qwen、Doubao 或 GLM — 其余需要 VPN。';

  @override
  String get noteVpn => '需要 VPN';

  @override
  String get noteFreeTierVpn => '免费额度 · VPN';

  @override
  String get noteDirect => '中国直连';

  @override
  String get noteFreeDirect => '免费 · 中国直连';

  @override
  String get apiKeyHeader => 'API Key';

  @override
  String apiKeyLabel(String provider) {
    return '$provider API Key';
  }

  @override
  String get apiKeyShow => '显示 Key';

  @override
  String get apiKeyHide => '隐藏 Key';

  @override
  String get apiKeyFooterDefault => '输入即保存。安全存储在本机。';

  @override
  String get apiKeyFooterGemini =>
      'Gemini 有免费额度，每天只能处理有限的照片，中国大陆需 VPN。使用免费额度时，Google 可能用你发送的内容改进其 AI，并可能由人工查看。在 Google AI Studio 开通付费可解除限制并避免这些，建议在自动记录照片之前开通。在欧洲经济区、英国和瑞士，Google 要求必须开通付费。使用者须年满 18 岁。';

  @override
  String get apiKeyFooterOpenai => '按量付费。';

  @override
  String get apiKeyFooterAnthropic => '按量付费。';

  @override
  String get apiKeyFooterQwen => '新账户每个模型约有 100 万免费 tokens。';

  @override
  String get apiKeyFooterDoubao =>
      '创建 Key 后，还要在那里的「开通管理」中激活要用的模型。每个模型 50 万免费 tokens。';

  @override
  String get apiKeyFooterGlm => '需实名认证。默认 flash 模型免费。';

  @override
  String get apiKeyFooterDeepseek => '按量付费，中国大陆可直连。';

  @override
  String get apiKeyFooterXai => '按量付费。';

  @override
  String get apiKeyFooterOpenrouter =>
      '一个 Key 可用 GPT、Claude、Gemini、Grok、DeepSeek 等多家模型，部分模型免费。';

  @override
  String get modelHeader => '模型';

  @override
  String get modelCustomRow => '自定义 — 输入模型名…';

  @override
  String get modelCustomLabel => '自定义模型名';

  @override
  String modelHelperDefault(String model) {
    return '默认：$model';
  }

  @override
  String modelHelperQwen(String model) {
    return '默认：$model。它是便宜档 — qwen3.7-plus 更强，价格也更高。';
  }

  @override
  String modelHelperDoubao(String model) {
    return '默认：$model。豆包需要方舟模型列表里带日期的完整模型 ID — 不带日期的名称会被拒绝。';
  }

  @override
  String modelHelperGlm(String model) {
    return '默认：$model（免费档）。glm-5.3-flash 更强，按量付费。';
  }

  @override
  String get modelFreeMark => 'FREE 免费';

  @override
  String modelNote(String note, String words) {
    String _temp0 = intl.Intl.selectLogic(note, {
      'default': '默认',
      'fast': '速度快',
      'free_tier': '有免费额度',
      'free_tier_default': '有免费额度，默认',
      'cheap': '便宜',
      'cheapest': '最便宜',
      'stronger': '更强',
      'strongest': '最强',
      'slower': '较慢',
      'fastest': '最快',
      'pricier': '更贵',
      'priciest': '最贵',
      'paid': '付费',
      'flagship': '旗舰',
      'newest_flagship': '最新旗舰',
      'legacy_flagship': '旧款旗舰',
      'mid_tier': '中档',
      'previous_release': '上一版',
      'other': '$words',
    });
    return '$_temp0';
  }

  @override
  String modelHelperDeepseek(String model) {
    return '默认：$model — DeepSeek 唯一能识别照片的模型。';
  }

  @override
  String modelHelperOpenrouter(String model) {
    return '默认：$model。openrouter.ai/models 里任何支持图片的 厂商/模型 名称都可以。';
  }

  @override
  String get apiInactiveFooter => '当前使用的是你自己的服务器。在上方选择一家服务商即可切换为 API Key。';

  @override
  String get subPageTitle => '你自己的服务器';

  @override
  String get planHeader => '服务器上的 AI';

  @override
  String get planFooter => '选择你的服务器已登录的 AI。登录凭证保存在你的服务器上，不在这台手机上。';

  @override
  String get planClaude => 'Claude';

  @override
  String get planClaudeNote => 'Anthropic';

  @override
  String get planGlmNote => '智谱';

  @override
  String get planDoubaoNote => '火山引擎';

  @override
  String get noteManyModels => '多家模型';

  @override
  String get nlDeleteTitle => '删除这些餐？';

  @override
  String get nlCannotUndo => '此操作无法撤销。';

  @override
  String get planGlm => 'GLM';

  @override
  String get planDoubao => '豆包';

  @override
  String get planShortClaude => '你服务器上的 Claude';

  @override
  String get planShortGlm => '你服务器上的 GLM';

  @override
  String get planShortDoubao => '你服务器上的豆包';

  @override
  String get serverHeader => '你的服务器';

  @override
  String get serverFooter => '保存 AI 登录并执行分析的服务器 — 不是这台手机。手机上只保存与它通信的上传密钥。';

  @override
  String get serverAddressLabel => '服务器地址';

  @override
  String get serverUploadKeyLabel => '服务器上传密钥';

  @override
  String get connectClaude => '连接 Claude';

  @override
  String get connectClaudeFooter => '让服务器登录你的 Anthropic 账户。中国大陆需要 VPN。';

  @override
  String get connectNeedsServer => '请先在上方填写服务器地址和上传密钥。';

  @override
  String get subInactiveFooter =>
      '这一项适合已架设动筷日记服务器的人：在上方选择服务器使用的 AI，即可改由它分析照片。没有自己的服务器？请返回使用 API Key。';

  @override
  String get connectDialogTitle => '完成 Claude 连接';

  @override
  String get connectDialogBody => '请在刚打开的 Anthropic 页面登录，然后把页面显示的授权码粘贴到这里。';

  @override
  String get connectCodeLabel => '授权码';

  @override
  String get connect => '连接';

  @override
  String get connectStartFailed => '无法开始登录。';

  @override
  String get connectBrowserFailed => '无法打开浏览器。';

  @override
  String get connectDone => 'Claude 已连接 — 你的服务器将用你的 Anthropic 账户分析照片。';

  @override
  String get profilePageTitle => '饮食偏好';

  @override
  String get profileFooter => 'AI 看每张照片时都会参考这里。用自己的话写平时怎么做饭、怎么吃就行。输入即保存。';

  @override
  String get profileTipsHeader => '点一下加上';

  @override
  String get profileTipVegetarian => '素食';

  @override
  String get profileTipLittleOil => '在家做饭，少油';

  @override
  String get profileTipNoSugar => '咖啡不加糖';

  @override
  String get profileTipSmall => '饭量小';

  @override
  String get profileTipLarge => '饭量大';

  @override
  String get profileTipHalal => '清真';

  @override
  String get profileHint => '还没有内容 — AI 将按无特殊偏好处理。';

  @override
  String get addSheetTitle => '记录一餐';

  @override
  String get addFromPhotos => '从最近照片选择';

  @override
  String get addDescribe => '文字描述一餐';

  @override
  String get addDescribeNote => '任何语言';

  @override
  String get addManual => '手动输入';

  @override
  String get addManualNote => '不用 AI';

  @override
  String get addFix => '修改或删除某餐';

  @override
  String get addFixFooter => '「那碗面其实是烧鸭饭」 · 「删除刚才那杯咖啡」';

  @override
  String get addPhotosHint => '点一下照片就会记录，可以连续点几张。';

  @override
  String get addJustTaken => '刚拍的 · 点一下就记录';

  @override
  String get addPhotosTip => '小提示：照片里带上筷子或手，AI 估算份量更准。';

  @override
  String get addNoPhotos => '没有找到最近的照片。';

  @override
  String get addPhotosLimited => '只显示你允许访问的照片，之后拍的照片不会出现在这里。请在系统设置里允许访问所有照片。';

  @override
  String get addPhotosChooseMore => '选择更多照片';

  @override
  String get analyzing => '分析中…';

  @override
  String get analyzingLeaveNote => '可以先返回，分析完成后会提示结果。';

  @override
  String get pickedPhotosMoreNote => '可以继续点其他照片，也可以先返回，分析完成后会提示结果。';

  @override
  String get reportTitle => '饮食记录';

  @override
  String reportMeals(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    return '$countString 餐';
  }

  @override
  String get reportNoMeals => '没有记录。';

  @override
  String reportTypicalLine(String kcal) {
    return '平时一天 ~$kcal 千卡';
  }

  @override
  String get reportFooter => '用「动筷日记」记录';

  @override
  String get historyDayPattern => 'M月d日EEE';

  @override
  String garminBurnLine(String burn, String net) {
    return '活动消耗：~$burn 千卡（Garmin）· 净摄入 ~$net 千卡';
  }

  @override
  String garminBurnOnlyLine(String burn) {
    return '活动消耗：~$burn 千卡（Garmin）';
  }

  @override
  String get settingsRowUnits => '单位';

  @override
  String get unitsMetric => '公制';

  @override
  String get unitsImperial => '英制';

  @override
  String get unitsMetricDetail => '公制 — 公斤 · 厘米';

  @override
  String get unitsImperialDetail => '英制 — 磅 · 英寸';

  @override
  String get unitsSheetTitle => '单位';

  @override
  String get unitsFooter => '体重和围度的显示与输入单位。食物始终使用克和千卡。';

  @override
  String bodySince(String date) {
    return '较 $date';
  }

  @override
  String get addLeftover => '扣除剩菜';

  @override
  String get addLeftoverNote => '没吃完的部分';

  @override
  String get leftoverTitle => '扣除剩菜';

  @override
  String get leftoverPickMeal => '这是哪一餐的剩菜？';

  @override
  String get leftoverPickPhoto => '选择剩下食物的照片 — 这餐的热量会减为实际吃掉的部分。';

  @override
  String get leftoverShareHeader => '你吃了多少？';

  @override
  String get leftoverOrPhoto => '或者选一张剩菜的照片，让 AI 估算。';

  @override
  String get leftoverPhotoNeedsAi => '想用剩菜的照片估算，需要先设置 AI。';

  @override
  String get leftoverChangeMeal => '更换';

  @override
  String get leftoverNotSame => '照片看起来不是这一餐';

  @override
  String get leftoverUseAnyway => '仍然使用';

  @override
  String get leftoverQuotaPaused => '分析已暂停：今天的额度已用完。等额度恢复后再来扣除剩菜。';

  @override
  String get leftoverResultTitle => '确认扣除剩菜？';

  @override
  String leftoverResultLine(String pct, String kcal, String now) {
    return '吃了约 $pct% — 扣除 $kcal 千卡，这餐现在 $now 千卡。';
  }

  @override
  String leftoverDupRemoved(String kcal) {
    return '这张照片还被误记成了一餐（$kcal 千卡）— 该重复记录将一并删除。';
  }

  @override
  String get leftoverApplied => '已扣除剩菜。';

  @override
  String get leftoverFailed => '无法从这张照片估算剩菜。';

  @override
  String get leftoverConflict => '估算剩菜期间那一餐被修改了，所以没有扣除。请重试。';

  @override
  String get leftoverNoMeals => '今天和昨天没有可扣除的餐。';

  @override
  String get planTuningHeader => '模型与思考';

  @override
  String get planTuningFooter =>
      '服务器用哪个 Claude 模型分析、思考多少。默认跟随服务器自身设置；仅 Claude 提供此选项 — GLM 和豆包由服务商决定模型。';

  @override
  String get planModelRow => '模型';

  @override
  String get planEffortRow => '思考力度';

  @override
  String get planChoiceDefault => '服务器默认';

  @override
  String get planModelOpus => 'Opus — 最准确';

  @override
  String get planModelSonnet => 'Sonnet — 均衡';

  @override
  String get planModelHaiku => 'Haiku — 最快';

  @override
  String get planEffortLow => '低 — 最快';

  @override
  String get planEffortMedium => '中';

  @override
  String get planEffortHigh => '高 — 最仔细';

  @override
  String get planEffortLowShort => '低';

  @override
  String get planEffortHighShort => '高';

  @override
  String get planModelFable => 'Fable — 旗舰';

  @override
  String get activityLogged => '你记录的运动';

  @override
  String get activityDeleteTitle => '删除这条运动记录？';

  @override
  String get activityDeleteBody => '餐食和总计不变。此操作无法撤销。';

  @override
  String get garminIdleLine => 'Garmin 已连接 · 今天还没有活动数据';

  @override
  String get garminSignInLine => 'Garmin 登录已失效 · 请在你的服务器上重新登录';

  @override
  String coachTitle(String kcal) {
    return '今天：$kcal 千卡';
  }

  @override
  String coachTitleYesterday(String kcal) {
    return '昨天：$kcal 千卡';
  }

  @override
  String get coachEmptyTitle => '今天：没有记录';

  @override
  String get coachEmptyTitleYesterday => '昨天：没有记录';

  @override
  String get coachEmpty => '如果拍了吃的，打开动筷日记就能记上。';

  @override
  String get coachEmptyLast => '下次记录一餐后，才会再发总结。';

  @override
  String coachDayGoal(String goal) {
    return '每天的目标：$goal 千卡';
  }

  @override
  String coachDayTypical(String typical) {
    return '平时一天约 $typical 千卡';
  }

  @override
  String get coachPartial => '还有没记上的餐吗？可以在动筷日记里补上。';

  @override
  String get coachNoReference => '记录 3 天后，总结里还会显示你平时一天的热量。';

  @override
  String coachDetail(int meals, String protein) {
    return '$meals 餐 · 蛋白质 $protein 克';
  }

  @override
  String get settingsRowGoal => '每日热量目标';

  @override
  String get goalSheetTitle => '每日热量目标';

  @override
  String get goalNotSet => '未设置';

  @override
  String get goalFooter => '每天发一条通知，写当天吃了多少，旁边是你的目标；没有设置目标时，是你平常一天的热量。';

  @override
  String get goalFieldLabel => '千卡 / 天';

  @override
  String goalInvalid(String max) {
    return '请输入 1 到 $max 之间的整数。';
  }

  @override
  String get goalClear => '清除目标';

  @override
  String get macroProtein => '蛋白质';

  @override
  String get macroCarbs => '碳水';

  @override
  String get macroFat => '脂肪';

  @override
  String get macroProteinShort => '蛋白';

  @override
  String get macroCarbsShort => '碳水';

  @override
  String get macroFatShort => '脂肪';

  @override
  String get editorProteinLabel => '蛋白质';

  @override
  String get editorCarbsLabel => '碳水';

  @override
  String get editorFatLabel => '脂肪';

  @override
  String get editorGramsSuffix => '克';

  @override
  String get editorKcalSuffix => '千卡';

  @override
  String get editorGramsSpoken => '克';

  @override
  String editorFieldWithUnit(String label, String unit) {
    return '$label，$unit';
  }

  @override
  String get diagTitle => '测试当前服务';

  @override
  String get diagIntro =>
      '逐步检查你的 AI 配置，并准确指出问题所在：配置、网络（VPN）、Key、账户余额、返回格式和额度。运行测试最多会用掉三次很小的 AI 请求。';

  @override
  String get diagRunning => '测试中…';

  @override
  String get diagRunAgain => '重新测试';

  @override
  String get diagRunChecks => '开始检查';

  @override
  String get diagVerdictOk => '一切正常。如果某张照片仍然失败，问题在那张照片：可以重新添加它，或手动记录这一餐。';

  @override
  String diagVerdictProblems(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '发现 $count 个问题 —— 下面对应的行说明该怎么做。',
    );
    return '$_temp0';
  }

  @override
  String get diagStageTestRun => '测试运行';

  @override
  String get diagTestRunFailed => '检查本身中途失败了。';

  @override
  String get diagFixTestRun => '重新运行；如果一直卡在这里，说明服务返回的内容应用完全无法解析。';

  @override
  String get diagStageConfiguration => '配置';

  @override
  String get diagStageEndpoint => '网络连通性';

  @override
  String get diagStageAuth => '身份验证';

  @override
  String get diagStageText => '文字分析';

  @override
  String get diagStagePhoto => '照片分析';

  @override
  String get diagStageQuota => '额度';

  @override
  String get diagNoServerAddress => '还没有设置服务器地址。';

  @override
  String get diagFixEnterServer => '先在设置里填写服务器地址，然后重新测试。';

  @override
  String get diagNoUploadKey => '还没有设置服务器上传密钥。';

  @override
  String get diagNoApiKey => '这个服务还没有设置 API Key。';

  @override
  String get diagFixPasteKey => '把 Key 粘贴到设置里，然后重新测试。';

  @override
  String diagServerConfigured(String backend) {
    return '服务器地址和上传密钥都已设置（后端：$backend）。';
  }

  @override
  String diagProviderConfigured(String provider, String model) {
    return '服务「$provider」已配置 Key，模型为「$model」。';
  }

  @override
  String get diagTargetServer => '服务器';

  @override
  String get diagTargetYourServer => '你的服务器';

  @override
  String diagEndpointAnswered(String target) {
    return '$target 的接口有响应。';
  }

  @override
  String diagEndpointUnreachable(String target) {
    return '完全连不上 $target。';
  }

  @override
  String get diagFixVpn =>
      '这个服务在中国大陆需要 VPN 才能访问。请打开 VPN，或改用 DeepSeek / 通义千问 / 豆包 / 智谱 GLM（无需 VPN）。';

  @override
  String get diagFixServerUnreachable => '检查服务器地址、服务器是否在运行，以及你的网络。';

  @override
  String get diagFixNetwork => '检查网络连接后重试。';

  @override
  String get diagKeyAccepted => '服务已接受你的 Key。';

  @override
  String get diagOutOfCredit => 'Key 有效，但账户当前无法扣费。';

  @override
  String get diagDailyQuotaUsed => 'Key 有效，但今天的额度已用完。';

  @override
  String get diagFixTopUp =>
      '到服务商控制台充值、开通付费或调高消费上限；用免费额度时，等每天的额度重置后再试。也可以改用智谱 GLM（默认视觉模型免费，在中国大陆无需 VPN）。';

  @override
  String get diagFixTopUpGlm => '到智谱控制台充值，或改用免费模型 glm-4.6v-flash。';

  @override
  String get diagFixTopUpConsole => '到服务商控制台充值，然后重试。';

  @override
  String get diagRateLimited => 'Key 有效，但服务正在限流。';

  @override
  String get diagFixWaitRateLimit => '等一分钟再试；期间照片会被保留并自动重试。';

  @override
  String get diagKeyNotChecked => '无法检查 Key：没有从服务商得到可用的回应。';

  @override
  String get diagKeyRejected => 'Key 未被接受。';

  @override
  String get diagFixRecopyKey =>
      '从服务商控制台重新复制 Key —— 并确认它属于当前这个服务（不同服务的 Key 不能混用）。';

  @override
  String get diagKeyCheckUnclear => '服务在检查 Key 时返回了与 Key 无关的错误。下面的检查会显示哪些功能可用。';

  @override
  String diagModelNotFound(String model) {
    return 'Key 有效，但找不到模型「$model」。';
  }

  @override
  String get diagTextOk => '模型返回了 JSON —— 「文字描述一餐」和「修改或删除某餐」都可用。';

  @override
  String get diagTextBad => '文字请求没有成功（服务器忙、限流或额度窗口未开、超时，或模型没有返回 JSON）。';

  @override
  String get diagTextBadDetail => '「文字描述一餐」和「修改或删除某餐」可能失败；照片分析仍然可以正常工作。';

  @override
  String get diagFixPickModel => '如果一直这样，在设置里换一个模型。';

  @override
  String get diagTextBadPhotoAlsoFailed =>
      '「文字描述一餐」和「修改或删除某餐」可能失败。下面的照片请求也失败了，那一行的原因很可能就是两者共同的原因。';

  @override
  String get diagFixTextPickModel => '如果照片分析正常而这里一直失败，再在设置里换一个模型。';

  @override
  String get diagFixTextFollowPhoto => '先按照片那一行的建议处理，再重新测试。';

  @override
  String get diagPhotoOk => '模型分析了测试图片，返回的格式正确。';

  @override
  String get diagPhotoThoughtFood => '它甚至认为测试图案是食物。';

  @override
  String get diagPhotoNotFood => '判定为「不是食物」—— 对这张测试图片来说是正确的。';

  @override
  String get diagPhotoTempFail => '照片分析失败，属于临时性问题。';

  @override
  String get diagPhotoLimit => '照片分析失败：额度已用完。';

  @override
  String get diagPhotoPermFail => '照片分析失败，重试也无法解决。';

  @override
  String get diagFixPhotoTemp => '通常是限流或服务器繁忙 —— 照片会被保留并自动重试。';

  @override
  String get diagFixPhotoPerm => '看上面的信息 —— 它会指出坏掉的环节（模型、格式或账户）。';

  @override
  String get diagQuotaPaused => '分析已暂停 —— 今天的额度已用完。';

  @override
  String diagQuotaPausedUntil(String until) {
    return '暂停至 $until。';
  }

  @override
  String get diagFixQuota => '等待恢复（照片会保留），或更换模型 / Key / 服务立即恢复。';

  @override
  String get diagQuotaOk => '没有额度暂停。';

  @override
  String get diagBgRunsTitle => '最近的后台扫描';

  @override
  String get diagBgRunsIntro =>
      '最近几次后台扫描做了什么，最新的在前。没有结束时间的一次是被系统中途停止的，「最后一步」说明停在了哪里。';

  @override
  String get diagBgRunsNone => '还没有后台扫描记录。';

  @override
  String get diagBgRunUnfinished => '未完成';

  @override
  String diagBgRunSeconds(int seconds) {
    return '$seconds 秒';
  }

  @override
  String diagBgRunCounts(
    int listed,
    int read,
    int processed,
    int logged,
    int later,
  ) {
    return '照片：列出 $listed，读取 $read，处理完 $processed，记录 $logged，留待之后 $later';
  }

  @override
  String diagBgRunAlreadyLogged(int count) {
    return '之前已检查，不再读取：$count';
  }

  @override
  String diagBgRunLeftWhy(String reasons) {
    return '留待之后的原因：$reasons';
  }

  @override
  String get diagBgLeftJoin => '；';

  @override
  String diagBgLeftBusy(int count) {
    return 'AI 服务繁忙，或正在限流（$count）';
  }

  @override
  String diagBgLeftUnreachable(int count) {
    return '连不上 AI 服务，或 AI 服务返回了错误（$count）';
  }

  @override
  String diagBgLeftDeadline(int count) {
    return 'AI 服务还没回复，或回复还没保存，扫描时间就用完了（$count）';
  }

  @override
  String diagBgLeftPreparing(int count) {
    return '照片还没发出，扫描时间就用完了（$count）';
  }

  @override
  String diagBgLeftNotOffered(int count) {
    return '扫描时间已到，没有开始（$count）';
  }

  @override
  String diagBgLeftOther(int count) {
    return '其他原因（$count）';
  }

  @override
  String diagBgRunKilled(String step) {
    return '在完成前被系统结束，最后一步：$step。';
  }

  @override
  String get diagBgStageBoot => '启动';

  @override
  String get diagBgStageSettings => '读取设置';

  @override
  String get diagBgStageScan => '列出照片';

  @override
  String get diagBgStagePhoto => '处理照片';

  @override
  String get diagBgStageCheckpoint => '保存进度';

  @override
  String get diagBgStageDone => '结束';

  @override
  String get diagBgStopDone => '正常结束。';

  @override
  String get diagBgStopBudget => '用完了时间，剩下的留给下一次扫描。';

  @override
  String get diagBgStopPaused => '自动分析已暂停。';

  @override
  String get diagBgStopNoKey => '未设置 API Key。';

  @override
  String get diagBgStopWatcherOff => '监控相册已关闭。';

  @override
  String get diagBgStopNoPermission => '没有照片访问权限。';

  @override
  String get diagBgStopNoConsent => '没有运行：已停止向 AI 服务发送内容。';

  @override
  String diagBgStopError(String kind) {
    return '因错误停止（$kind）。';
  }

  @override
  String diagBgRunWatermark(String before, String after) {
    return '扫描进度：$before → $after';
  }

  @override
  String get diagBgRunWatermarkNone => '无';

  @override
  String diagBgScheduleOk(String time) {
    return '下一次扫描：已安排。iOS 已收下申请，何时运行由 iOS 决定。检查时间：$time。';
  }

  @override
  String diagBgScheduleUnavailable(String time) {
    return '下一次扫描：未安排。iOS 目前不接受动筷日记的后台扫描申请。检查时间：$time。';
  }

  @override
  String diagBgScheduleRefused(String code, String time) {
    return '下一次扫描：未安排。iOS 拒绝了动筷日记的申请（$code）。检查时间：$time。';
  }

  @override
  String get diagLateImportsTitle => '后导入的照片（其他 App、眼镜）';

  @override
  String diagLateImportsSummary(int n, String time) {
    return '7 天内补录 $n 张 · 最近 $time';
  }

  @override
  String get diagLateImportsRescanning => '历史已过期 — 正在重新扫描';

  @override
  String get diagLateImportsNeedsIos16 => '需要 iOS 16';

  @override
  String get diagGlassesTitle => '眼镜检查';

  @override
  String get diagGlassesIntro => '过去 14 天里最近 20 张 Meta 眼镜照片，以及每张的处理结果。不显示任何位置。';

  @override
  String get diagGlassesNone => '过去 14 天里没有 Meta 眼镜照片。';

  @override
  String diagGlassesSignal(String signal) {
    return '识别：$signal';
  }

  @override
  String get diagGlassesSignalFilename => '文件名';

  @override
  String get diagGlassesSignalAlbum => '相册';

  @override
  String get diagGlassesSignalExif => 'EXIF';

  @override
  String diagGlassesLag(String lag) {
    return '导入延迟 $lag';
  }

  @override
  String get diagGlassesLagUnknown => '导入延迟未知';

  @override
  String get diagGlassesGpsYes => '有 GPS';

  @override
  String get diagGlassesGpsNo => '无 GPS';

  @override
  String diagGlassesGpsTime(String delta) {
    return 'GPS 时间差 $delta';
  }

  @override
  String diagGlassesFood(String score) {
    return '食物分 $score';
  }

  @override
  String get diagGlassesFoodNone => '食物分 —';

  @override
  String get diagGlassesOutcomeLogged => '已记录';

  @override
  String get diagGlassesOutcomeNotFood => '不是食物';

  @override
  String get diagGlassesOutcomeNotFoodAi => '不是食物（AI 判断）';

  @override
  String get diagGlassesOutcomeDuplicate => '重复';

  @override
  String get diagGlassesOutcomePreviewWait => '等待完整尺寸';

  @override
  String get diagGlassesOutcomeExcluded => '已排除';

  @override
  String get diagGlassesOutcomeAppWait => '等待打开 App';

  @override
  String get diagGlassesOutcomeQueued => '等待下一次扫描';

  @override
  String get diagGlassesOutcomeRetry => '稍后重试';

  @override
  String get diagGlassesOutcomeFailed => '失败';

  @override
  String get diagDurationUnderMinute => '不到 1 分钟';

  @override
  String diagDurationMinutes(int n) {
    return '$n 分钟';
  }

  @override
  String diagDurationHours(int h, int m) {
    return '$h 小时 $m 分钟';
  }

  @override
  String diagDurationDays(int n) {
    return '$n 天';
  }

  @override
  String get addPhotosTitle => '最近照片';

  @override
  String pickedPhotosMeals(int count) {
    return '已记录 $count 餐';
  }

  @override
  String pickedPhotosMealsEarlier(int count) {
    return '已记录 $count 餐，都是今天之前的';
  }

  @override
  String pickedPhotosMealsSomeEarlier(int count, int earlier) {
    return '已记录 $count 餐，其中 $earlier 餐是今天之前的';
  }

  @override
  String pickedPhotosSaid(String checked, String came) {
    return '$checked$came';
  }

  @override
  String pickedPhotosLeftovers(int count) {
    return '$count 张是剩菜';
  }

  @override
  String pickedPhotosAlready(int count) {
    return '$count 张之前已记录';
  }

  @override
  String pickedPhotosNoFood(int count) {
    return '$count 张没有食物';
  }

  @override
  String pickedPhotosInFlight(int count) {
    return '$count 张还在分析';
  }

  @override
  String pickedPhotosFailed(int count) {
    return '$count 张没能分析';
  }

  @override
  String get addPhotoUnreadable => '无法读取这张照片（太大或已被删除）。';

  @override
  String get addPhotosLoadFailed => '无法加载照片。';

  @override
  String photoCellLabel(int n, int total, String when) {
    return '第 $n/$total 张照片，$when';
  }

  @override
  String get pickedPhotoWaiting => '等待中';

  @override
  String get photoPermissionDenied => '动筷日记没有获得访问照片的权限。';

  @override
  String get photoPermissionShareInstead => '你仍然可以在「照片」里把照片分享给动筷日记。';

  @override
  String get openSystemSettings => '打开系统设置';

  @override
  String get outcomeSaved => '已记录一餐';

  @override
  String get resultDone => '完成';

  @override
  String get outcomeSkipped => '没有识别到食物';

  @override
  String get outcomeDuplicate => '重复的照片';

  @override
  String get outcomeAlreadyTracked => '已经记录过';

  @override
  String get outcomeInFlight => '正在分析';

  @override
  String get outcomeFailed => '分析失败';

  @override
  String get outcomeNotSetUp => '还没有设置 AI';

  @override
  String get pickedNoAiYet => '先设置一次 AI 服务，它就能估算这张照片和以后的照片。';

  @override
  String get pickedNotSentYet => '还没有发送。';

  @override
  String get outcomeCheckServer => '请检查服务器地址';

  @override
  String get outcomeLeftoverApplied => '已扣除剩菜';

  @override
  String get outcomeLogManuallyHint => '如果这确实是食物，可以手动记录 —— 照片会附在这一餐上。';

  @override
  String get outcomeLogManuallyFailedHint => '也可以先手动记录这一餐 —— 照片会附在这一餐上。';

  @override
  String outcomeQuotaPausedPickMsg(String time) {
    return '分析已暂停 —— 今天的额度已用完（$time 恢复），这张照片没有发送。可以先手动记录这一餐，或到时再选这张照片。想提前恢复：为 Key 开通付费或提高额度后点「测试当前服务」，或换一个 Key 或服务（设置 › AI 服务）。';
  }

  @override
  String get outcomeQuotaPausedPickMsgNoTime =>
      '分析已暂停 —— 今天的额度已用完，这张照片没有发送。可以先手动记录这一餐，或稍后再选这张照片。想提前恢复：为 Key 开通付费或提高额度后点「测试当前服务」，或换一个 Key 或服务（设置 › AI 服务）。';

  @override
  String get outcomeUndoLeftover => '不是剩菜，记为新的一餐';

  @override
  String get outcomeUndoLeftoverDone => '已撤销扣除，之前那一餐已恢复原样。';

  @override
  String get outcomeUndoLeftoverStale => '那一餐之后被修改或删除了，所以没有改动它。';

  @override
  String get okButton => '好';

  @override
  String get logManually => '手动记录';

  @override
  String get describeTitle => '文字描述一餐';

  @override
  String get describeLabel => '你吃了什么？';

  @override
  String get describeHint => '例如：「一碗牛肉面加一个鸡蛋」\n或「昨晚吃了一盘饺子」';

  @override
  String get describeHelp => '任何语言都可以。提交后不用等：估算完成后，会自动出现在今天的列表里，之后可以修改，日期也可以改。';

  @override
  String get describeHelpOtherDay => '任何语言都可以。提交后不用等：估算完成后，会自动出现在列表里，之后可以随时修改。';

  @override
  String get describeEstimating => '估算中…';

  @override
  String get describeEstimate => '估算并记录';

  @override
  String describeOnDay(String day) {
    return '会记在$day。';
  }

  @override
  String describedForDay(String day) {
    return '$day的一餐';
  }

  @override
  String get describedFailed => '还没有估算出来。';

  @override
  String get describedUnreachable => '连不上 AI 服务（网络或服务问题）。文字已保留。';

  @override
  String get describedServerUnreachable => '连不上你的服务器。文字已保留。';

  @override
  String get describedBusy => 'AI 现在很忙。文字已保留。';

  @override
  String get describedUnusable => 'AI 的回答无法使用。请重试，或换个说法。';

  @override
  String get describedEdit => '修改文字';

  @override
  String get describedRemove => '移除这条描述';

  @override
  String get describedRemoved => '已移除这条描述。';

  @override
  String get describedNotLogged => '你描述的那一餐没能记录。';

  @override
  String describedLoggedMany(int count, String kcal) {
    return '已记录 $count 餐 —— 共约 $kcal 千卡';
  }

  @override
  String describedLoggedManyOnDay(int count, String day, String kcal) {
    return '已记到$day：$count 餐 —— 共约 $kcal 千卡';
  }

  @override
  String describedOneTime(String logged, String time) {
    return '$logged。没能分清各餐的时间，都记在 $time。';
  }

  @override
  String get notificationsOffHint => '通知已关闭 —— 每日总结无法送达。';

  @override
  String get notificationsAllowHint => '允许通知后，才能收到每日总结。';

  @override
  String outcomeSavedMsg(String summary) {
    return '已记录：$summary';
  }

  @override
  String outcomeSavedOnDayMsg(String day, String summary) {
    return '已记到$day：$summary';
  }

  @override
  String outcomeLeftoverMsg(String summary) {
    return '已扣除剩菜：$summary';
  }

  @override
  String outcomeSavedSummary(String name, String kcal) {
    return '$name —— 约 $kcal 千卡';
  }

  @override
  String outcomeLeftoverSummary(String name, String delta, String total) {
    return '$name —— 减 $delta 千卡，现约 $total 千卡';
  }

  @override
  String outcomeFailedKeptMsg(String reason) {
    return '照片分析失败，已保留以便重试。$reason';
  }

  @override
  String outcomeFailedFinalMsg(String reason) {
    return '照片没能记录。$reason可在 设置 › 照片覆盖检查 里重试或手动记录。';
  }

  @override
  String get backlogTruncatedWarning => '相册里待处理的照片太多 —— 一些较早的照片可能需要手动添加。';

  @override
  String get outcomeNotFoodMsg => '这张照片里没有识别到食物。';

  @override
  String get outcomeDuplicateMsg => '看起来和几分钟前记录的一张照片重复了。';

  @override
  String get outcomeAlreadyTrackedMsg => '这张照片已经记录过了。';

  @override
  String get outcomeInFlightMsg => '这张照片还在分析中，稍等片刻再看。';

  @override
  String get errNoApiKey => '当前服务还没有设置 API Key —— 请在设置里添加。';

  @override
  String get errNoServerKey => '还没有设置服务器地址或上传密钥 —— 请在设置里添加。';

  @override
  String get errBadServerAddress => '设置里的服务器地址不是有效的网址 —— 请检查有没有输错。';

  @override
  String get errRejectedKey => '服务拒绝了 API Key，请在设置里检查。';

  @override
  String get errKeyUnsendable => '设置里的 API Key 含有无法发送的字符 —— 请重新复制 Key。';

  @override
  String get errRateLimited => 'AI 服务暂时限制了请求次数。照片已保留，稍后会自动重试。';

  @override
  String get errQuotaPaused => '分析已暂停：今天的额度已用完。照片已保留，稍后会自动重试。';

  @override
  String get errNetwork => '连不上服务（网络或服务问题）。照片已保留，稍后会自动重试。';

  @override
  String get errBadModel => '服务不接受这个模型 —— 请在设置里检查模型名。';

  @override
  String get errBadModelDoubao =>
      '豆包找不到这个模型 —— 方舟需要模型列表里带版本号的完整 ID，并要先在火山引擎控制台的「开通管理」里开通。';

  @override
  String get errModelNotActivatedDoubao =>
      'Key 有效，但这个豆包模型还没有开通。请到火山引擎控制台的「开通管理」里开通它。';

  @override
  String errRequestFailed(String code) {
    return 'AI 服务没能处理这次请求（HTTP $code）。如果每次都这样，请在「设置 › AI 服务」里换一个模型。';
  }

  @override
  String get errBadModelQwen =>
      'Key 有效，但阿里云不允许它使用这个模型。请到百炼控制台确认服务已开通，并且这个 Key 有权使用该模型；也可以在设置里换一个模型。';

  @override
  String get errBadModelOpenRouter =>
      'OpenRouter 找不到这个模型 —— 请用 openrouter.ai/models 上的完整模型 ID（厂商/模型），并选择支持图片的模型。';

  @override
  String get errBilling =>
      '账户余额或额度已用完，或已达到消费上限 —— 请到服务商控制台充值或调高上限，然后可以重新分析这张照片。';

  @override
  String get errBillingText => '账户余额或额度已用完，或已达到消费上限 —— 请到服务商控制台充值或调高上限。';

  @override
  String get errBillingQwen =>
      '阿里云账户余额或免费额度已用完。请到阿里云控制台充值；如果在百炼里开启了「免费额度用完即停」，请关掉它。然后可以重新分析这张照片。';

  @override
  String get errBillingQwenText =>
      '阿里云账户余额或免费额度已用完。请到阿里云控制台充值；如果在百炼里开启了「免费额度用完即停」，请关掉它再试。';

  @override
  String errQuotaPausedText(String time) {
    return 'Gemini 今天的额度已用完，暂停到$time。想现在继续，可以在设置里更换模型、Key 或服务。';
  }

  @override
  String get errBadResponse => 'AI 的回答无法使用。';

  @override
  String get errAnswerCutOff => 'AI 的回答太长，被截断了。请一次少记几样食物。';

  @override
  String get errDeclinedText => '服务拒绝回答，请换个说法。';

  @override
  String get errBadPhoto => '这张照片无法读取。';

  @override
  String get errLeftoverUnsure =>
      '这张照片像是之前某一餐的剩菜，但 AI 不确定是哪一餐，所以没有记录，也没有扣除。可以用「扣除剩菜」手动扣除。';

  @override
  String get errServerBusy => '你的服务器正在处理另一张照片 —— 照片已保留，稍后会自动重试。';

  @override
  String get mealCardAutoTitle => '🍽️ 已自动记录一餐';

  @override
  String mealCardSavedTitle(String kcal) {
    return '🍽️ 已记录约 $kcal 千卡';
  }

  @override
  String mealCardPhotoTaken(String time) {
    return '拍摄时间：$time';
  }

  @override
  String get mealCardLeftoverTitle => '🍽️ 已扣除剩菜';

  @override
  String get notificationChannelName => '每日总结';

  @override
  String get notificationChannelDescription => '在你设定的时间发送当天的热量总结';

  @override
  String get dayLoadFailed => '无法加载这一天的记录。';

  @override
  String get todayLoadFailed => '无法加载今天的记录。';

  @override
  String todayScanChecking(int current, int total) {
    return '正在检查照片：第 $current 张，共 $total 张';
  }

  @override
  String get todayScanKeepOpen => '请保持动筷日记打开。';

  @override
  String get todayScanCheckingLabel => '正在检查照片。请保持动筷日记打开。';

  @override
  String todayScanCheckingValue(int current, int total) {
    return '第 $current 张，共 $total 张';
  }

  @override
  String get todayRestoring => '正在从 iCloud 恢复饮食记录…';

  @override
  String todayRestoringPictures(int done, int total) {
    return '饮食记录已恢复，正在恢复图片（$done/$total）';
  }

  @override
  String get todayRestoringPicturesLabel => '饮食记录已恢复，正在恢复图片。请保持动筷日记打开。';

  @override
  String todayScanDone(int count) {
    return '已检查 $count 张照片。';
  }

  @override
  String todayScanWaiting(int count) {
    return '还有 $count 张照片没有检查。';
  }

  @override
  String todayScanWaitingReason(int count, String reason) {
    return '还有 $count 张照片没有检查（$reason）。';
  }

  @override
  String todayScanPausedKey(String time) {
    return 'AI 服务拒绝了你的 API Key。照片都会保留，换上可用的 Key 后会继续记录。下次自动再试：$time。';
  }

  @override
  String todayScanPausedLimit(String time) {
    return 'AI 服务今天的额度已用完。照片都会保留。下次自动再试：$time。';
  }

  @override
  String todayScanUnchecked(int count, String date) {
    return '$date之前拍的照片，最多有 $count 张还没有检查。';
  }

  @override
  String scanLoggedSomeEarlier(int count, int earlier) {
    return '已记录 $count 餐，其中 $earlier 餐是今天之前的。';
  }

  @override
  String scanLoggedEarlier(int count) {
    return '已记录 $count 餐，都是今天之前的。';
  }

  @override
  String get historyLoadFailed => '无法加载历史记录。';

  @override
  String get dayNoMeals => '没有记录';

  @override
  String get dayEmpty => '点 + 添加一餐。';

  @override
  String get dayAddMealTooltip => '给这一天加一餐';

  @override
  String get dayBefore => '前一天';

  @override
  String get dayAfter => '后一天';

  @override
  String mealMovedToDay(String day) {
    return '已移到$day。';
  }

  @override
  String get notFoodTag => '非食物';

  @override
  String get correctedBadge => '已修正';

  @override
  String get captureMetaGlasses => 'Meta 眼镜';

  @override
  String get fixRequestFailed => '刚才的请求没有成功。';

  @override
  String get fixTitle => '修改某餐';

  @override
  String get fixIntro =>
      '说出要改或要删的内容 —— 用你习惯的方式描述那一餐（「那碗面」、「早餐」、「600 千卡那个」），任何语言都可以。要把某餐挪到别的日期或时间，请在「今天」或「历史」里点开那一餐，修改日期或时间。';

  @override
  String get fixPickHeader => '点一餐来修改或删除';

  @override
  String get fixOlderNote => '更早的记录在「历史」里。';

  @override
  String get fixSayHeader => '也可以写一句话，让 AI 来改';

  @override
  String get fixNamingTip => '最近 7 天的餐都可以修改或删除。说出食物名最稳妥。';

  @override
  String get fixLabel => '要改什么？';

  @override
  String get fixHint => '例如：「那碗面其实是烧鸭饭」\n或「删除刚才那杯咖啡」';

  @override
  String get working => '处理中…';

  @override
  String get fixApply => '应用修改';

  @override
  String get fixAppliedHeader => '本次的改动';

  @override
  String get editorSaveConflict => '这餐刚刚被更新，请查看。';

  @override
  String get editorSaveFailed => '没能保存这一餐，请再试一次。';

  @override
  String get editorPhotoAlreadyLogged =>
      '这张照片已经记录过了，你填的数字没有保存。可以在「今天」里打开那一餐修改。';

  @override
  String get editorDeleteFailed => '没能删除这一餐，请再试一次。';

  @override
  String get editorDeleteTitle => '删除这一餐？';

  @override
  String get editorDeleteBody => '它会从历史和总计中移除。此操作无法撤销。';

  @override
  String get editorTitleAdd => '添加一餐';

  @override
  String get editorTitleEdit => '编辑这一餐';

  @override
  String get editorDeleteTooltip => '删除这一餐';

  @override
  String get editorDescriptionLabel => '吃了什么？';

  @override
  String get mealPhotoLabel => '这一餐的照片';

  @override
  String get mealPhotoSmallOnly => '无法显示原照片，只有随这一餐保存的小图。';

  @override
  String get editorTotalsHeader => '总计';

  @override
  String get editorCaloriesLabel => '热量';

  @override
  String get editorItemsHeader => '食物';

  @override
  String get editorTotalsDerivedHint => '总计随下面的食物变化';

  @override
  String editorFoodsApart(String sum, String total) {
    return '下面的食物合计 $sum，不是 $total。';
  }

  @override
  String editorFoodsApartUse(String sum) {
    return '改用 $sum';
  }

  @override
  String get editorAddItem => '添加食物';

  @override
  String editorSimilarPhotos(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '另有 $count 张相似照片，未计入',
    );
    return '$_temp0';
  }

  @override
  String get editorSimilarLogSeparately => '单独记为一餐';

  @override
  String get editorAdd => '添加';

  @override
  String get editorItemLabel => '食物';

  @override
  String get editorPortionLabel => '份量';

  @override
  String editorItemShowMacros(String item) {
    return '显示「$item」的蛋白质、碳水和脂肪';
  }

  @override
  String editorItemHideMacros(String item) {
    return '收起「$item」的蛋白质、碳水和脂肪';
  }

  @override
  String editorItemShowMacrosNth(int n) {
    return '显示第 $n 项食物的蛋白质、碳水和脂肪';
  }

  @override
  String editorItemHideMacrosNth(int n) {
    return '收起第 $n 项食物的蛋白质、碳水和脂肪';
  }

  @override
  String editorErrNotNumber(String label) {
    return '$label必须是数字。';
  }

  @override
  String editorErrNegative(String label) {
    return '$label不能为负数。';
  }

  @override
  String editorErrTooLarge(String label, String max) {
    return '$label太大了（上限 $max）。';
  }

  @override
  String editorErrPortionZero(String label) {
    return '$label不能为 0。没吃的话，请移除这一项。';
  }

  @override
  String editorErrDescTooLong(String max) {
    return '描述太长了（上限 $max 字）。';
  }

  @override
  String get editorErrDate => '日期必须是真实存在的 YYYY-MM-DD 日期。';

  @override
  String get editorErrTime => '时间格式应类似 07:30 PM。';

  @override
  String editorErrTooManyItems(String max) {
    return '食物太多了（上限 $max 项）。';
  }

  @override
  String editorErrsNeedFixing(int count) {
    return '有 $count 处需要修改，请看顶部。';
  }

  @override
  String get editorFieldCalories => '热量';

  @override
  String editorItemFieldCalories(int n) {
    return '第 $n 项食物的热量';
  }

  @override
  String editorItemFieldProtein(int n) {
    return '第 $n 项食物的蛋白质';
  }

  @override
  String editorItemFieldCarbs(int n) {
    return '第 $n 项食物的碳水';
  }

  @override
  String editorItemFieldFat(int n) {
    return '第 $n 项食物的脂肪';
  }

  @override
  String editorItemFieldPortion(int n) {
    return '第 $n 项食物的份量';
  }

  @override
  String get editorItemKcalLabel => '千卡';

  @override
  String get covPermissionRequired => '检查需要照片权限。';

  @override
  String get covCheckFailed => '没能检查照片，请再试一次。';

  @override
  String get covNoAnalysis => '现在无法使用 AI。请在 设置 › AI 服务 里完成设置，或等额度恢复后再试。';

  @override
  String covBulkTitle(String verb, int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 张照片',
    );
    return '$verb $_temp0？';
  }

  @override
  String covBulkBody(int minutes, int count) {
    String _temp0 = intl.Intl.pluralLogic(
      minutes,
      locale: localeName,
      other: '$minutes 分钟',
    );
    String _temp1 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 次 AI 请求',
    );
    return '每张照片会依次单独分析 —— 预计约 $_temp0、$_temp1。你可以离开此页面，处理会继续。';
  }

  @override
  String get covPhotoUnreadable => '这张照片已无法读取。';

  @override
  String get covTitle => '照片覆盖检查';

  @override
  String covIntro(int days) {
    return '检查最近 $days 天的每张照片是否已记录。检查本身不会把照片发给 AI。';
  }

  @override
  String get covChecking => '检查中…';

  @override
  String get covRun => '开始检查';

  @override
  String covNeverScanned(int count) {
    return '从未扫描（$count）';
  }

  @override
  String get covLogAll => '全部记录';

  @override
  String covLogPicked(int count) {
    return '记录 $count 张';
  }

  @override
  String get covMissingHelp => '点选拍了食物的照片，就只记录选中的。每张照片会向 AI 发送一次请求。';

  @override
  String covMoreLogAll(int count) {
    return '…还有 $count 张 ——「全部记录」会覆盖全部。';
  }

  @override
  String covJudgedNotFood(int count) {
    return '判定为「非食物」（$count）';
  }

  @override
  String get covAnalyzeAgain => '重新分析';

  @override
  String covAnalyzePicked(int count) {
    return '重新分析 $count 张';
  }

  @override
  String get covEnterYourself => '手动记录';

  @override
  String get covNotFoodHelp =>
      'AI 认为这些照片里没有食物。「重新分析」会全部再问一次 AI。如果其中有一餐，点选那张照片就只分析它，或点铅笔手动记录。';

  @override
  String covFailedEarlier(int count) {
    return '之前失败（$count）';
  }

  @override
  String get covRetryAll => '全部重试';

  @override
  String covRetryPicked(int count) {
    return '重试 $count 张';
  }

  @override
  String get covFailedHelp =>
      '「全部重试」会再问一次 AI（同样的错误多半会重现）。点选照片就只重试选中的，或点铅笔手动记录。';

  @override
  String covMoreRetryAll(int count) {
    return '…还有 $count 张 ——「全部重试」会覆盖全部。';
  }

  @override
  String covAllAccounted(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '全部 $count 张照片都检查过了，没有遗漏。',
      one: '这张照片检查过了，没有遗漏。',
      zero: '这段时间内没有需要检查的照片。',
    );
    return '$_temp0';
  }

  @override
  String covSummary(int scanned, int missing) {
    return '已检查 $scanned 张 —— $missing 张从未扫描。';
  }

  @override
  String get covLimitedAccess =>
      '注意：动筷日记只有部分照片的权限，只能检查你选中的照片。在系统设置里允许访问所有照片，才能得到完整结果。';

  @override
  String get covTruncated => '这几天的照片超过 2000 张，最早的那些没有检查。把天数选少一些，就能全部检查。';

  @override
  String get covVerbLog => '记录';

  @override
  String get covVerbRetry => '重试';

  @override
  String get covProgLogging => '记录';

  @override
  String get covProgReanalyzing => '重新分析';

  @override
  String get covProgRetrying => '重试';

  @override
  String covStopped(String label, int attempted, int total, int remaining) {
    String _temp0 = intl.Intl.pluralLogic(
      remaining,
      locale: localeName,
      other: '$remaining 张',
    );
    return '$label已停止（共 $total 张，处理了 $attempted 张）：现在无法分析（额度暂停或缺少 Key）。剩下的 $_temp0没有处理，请稍后再试一次。';
  }

  @override
  String covStoppedBecause(
    String label,
    int attempted,
    int total,
    String reason,
    int remaining,
  ) {
    String _temp0 = intl.Intl.pluralLogic(
      remaining,
      locale: localeName,
      other: '$remaining 张',
    );
    return '$label到第 $attempted 张时停止了（共 $total 张）：$reason剩下的 $_temp0没有处理，请稍后再试一次。';
  }

  @override
  String covStoppedLast(String label, int attempted, int total, String reason) {
    return '$label到第 $attempted 张时停止了（共 $total 张）：$reason';
  }

  @override
  String covStoppedNoRetry(
    String label,
    int attempted,
    int total,
    String reason,
  ) {
    return '$label到第 $attempted 张时停止了（共 $total 张）：$reason。监控相册已关闭，不会自动重试，请稍后再试一次。';
  }

  @override
  String covStoppedNoRetryHttps(
    String label,
    int attempted,
    int total,
    String problem,
  ) {
    String _temp0 = intl.Intl.selectLogic(problem, {
      'certificate': '服务器的 https 证书无法验证（可能已过期，或不是手机信任的机构签发的，也可能是手机的日期不对）',
      'other': '服务器没有用 https 回应（地址可能指向了它的 http 端口，也可能是 Wi-Fi 登录页面在回应）',
    });
    return '$label到第 $attempted 张时停止了（共 $total 张）：$_temp0。监控相册已关闭，不会自动重试，请解决后再试一次。';
  }

  @override
  String covSummaryFailed(int scanned, int failed) {
    return '已检查 $scanned 张 —— $failed 张失败：可以重试，或在下方手动记录。';
  }

  @override
  String covMoreNotFood(int count) {
    return '…还有 $count 张。';
  }

  @override
  String covShowMore(int count) {
    return '再显示 $count 张';
  }

  @override
  String covLogged(int count) {
    return '已记录（$count）';
  }

  @override
  String get covShowLogged => '显示已记录的照片';

  @override
  String covDone(String label, int count) {
    return '$label完成（$count 张照片）。';
  }

  @override
  String covDoneNoFood(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'AI 没有在这 $count 张照片里看到食物，没有记录。',
      one: 'AI 没有在这张照片里看到食物，没有记录。',
    );
    return '$_temp0';
  }

  @override
  String covDoneSomeNoFood(int count) {
    return '其中 $count 张没有食物。';
  }

  @override
  String covDoneFailures(String label, int failures, int count) {
    return '$label完成 —— $count 张中有 $failures 张无法处理（已保留在「之前失败」列表中以便重试）。';
  }

  @override
  String covDaysShort(int days) {
    return '$days 天';
  }

  @override
  String covLoggedAsMeals(int count) {
    return '已记录 $count 餐';
  }

  @override
  String covNotFoodCount(int count) {
    return '$count 张非食物';
  }

  @override
  String covLeftoverCount(int count) {
    return '$count 张剩菜照片（已从原餐扣除）';
  }

  @override
  String covFailedCount(int count) {
    return '$count 张失败';
  }

  @override
  String covDeletedCount(int count) {
    return '$count 张已被你删除';
  }

  @override
  String covInFlightCount(int count) {
    return '$count 张分析中';
  }

  @override
  String covUnreadableCount(int count) {
    return '$count 张无法读取';
  }

  @override
  String covTooLargeCount(int count) {
    return '$count 张过大无法分析';
  }

  @override
  String covGlassesOffCount(int count) {
    return '$count 张 Meta 眼镜照片（已在 设置 › 照片 里关闭）';
  }

  @override
  String get macroNoBreakdown => '没有记录蛋白质、碳水和脂肪。';

  @override
  String get setupLinkTitle => '用此链接配置服务器？';

  @override
  String setupLinkBody(String server, String backend, String keyTail) {
    return '服务器：$server\nAI：$backend\n上传密钥：••••$keyTail\n\n你的餐食照片会发送到这台服务器进行分析，请确认它是你自己的。';
  }

  @override
  String setupLinkReplacesAi(String provider) {
    return '这会替换你现在使用的 $provider，它的 API Key 会保留。';
  }

  @override
  String setupLinkReplacesServer(String host) {
    return '这会替换你的服务器 $host 和它的上传密钥。';
  }

  @override
  String get setupLinkAnother => '又收到一个配置链接。这里问的仍是第一个。要用另一个，请取消后重新打开它。';

  @override
  String get setupLinkConfirm => '使用这台服务器';

  @override
  String get setupLinkDone => '服务器已配置 —— 照片将由你的服务器分析。';

  @override
  String get setupLinkInvalid => '这个配置链接无效。';

  @override
  String setupLinkSharing(String company) {
    return '服务器会把你的照片、饮食偏好、餐食描述、最近的餐食，以及你在「编辑这一餐」里发送的说明（连同那一餐）转交给 $company。确认即表示你同意；可以在设置里停止。';
  }

  @override
  String get serverLoginRow => '服务器 Claude 登录';

  @override
  String get serverLoginOk => '已登录 ✓';

  @override
  String get serverLoginMissing => '未登录';

  @override
  String get serverLoginUnknown => '无法检查';

  @override
  String get serverLoginChecking => '检查中…';

  @override
  String get serverLoginFooter =>
      '已登录：无需再连接。未登录：用下方「连接 Claude」。无法检查：连不上服务器，或服务器不接受上传密钥。';

  @override
  String get errServerFailed => '你的服务器这次没能分析这张照片 —— 已保留，稍后会自动重试。';

  @override
  String get errServerSignIn =>
      '你服务器上的 Claude 登录已失效。照片已保留，请到 设置 › AI 服务 › 你自己的服务器 重新「连接 Claude」。';

  @override
  String get errServerSignInText =>
      '你服务器上的 Claude 登录已失效，请到 设置 › AI 服务 › 你自己的服务器 重新「连接 Claude」。';

  @override
  String get errServerPlanEndedPhoto =>
      '你的服务器用不了它的 Claude 套餐。照片已保留。可能是套餐已到期，或有欠费，请到 claude.ai 查看。';

  @override
  String get errServerPlanEnded =>
      '你的服务器用不了它的 Claude 套餐，可能是套餐已到期，或有欠费。请到 claude.ai 查看，处理好后再试。';

  @override
  String errServerPlanLimit(String time) {
    return '你服务器上的 Claude 套餐额度已用完，$time 恢复。照片已保留，到时会自动重试。';
  }

  @override
  String errServerPlanLimitText(String time) {
    return '你服务器上的 Claude 套餐额度已用完，$time 恢复，请到时再试。';
  }

  @override
  String errServerModelLimit(String time) {
    return '你服务器所用的 Claude 模型额度已用完，$time 恢复。照片已保留，到时会自动重试。想现在继续，可在 设置 › AI 服务 › 你自己的服务器 › 模型 里换一个模型。';
  }

  @override
  String errServerModelLimitText(String time) {
    return '你服务器所用的 Claude 模型额度已用完，$time 恢复。请到时再试，或在 设置 › AI 服务 › 你自己的服务器 › 模型 里换一个模型。';
  }

  @override
  String errServerFailedFinal(String reason) {
    return '你的服务器没能分析这张照片：$reason。可在 设置 › 照片覆盖检查 里重试。';
  }

  @override
  String get serverReasonNoResult => 'AI 的回答无法使用';

  @override
  String errServerModelRefused(String reason) {
    return '你的服务器无法使用所选模型：$reason —— 请在 设置 › AI 服务 › 你自己的服务器 › 模型 里换一个模型。';
  }

  @override
  String nlServerModelRefused(String reason) {
    return '❌ 你的服务器无法使用所选模型：$reason —— 请在 设置 › AI 服务 › 你自己的服务器 › 模型 里换一个模型。';
  }

  @override
  String outcomeRetryLaterMsg(String reason) {
    return '这次没有分析成功（$reason）—— 可以点「重试」，或稍后再选这张照片。';
  }

  @override
  String outcomeShareRetryMsg(String reason) {
    return '分享的照片这次没能分析（$reason）—— 请稍后重新分享。';
  }

  @override
  String outcomePickRetryMsg(String reason) {
    return '这张照片没能分析（$reason）—— 请稍后重新选择它。';
  }

  @override
  String pickedNotYetMsg(String reason) {
    return '还没有分析（$reason）。';
  }

  @override
  String outcomePickWaitsMsg(String line, int count) {
    return '$line$count 张照片在「今天」等待重试。';
  }

  @override
  String pickedPhotosNotSent(String line, int count) {
    return '$line之后选择的 $count 张也没有发送。';
  }

  @override
  String outcomeShareFixAddressMsg(String reason) {
    return '分享的照片没有分析。$reason改好后请重新分享。';
  }

  @override
  String get reasonRateLimited => 'AI 服务暂时限制了请求次数';

  @override
  String get reasonQuotaPaused => '今天的额度已用完';

  @override
  String get reasonBilling => '服务账户需要充值或调高消费上限';

  @override
  String get reasonNetwork => '网络或服务问题';

  @override
  String get reasonServerBusy => '你的服务器正在处理另一张照片';

  @override
  String get reasonServerSignIn => '你服务器上的 Claude 登录已失效';

  @override
  String get reasonServerPlanEnded => '你服务器上的 Claude 套餐可能已到期，或有欠费';

  @override
  String get reasonServerPlanLimit => '你服务器上的 Claude 套餐额度已用完';

  @override
  String get reasonServerModelLimit => '你服务器所用的 Claude 模型额度已用完';

  @override
  String get reasonServerFailed => '你的服务器这次没能分析';

  @override
  String get reasonLeftoverConflict => '它所属的那一餐刚被修改';

  @override
  String get reasonNoApiKey => '还没有设置 API Key';

  @override
  String get reasonNoServerKey => '还没有设置服务器地址或上传密钥';

  @override
  String get reasonNotAllowed => '还没有允许把照片发送给这个 AI 服务';

  @override
  String get errNotAllowed =>
      '没有发送任何内容：还没有允许把照片发送给这个 AI 服务。下次添加照片时，动筷日记会先征求你的同意。';

  @override
  String errRegionBlocked(String provider) {
    return '$provider 在当前网络地区不可用 —— 请检查 VPN 节点（香港等地区不支持）。';
  }

  @override
  String get errContentBlocked => '服务拒绝分析这张照片 —— 可以手动记录。';

  @override
  String get errProjectBlocked =>
      'Key 有效，但 Google 不允许这个项目使用 API。请到 AI Studio 验证项目或开通付费，或到 Google Cloud 启用这个 API；在同一个项目里新建 Key 没有用。';

  @override
  String reasonRegionBlocked(String provider) {
    return '$provider 在当前网络地区不可用';
  }

  @override
  String diagFixVpnRegion(String provider) {
    return '把 VPN 换到 $provider 支持的地区的节点（如美国、日本、新加坡；香港不支持），或改用 DeepSeek / 通义千问 / 豆包 / 智谱 GLM（无需 VPN）。';
  }

  @override
  String get regionProviderFallback => '当前 AI 服务';

  @override
  String errServerRejected(String code) {
    return '你的服务器拒绝了这次请求（$code）。请把动筷日记和服务器更新到匹配的版本，然后在 设置 › 照片覆盖检查 里重试。';
  }

  @override
  String get watcherPermissionDenied => '自动记录需要相册访问权限。';

  @override
  String get watcherOnQuotaPaused => '监控相册已打开，但 AI 今天的额度已用完。新照片会等额度恢复后再分析。';

  @override
  String get watcherOnNoKey => '监控相册已打开，但上方的「AI 服务」设置好之前，照片不会被记录。';

  @override
  String autoScanPausedKey(String time) {
    return '监控相册已暂停：服务拒绝了 API Key。照片都会保留 —— 在 AI 服务里更换 Key，或「测试当前服务」通过后立即恢复（$time 自动再试）。';
  }

  @override
  String autoScanPausedServerKey(String time) {
    return '监控相册已暂停：你的服务器没有接受上传密钥。照片都会保留 —— 在 AI 服务里更换密钥，或「测试当前服务」通过后立即恢复（$time 自动再试）。';
  }

  @override
  String autoScanPausedModelMissing(String time) {
    return '监控相册已暂停：所选模型无法使用。照片都会保留 —— 在 AI 服务里换一个模型、或「测试当前服务」通过后立即恢复（$time 自动再试）。';
  }

  @override
  String autoScanPausedKeyUnsendable(String time) {
    return '监控相册已暂停：保存的 Key 含有无法发送的字符，所以没有用它发送任何内容。照片都会保留 —— 重新复制 Key 并粘贴到 AI 服务里即可立即恢复（$time 自动再试）。';
  }

  @override
  String autoScanPausedRegion(String provider, String time) {
    return '监控相册已暂停：$provider 在当前网络地区不可用。照片都会保留 —— 换好 VPN 节点后「测试当前服务」或在「记录 › 从最近照片选择」里添加一张照片即可立即恢复（$time 自动再试）。';
  }

  @override
  String autoScanPausedBilling(String provider, String time) {
    return '监控相册已暂停：$provider 账户的余额或额度已用完，或已达到消费上限。照片都会保留 —— 充值或调高上限后「测试当前服务」通过，或在「记录 › 从最近照片选择」里添加一张照片即可立即恢复（$time 自动再试）。';
  }

  @override
  String autoScanPausedAccount(String provider, String time) {
    return '监控相册已暂停：Key 有效，但 $provider 还不允许你的账户使用这项服务。照片都会保留 —— 在服务商控制台处理好后「测试当前服务」通过、或在「记录 › 从最近照片选择」里添加一张照片即可立即恢复（$time 自动再试）。';
  }

  @override
  String get autoScanNoticeKey =>
      'AI 服务拒绝了你的 API Key。请在「设置 › AI 服务」里更换。照片都会保留。';

  @override
  String get autoScanNoticeServerKey =>
      '你的服务器没有接受上传密钥。请在「设置 › AI 服务」里检查。照片都会保留。';

  @override
  String get autoScanNoticeKeyUnsendable =>
      '保存的 API Key 含有无法发送的字符。请在「设置 › AI 服务」里重新粘贴。照片都会保留。';

  @override
  String autoScanNoticeRegion(String provider) {
    return '$provider 在当前网络下不可用。可用之后，请在「设置 › AI 服务」里点「测试当前服务」。照片都会保留。';
  }

  @override
  String autoScanNoticeBilling(String provider) {
    return '$provider 账户的余额或额度已用完。请到服务商网站充值或调高上限。照片都会保留。';
  }

  @override
  String autoScanNoticeAccount(String provider) {
    return '$provider 还不允许你的账户使用这项服务。请登录服务商网站查看原因。照片都会保留。';
  }

  @override
  String get autoScanNoticeModel => '所选模型无法使用。请在「设置 › AI 服务」里换一个。照片都会保留。';

  @override
  String get autoScanNoticeServer => '你的服务器无法运行 AI。照片都会保留，恢复后会自动记录。';

  @override
  String get autoScanNoticeProfile =>
      '你的饮食偏好太长，你的服务器不接受。请在「设置 › 饮食偏好」里缩短。照片都会保留。';

  @override
  String get autoScanPausedTitle => '自动记录已暂停';

  @override
  String get watcherLimitedAccess =>
      '目前只共享了部分选中的照片，新的食物照片不会被自动看到。请允许访问所有照片，才能自动记录。';

  @override
  String get watcherLimitedFooter => '动筷日记无法访问你的全部照片，新拍的照片不会被自动记录。';

  @override
  String get fixAction => '去修复';

  @override
  String get importDialogTitle => '导入数据';

  @override
  String get importDialogBody =>
      '选择导出的文件，或粘贴文件的内容。新的餐会加进来，这台手机上已有的餐会保留。如果某一餐你在文件里改过、在这台手机上没改过，就采用你改过的数字。';

  @override
  String get importAction => '导入';

  @override
  String get importNothingNew => '没有可导入的新内容 —— 那个文件里的记录这里都已经有了。';

  @override
  String importDoneParts(String parts) {
    return '已导入 $parts。';
  }

  @override
  String importPartMeals(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    return '$countString 餐';
  }

  @override
  String importPartPictures(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    return '$countString 张图片';
  }

  @override
  String importPartWeights(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    return '$countString 条体重记录';
  }

  @override
  String importPartMeasurements(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    return '$countString 天的围度';
  }

  @override
  String importPartWorkouts(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    return '$countString 条健身记录';
  }

  @override
  String importPartActivities(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    return '$countString 条活动记录';
  }

  @override
  String importPartsComma(String first, String next) {
    return '$first、$next';
  }

  @override
  String importPartsAnd(String first, String last) {
    return '$first和 $last';
  }

  @override
  String importMealsKept(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    return '另有 $countString 餐这台手机上已经有了。';
  }

  @override
  String importMealsCorrected(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    return '这台手机上有 $countString 餐换成了你改过的数字。';
  }

  @override
  String importMealsDiffer(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    return '有 $countString 餐在文件里的数字不一样，保留了这台手机上的数字。';
  }

  @override
  String importRefused(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    return '文件里有 $countString 条记录读不了，没有导入。如果文件来自更新版本的动筷日记，请先更新这台手机上的 App，再导入一次。';
  }

  @override
  String get importRunning => '正在导入…请保持动筷日记打开。';

  @override
  String get importFailed => '导入失败，请再试一次。';

  @override
  String get exportFailed => '导出失败，请再试一次。';

  @override
  String get exportShareSubject => '动筷日记数据导出';

  @override
  String get importErrNotJson => '动筷日记无法读取这些内容。请选择「导出数据」保存的文件；如果是粘贴的，请粘贴完整。';

  @override
  String get importErrNotExport => '这个文件不是动筷日记的导出文件。';

  @override
  String get importErrDamaged => '这份导出文件已损坏。请用「导出数据」重新导出一份，再导入。';

  @override
  String get importFromClipboard => '从剪贴板导入';

  @override
  String get importFieldHint => '或在这里粘贴较小的导出内容';

  @override
  String importClipboardRead(String size) {
    return '已读取 $size';
  }

  @override
  String get importClipboardEmpty => '没有从剪贴板读到文本。请先复制导出内容，再试一次。如果手机询问，请允许粘贴。';

  @override
  String get nlSomethingWrong => '❌ 处理这条消息时出了点问题，请重试。';

  @override
  String get nlMissingServer => '❌ 还没有配置服务器——请先在「设置」里填写服务器地址和上传密钥。';

  @override
  String nlMissingKey(String provider) {
    return '❌ 还没有 $provider 的 API Key——请先在「设置」里添加，才能用文字记录。';
  }

  @override
  String get nlTypeFirst => '先输入你吃了什么。';

  @override
  String get nlErrorContactingAi => '❌ 联系 AI 失败，请重试。';

  @override
  String get nlNoFoodDetected => '🚫 这段描述里没有识别出食物。';

  @override
  String get nlInvalidMealIndex => '❌ 没弄清你说的是哪一餐。请说出食物名，例如「那碗面」。';

  @override
  String get nlCorrectedMeal => '✏️ 已修正这一餐！';

  @override
  String nlKcalChange(String oldKcal, String newKcal, String diff) {
    return '🔥 $oldKcal → $newKcal（$diff）';
  }

  @override
  String nlDeleteAsk(int count) {
    return '🗑️ 删除 $count 餐？';
  }

  @override
  String get nlDeleteCancelled => '👍 已取消——没有删除任何记录。';

  @override
  String nlDeletedMeals(int count) {
    return '🗑️ 已删除 $count 餐：';
  }

  @override
  String get nlAddedManualMeal => '✅ 已添加手动记录的一餐：';

  @override
  String nlMealLabel(String desc, String date, String time, String kcal) {
    return '$desc（$date $time，~$kcal）';
  }

  @override
  String get nlUnnamedMeal => '未命名的一餐';

  @override
  String nlResultItem(String name, String kcal) {
    return '  • $name：~$kcal';
  }

  @override
  String nlThisMeal(String kcal) {
    return '📊 这一餐：~$kcal';
  }

  @override
  String nlMacroAmount(String label, String grams) {
    return '$label ${grams}g';
  }

  @override
  String nlItemSumMismatch(String itemSum, String total) {
    return '⚠️ 各项食物合计约 $itemSum，但这一餐总计约 $total —— 如果不对，请在「今天」里点开这一餐修改。';
  }

  @override
  String nlQuotaPaused(String until, String remaining) {
    return '⏸️ Gemini 暂停中。\n\nGemini 今天的免费额度已用完，暂停到 $until（还剩约 $remaining）。\n\n文字修正和文字记录也需要 Gemini，所以这次没有发送请求。\n\n想现在继续，可以在「设置 › AI 服务」里换一个模型或服务商。';
  }

  @override
  String nlPauseRemaining(
    String unit,
    String hours,
    String minutes,
    String seconds,
  ) {
    String _temp0 = intl.Intl.selectLogic(unit, {
      'seconds': '$seconds 秒',
      'minutes': '$minutes 分钟',
      'other': '$hours 小时 $minutes 分',
    });
    return '$_temp0';
  }

  @override
  String get nlNoActions => '❌ 我没弄明白该做什么。请一次只说一件事，比如「把那碗面改成烧鸭饭」。';

  @override
  String get nlRequestFailed => '❌ 这个请求失败了，请重试。';

  @override
  String nlAllActionsFailed(int count) {
    return '❌ 请求的 $count 项操作全部失败，请重试。';
  }

  @override
  String nlSomeActionsFailed(int failed, int total) {
    return '⚠️ 请求的 $total 项操作中有 $failed 项失败——其余已生效。';
  }

  @override
  String get nlCannotCorrectNoMeals => '❌ 最近 7 天没有可以修改的餐。';

  @override
  String get nlCorrectionUnusable =>
      '❌ AI 的回答无法使用，所以这一餐没有修改。请换个说法，比如「那碗面其实是烧鸭饭，大约 780 千卡」。';

  @override
  String get nlCannotDeleteNoMeals => '❌ 最近 7 天没有可以删除的餐。';

  @override
  String get nlDeleteWhich => '❌ 没弄清要删除哪几餐，请说得具体一点。';

  @override
  String get nlDeleteNoMatch => '❌ 在最近的记录里没有找到对应的餐。';

  @override
  String get nlWeightUnreadable => '⚖️ 没有读到有效的体重（30–300 公斤）。试试「我今天 72.5 公斤」。';

  @override
  String nlWeightLogged(String kg, String date) {
    return '⚖️ 已记录 $date 的体重：$kg 公斤。';
  }

  @override
  String nlWeightLoggedLb(String lb, String date) {
    return '⚖️ 已记录 $date 的体重：$lb 磅。';
  }

  @override
  String get nlActivityUnreadable => '🏃 没有找到可记录的运动数据。试试「跑了 5 公里，消耗 450 千卡」。';

  @override
  String nlActivityLogged(String bits, String date) {
    return '🏃 已记录活动：$bits（$date）。';
  }

  @override
  String nlStepsAmount(String steps) {
    return '$steps 步';
  }

  @override
  String nlKmAmount(String km) {
    return '$km 公里';
  }

  @override
  String nlMilesAmount(String miles) {
    return '$miles 英里';
  }

  @override
  String get nlChatFallback => '我不太明白你的意思。试着描述一餐，或者说说要改什么吧！';

  @override
  String assistAppliedSnack(String brand, String before, String after) {
    return '已采用 $brand 公布的数值：$before → $after 千卡';
  }

  @override
  String get assistUndo => '撤销';

  @override
  String get settingsSectionRestaurant => '餐厅营养';

  @override
  String get settingsRowRestaurantMode => '查询餐厅营养';

  @override
  String get restaurantModeSheetTitle => '查询餐厅营养';

  @override
  String get restaurantModeOff => '关闭';

  @override
  String get restaurantModeAuto => '不确定时';

  @override
  String get restaurantModeAlways => '总是';

  @override
  String get restaurantModeHelper =>
      '当 AI 对餐厅餐的估算没有把握，或者比较有把握但杯子、袋子或小票上印有连锁品牌时，动筷日记会查看该连锁店是否公布了营养信息。只查询在美国吃的餐。';

  @override
  String get restaurantModeHelperAlways =>
      '每张餐厅或外卖的照片，以及杯子或袋子上有连锁品牌的其他照片，动筷日记都会查询该连锁店公布的营养信息。只查询在美国吃的餐。';

  @override
  String get settingsRowRestaurantLocation => '使用照片位置';

  @override
  String get restaurantLocationOffHint => '仅按品牌：只用杯子、袋子或小票上印的品牌名。';

  @override
  String get restaurantLocationAndroidHint => 'Android 只按印出的品牌查询。';

  @override
  String get restaurantLocationHttpHint => '附近餐厅查询需要你的服务器使用 https；仅按品牌查询仍可使用。';

  @override
  String get restaurantTimeZoneHint =>
      '手机当前的时区不在美国，所以现在不会进行查询：公布的营养信息只适用于美国的餐厅。';

  @override
  String get restaurantRegionHint =>
      '手机的地区不是美国，而这里不使用照片的位置，所以不会进行查询。公布的营养信息只适用于美国的餐厅。';

  @override
  String get restaurantRecipientClaudePlan =>
      '查询会发送到你自己的服务器，它使用 Anthropic 的 Claude 网页搜索。';

  @override
  String get restaurantRecipientAnthropic =>
      '查询会用你的密钥发送给 Anthropic（Claude 网页搜索）。';

  @override
  String get restaurantRecipientOpenrouter =>
      '查询会发送给 OpenRouter（再由它转交给你所选模型的厂商）及其搜索合作方 Exa。';

  @override
  String restaurantUnsupported(String provider) {
    return '$provider 暂不支持此功能。使用 Anthropic 或 OpenRouter 的 API Key，或你自己服务器上的 Claude 时可用。';
  }

  @override
  String get restaurantNeedsServerAddress => '先填写你的服务器地址才能使用。';

  @override
  String get restaurantSuggestOnly => '使用你自己的服务器时，公布的数值只作为建议，由你决定是否采用。';

  @override
  String get restaurantServerOutdated => '你的服务器需要更新才能使用此功能。';

  @override
  String get restaurantServerDisabled => '你的服务器未开启餐厅查询。';

  @override
  String get settingsRowRestaurantPaused => '查询已暂停';

  @override
  String get restaurantPausedReview => '查看';

  @override
  String get restaurantPausedHint => '在你同意把查询发送给新的 AI 服务或服务器之前，查询会暂停。';

  @override
  String get settingsRowClearLearnedPlaces => '清除已记住的地点';

  @override
  String get clearPlacesTitle => '清除已记住的地点？';

  @override
  String get clearPlacesBody =>
      '动筷日记会忘记你确认过或标记为不对的餐厅、你标记为「不是餐厅的」地点、保存的查询结果和还在等待的查询。这些只保存在这台手机上。';

  @override
  String get clearPlacesConfirm => '清除';

  @override
  String get clearPlacesDone => '已清除记住的地点。';

  @override
  String get restaurantOffTitle => '关闭餐厅查询？';

  @override
  String get restaurantOffBody => '未完成的查询会被取消。';

  @override
  String get restaurantOffClearPlaces => '同时清除已记住的地点和保存的查询结果';

  @override
  String get restaurantOffConfirm => '关闭';

  @override
  String get restaurantConsentTitle => '查找餐厅公布的营养？';

  @override
  String get restaurantConsentWhat =>
      '当一餐看起来来自餐厅时，动筷日记可以查一下这家连锁店是否公布了该菜品的营养信息。';

  @override
  String get restaurantConsentMaps =>
      '动筷日记会在本机读取照片的拍摄位置，判断是否在美国（只查询美国的餐厅），并向 Apple 地图查询附近的餐厅。Apple 会收到该位置（与使用地图时相同）。';

  @override
  String restaurantConsentSent(String recipient) {
    return '如果附近的餐厅，或杯子、袋子、小票上印的品牌，是动筷日记认识的连锁店（例如 Chipotle），或者你自己选了一家连锁店，该连锁店的名称、食物名称和份量、国家代码 US（只查询在美国吃的餐）以及回复语言，会发送给$recipient，用于在网上查找该连锁店公布的营养信息。手机的时区不在美国时，不会进行任何查询。在附近找到的连锁店会显示你当时在它附近。照片本身、拍摄位置、城市、街道和距离都不会发送。';
  }

  @override
  String restaurantConsentSentAndroid(String recipient) {
    return '在 Android 上，动筷日记不会读取照片的拍摄位置，而是按手机的时区和地区设置判断这一餐是否在美国吃的。如果杯子、袋子或小票上印的品牌是动筷日记认识的连锁店（例如 Chipotle），或者你自己选了一家连锁店，该连锁店的名称、食物名称和份量、国家代码 US（只查询在美国吃的餐）以及回复语言，会发送给$recipient，用于在网上查找该连锁店公布的营养信息。照片本身不会为此发送。';
  }

  @override
  String get restaurantConsentBrandOnly => '「仅按品牌」不使用位置，只用照片中杯子、袋子或小票上印的品牌名。';

  @override
  String get restaurantConsentHttps => '根据照片位置找到的连锁店名称，只会通过 https 发送到你的服务器。';

  @override
  String get restaurantConsentApply =>
      '只有当连锁店官网公布了数值且匹配明确时，动筷日记才会替换 AI 的数值；否则只给出建议。任何更改都可以撤销。';

  @override
  String get restaurantConsentSuggestOnly =>
      '使用你自己的服务器时，动筷日记只会建议连锁店公布的数值；只有你采用建议时，AI 的数值才会改变，而且可以撤销。';

  @override
  String get restaurantConsentOff => '可随时在设置中关闭。';

  @override
  String get restaurantRecipientNameClaudePlan =>
      '你自己的服务器（它使用 Anthropic 的 Claude 网页搜索）';

  @override
  String get restaurantRecipientNameAnthropic => 'Anthropic（Claude 网页搜索）';

  @override
  String get restaurantRecipientNameOpenrouter =>
      'OpenRouter（再由它转交给你所选模型的厂商）及其搜索合作方 Exa';

  @override
  String get restaurantConsentUseLocation => '使用位置';

  @override
  String get restaurantConsentTurnOn => '打开';

  @override
  String get restaurantConsentBrandOnlyButton => '仅按品牌';

  @override
  String get restaurantConsentNotNow => '暂不';

  @override
  String assistChipApplied(String brand, int count) {
    return '已采用 $brand 公布的数值（$count 项）';
  }

  @override
  String assistChipSuggested(String brand, String kcal) {
    return '$brand 公布为 $kcal 千卡 — 点按查看';
  }

  @override
  String get assistUnseenLabel => '已按餐厅数值更新';

  @override
  String get assistCardApplied => '已采用公布的数值';

  @override
  String get assistCardSuggested => '建议：AI 的数值未改动';

  @override
  String assistSourceHost(String host) {
    return '来源：$host';
  }

  @override
  String assistSourceLinkLabel(String host) {
    return '来源：$host，在浏览器中打开';
  }

  @override
  String get assistSourceNotOfficial => '不是该连锁店的官网';

  @override
  String assistVia(String provider, String date) {
    return '通过 $provider · $date';
  }

  @override
  String get assistGrounded => '数值见于来源页面';

  @override
  String get assistNotGrounded => '未在来源页面确认';

  @override
  String get assistUseEstimate => '改用 AI 估算';

  @override
  String get assistWrongRestaurant => '不是这家';

  @override
  String get assistNotRestaurant => '不是餐厅的';

  @override
  String get assistCorrect => '没错';

  @override
  String get assistPickRestaurant => '选择餐厅';

  @override
  String get assistChangeSize => '换份量';

  @override
  String assistItemEstimate(String amount) {
    return 'AI 估算：$amount';
  }

  @override
  String get assistUsePublished => '采用公布数值';

  @override
  String get assistLookUp => '查询餐厅营养';

  @override
  String get assistStale => '使用餐厅数值后，这餐又被修改过。';

  @override
  String get assistSuggestionStale => '提出这条建议后，这餐又被修改过。';

  @override
  String get assistContextOnly => '未找到公布的营养信息 — 保留 AI 估算';

  @override
  String get assistContextFar => '找到了公布的数值，但与 AI 估算相差太大，没有采用 — 保留 AI 估算';

  @override
  String get assistPickerTitle => '是哪家餐厅？';

  @override
  String get assistPickerSearch => '搜索连锁店';

  @override
  String get assistPickerNoneFound => '没有找到这一餐对应的连锁店。如果它来自某家连锁店，请在这里选择。';

  @override
  String assistPickerNone(int count) {
    return '没有匹配的连锁店。这里列出了 $count 家美国连锁店；如果是其他餐厅，请保留 AI 估算，或自己输入数值。';
  }

  @override
  String get assistLookingUp => '正在查询餐厅营养…';

  @override
  String get assistLookupStillRunning => '仍在查询，过一会儿再打开这一餐看看。';

  @override
  String get assistLookupNoChain => '这餐没有找到动筷日记认识的连锁餐厅。';

  @override
  String get assistLookupOutsideUs =>
      '这一餐看起来不是在美国吃的（根据照片的拍摄位置、手机的时区或地区设置判断）。动筷日记只查询美国餐厅公布的营养信息，所以没有查询。';

  @override
  String get assistLookupRegionUnknown =>
      '动筷日记无法判断这一餐是否在美国吃的，所以没有查询。公布的营养信息只适用于美国的餐厅。';

  @override
  String get assistLookupDailyCap => '今天的餐厅查询次数已用完，明天再试。';

  @override
  String get assistLookupFailed => '查询没有完成，请稍后再试。';

  @override
  String get assistLookupUploadKey => '你的服务器没有接受上传密钥，请在设置里检查。';

  @override
  String get assistLookupSearchOff =>
      '你的 Anthropic 账户关闭了网页搜索，所以无法查询。请在 Claude 控制台里打开，然后再试。';

  @override
  String get assistLookupNoConnection => '查询时连不上网络，请检查网络后再试。';

  @override
  String get assistNotRestaurantDone => '好的，已记下：不是餐厅的。';

  @override
  String assistEstimateBack(String before, String after) {
    return '已改回 AI 估算：$before → $after 千卡';
  }

  @override
  String get assistEstimateBackSame => '已改回 AI 估算。';

  @override
  String get assistSuggestionRemoved => '已去掉这条建议，数值没有改动。';

  @override
  String assistCorrectDone(String brand) {
    return '谢谢，动筷日记会记住这里是$brand。';
  }

  @override
  String get mealCheckSaveFirst => '现在保存';

  @override
  String get assistEditFirst => '请先保存修改，再使用这些按钮。';

  @override
  String get assistWhyPortion => '从照片看，这餐像是几个人合吃的，或者没吃完 — 公布的数值是一整份。';

  @override
  String get assistWhySize => '照片看不出是哪种份量。使用这些数值前，请先核对公布的各个份量。';

  @override
  String get assistWhyCombo => '这看起来是套餐或可选搭配 — 公布的数值可能和你吃的不一样。';

  @override
  String get assistWhyClosest => '这是最接近的菜单项，不是完全一致的。';

  @override
  String get assistWhyUnits => '公布的份量可能和照片里的量不一致。';

  @override
  String get assistWhySizeChoose => '照片看不出是哪种份量，请选择你点的那一种。';

  @override
  String get assistWhyFar => '与 AI 对这份食物的估算相差很大，请确认是同一道菜、同样的份量。';

  @override
  String get assistWhyForeign => '这是该品牌其他国家的页面，份量和配方可能不同。';

  @override
  String assistWhyOld(String year) {
    return '这个页面是 $year 年的，数值可能已经变了。';
  }

  @override
  String get assistWhyOverlap => '有道菜的一部分也单独列成了一种食物，可能会被重复计算。';

  @override
  String get assistWhyDeclined => '你之前拒绝过这些数值，所以没有自动采用。';

  @override
  String assistSizes(String sizes) {
    return '公布的份量：$sizes';
  }

  @override
  String assistChipSuggestedWhole(String brand, String kcal) {
    return '$brand：整份 $kcal 千卡';
  }

  @override
  String get assistAcceptTitle => '采用公布的数值？';

  @override
  String assistAcceptTotal(String kcal) {
    return '这餐的总热量将变为 $kcal 千卡。';
  }

  @override
  String get assistLookupPickNeedsHttps => '按你选的餐厅查询需要服务器使用 https。';

  @override
  String get diagRestaurantTitle => '餐厅查询';

  @override
  String diagRestaurantToday(int count, int cap, String code) {
    return '今天 $count/$cap · 最近 $code';
  }

  @override
  String get diagRestaurantIntro => '最近 20 个决定：原因代码、千卡（之前 → 之后）、服务。不保存餐厅名称或地点。';

  @override
  String get diagRestaurantNone => '还没有餐厅查询的决定。';

  @override
  String get diagConfidenceTitle => 'AI 把握程度（14 天）';

  @override
  String get diagConfidenceIntro =>
      'AI 对每餐照片估算的把握程度。「不确定时」会查询把握低的餐厅餐，以及把握中等且印有连锁品牌的餐厅餐。';

  @override
  String diagConfidenceLine(int low, int medium, int high, int unknown) {
    return '低 $low · 中 $medium · 高 $high · 未给出 $unknown';
  }

  @override
  String assistViaSaved(String provider, String date) {
    return '通过 $provider · $date保存的结果';
  }

  @override
  String assistContextSaved(String date) {
    return '$date保存的结果。';
  }

  @override
  String get assistSearchAgain => '重新查询';

  @override
  String assistFoundSaved(String date) {
    return '找到了 $date保存的结果。要重新查询，请点「重新查询」。';
  }

  @override
  String get assistSearchAgainNoChange => '重新查询没有找到更合适的数值，保留现在的数值。';

  @override
  String get assistSearchAgainSame => '重新查询得到的数值和现在的相同。';

  @override
  String assistSearchAgainDiffers(String kcal) {
    return '重新查询得到这些食物共 $kcal 千卡。要采用，请先点「改用 AI 估算」，再重新查询。';
  }

  @override
  String get restaurantSavedAnswersHint =>
      '查到的连锁店营养信息会在这台手机上保存最长一年并再次使用，同样的食物不用再查。';

  @override
  String get settingsRowClearSavedAnswers => '清除保存的查询结果';

  @override
  String get clearAnswersTitle => '清除保存的查询结果？';

  @override
  String get clearAnswersBody =>
      '动筷日记会忘记查到的餐厅营养信息和还在等待的查询。已记录的餐食数值不变。这些结果只保存在这台手机上。';

  @override
  String get clearAnswersDone => '已清除保存的查询结果。';

  @override
  String get restaurantOffClearAnswers => '同时清除保存的查询结果';

  @override
  String usualItemLine(String name, String ai, String mine) {
    return '$name：AI $ai → 你平时的 $mine 千卡';
  }

  @override
  String usualChipMany(int count) {
    return '$count 项可用你平时的数值';
  }

  @override
  String get usualChipUse => '采用';

  @override
  String get usualChipReview => '查看';

  @override
  String usualChipUseLabel(String name) {
    return '「$name」采用你平时的数值';
  }

  @override
  String get usualCardTitle => '你平时的数值';

  @override
  String usualCardFrom(String name, String date) {
    return '来自你 $date记录的「$name」。';
  }

  @override
  String get usualUseMine => '采用我的数值';

  @override
  String get usualKeepAi => '保留 AI 估算';

  @override
  String usualUsedSnack(String before, String after) {
    return '已采用你平时的数值：$before → $after 千卡';
  }

  @override
  String get usualUndoStale => '这一餐之后有改动，所以没有撤销。';

  @override
  String get addUsual => '我常吃的';

  @override
  String get usualNowHeader => '这个时间常吃的';

  @override
  String get usualRecentHeader => '昨天和今天';

  @override
  String get usualMoreHeader => '其他';

  @override
  String usualLoggedToday(String time) {
    return '今天 $time 已记录';
  }

  @override
  String get usualScreenHint => '点一下，就按这些数值现在记一餐。不用拍照，也不用 AI。';

  @override
  String usualScreenHintDay(String day) {
    return '点一下，就按这些数值记到$day，时间沿用上次的。不用拍照，也不用 AI。';
  }

  @override
  String usualLoggedSnack(String name, String kcal) {
    return '已记录「$name」· $kcal 千卡';
  }

  @override
  String get usualLogFailed => '没能记录，请再试一次。';

  @override
  String get usualListFailed => '无法加载你常吃的食物。';

  @override
  String get usualHide => '不在列表里显示';

  @override
  String get usualHiddenSnack => '已从「我常吃的」里隐藏。';

  @override
  String usualHiddenRow(int count) {
    return '已隐藏的食物（$count）';
  }

  @override
  String get usualUnhide => '重新显示';

  @override
  String get usualEmptyTitle => '还没有常吃的食物';

  @override
  String get usualEmpty => '昨天和今天记的餐，以及最近 90 天里至少有 2 天记过的食物，会出现在这里。照常记录就好。';

  @override
  String get usualEmptyDay => '最近 90 天里至少有 2 天记过的食物会出现在这里。照常记录就好。';

  @override
  String get usualAllHidden => '你常吃的食物都已隐藏。';

  @override
  String get usualAgainTitle => '再记一次？';

  @override
  String usualAgainBody(String name, String time) {
    return '你 $time 已经记过「$name」。';
  }

  @override
  String get usualAgainConfirm => '再记一次';

  @override
  String usualItemLineMacros(String name, String ai, String mine) {
    return '$name：AI $ai → 你平时的 $mine';
  }

  @override
  String usualItemLineAmount(String line, String amount) {
    return '$line（$amount）';
  }

  @override
  String get usualUsedSnackSame => '已采用你平时的数值。';

  @override
  String get usualLoggedLabel => '已记录';

  @override
  String get backupRowICloud => 'iCloud 备份';

  @override
  String get backupRowBackUpNow => '立即备份';

  @override
  String get backupRowRestore => '从 iCloud 恢复…';

  @override
  String get backupRowTakeOver => '从这台 iPhone 备份…';

  @override
  String get backupRowCombine => '合并两份备份';

  @override
  String get backupRowBackUpAgain => '重新备份';

  @override
  String get backupRowBackUpAnyway => '仍然备份';

  @override
  String get backupRowDelete => '删除 iCloud 备份…';

  @override
  String get backupICloudFooterBefore =>
      '你的餐食、体重、身体围度、运动记录和餐食图片会复制到你自己的 iCloud，重新安装动筷日记或换新 iPhone 后都能找回。API Key 绝不会包含在内，开发者也收不到任何内容。';

  @override
  String get backupICloudFooter =>
      '你的餐食、体重、身体围度、运动记录和餐食图片会复制到 iCloud 云盘 › Chopstats，你可以在「文件」App 里查看、复制或删除。API Key 绝不会包含在内，开发者也收不到任何内容。';

  @override
  String get backupICloudFooterOff =>
      '现在没有任何内容复制到 iCloud 云盘，所以重新安装动筷日记后，或者在没有从这台 iPhone 的备份恢复或传输数据的新 iPhone 上，你的餐食都不会回来。在那之前，请先导出一个文件，之后再导入。API Key 绝不会包含在内，开发者也收不到任何内容。';

  @override
  String get backupAndroidFooter =>
      'Android 自带的备份可以把饮食记录保存在你的 Google 账户里，但不包括 API Key 和服务器上传密钥：在新手机上需要重新输入。在 Android 9 及以上版本上，这份备份会用手机的屏幕锁定（PIN 码、图案或密码）进行端到端加密；没有设置屏幕锁定时，或在 Android 8.1 及更早的版本上，饮食记录不会被备份。换手机时，请用「导出数据」→「保存到设备…」存一个文件，再在新手机上导入。导入会合并，导入两次也不会让热量翻倍。';

  @override
  String get backupStatusOff => '已关闭';

  @override
  String get backupStatusNotStarted => '尚未开始';

  @override
  String get backupStatusChecking => '正在检查 iCloud…';

  @override
  String get backupStatusNever => '尚未备份';

  @override
  String backupStatusLast(String when, String size) {
    return '上次备份：$when · $size';
  }

  @override
  String get backupStatusUploading => '已存入 iCloud 云盘，正在上传…';

  @override
  String get backupStatusQuota => '你的 iCloud 储存空间已满，备份无法上传。';

  @override
  String get backupStatusNoAccount =>
      '请在「设置」App 里登录 iCloud，并为动筷日记打开 iCloud 云盘，然后再备份。';

  @override
  String get backupStatusUnavailable => '动筷日记无法使用 iCloud 云盘。';

  @override
  String backupStatusOtherDevice(String date) {
    return 'iCloud 里的备份来自另一台 iPhone（$date），这台 iPhone 不会覆盖它。';
  }

  @override
  String get backupStatusChangedElsewhere => '备份在动筷日记之外被改动过，所以不会被覆盖。';

  @override
  String get backupStatusUnknownFile => '动筷日记读不了 iCloud 里的备份文件，所以不会动它。';

  @override
  String get backupStatusTwoCopies => '两台 iPhone 同时保存了备份。';

  @override
  String get backupStatusMissing => 'iCloud 里的备份不见了，备份已暂停。';

  @override
  String backupStatusShrink(int count) {
    return '已暂停：这会用少得多的记录替换一份有 $count 餐的备份。';
  }

  @override
  String backupStatusEmptyLog(int count) {
    return '这台 iPhone 上没有餐食记录，所以有 $count 餐的备份保持原样。';
  }

  @override
  String get backupStatusFailed => '上次备份没有完成，会再试一次。';

  @override
  String backupStatusSkippedMonths(int count) {
    return '有 $count 个月的图片在另一台 iPhone 的备份文件里，所以这台 iPhone 不会备份它们。';
  }

  @override
  String get backupNoticeTitle => 'iCloud 备份已开启';

  @override
  String get backupNoticeBody =>
      '动筷日记会把你的餐食、体重、身体围度、运动记录和餐食图片复制到你自己的 iCloud，重新安装动筷日记或换新 iPhone 后都能找回。API Key 绝不会包含在内，开发者也收不到任何内容。你可以随时在 设置 › 你的数据 里关闭。';

  @override
  String get backupNoticeKeep => '保持开启';

  @override
  String get backupNoticeOff => '关闭';

  @override
  String get backupRestoreTitle => '恢复你的饮食记录？';

  @override
  String backupRestoreBody(int meals, String date) {
    return 'iCloud 里有一份动筷日记的备份，共 $meals 餐，最后保存于 $date。';
  }

  @override
  String backupRestoreMergeNote(int meals) {
    return '这台 iPhone 上已经有 $meals 餐。恢复会把备份里的餐加进来，这里的记录都不会被删除。';
  }

  @override
  String get backupRestoreNotIncluded =>
      '目标、饮食偏好、单位、API Key 和其他设置不在备份里，需要在「设置」里重新填写。';

  @override
  String get backupRestoreTakesOver =>
      '恢复之后，这台 iPhone 会接管这份备份并保持更新；原来那台 iPhone 不再写入它。';

  @override
  String get backupRestoreAction => '恢复';

  @override
  String get backupStartFresh => '重新开始…';

  @override
  String get backupNotNow => '以后再说';

  @override
  String get backupStartFreshTitle => '删除旧备份？';

  @override
  String backupStartFreshBody(int meals) {
    return '这份有 $meals 餐的备份会从 iCloud 删除，无法撤销。';
  }

  @override
  String get backupDeleteAction => '删除备份';

  @override
  String backupRestoreDone(int meals, int pictures) {
    return '已恢复 $meals 餐和 $pictures 张图片。';
  }

  @override
  String backupRestorePartial(int months) {
    return '有些图片（$months 个月）无法从 iCloud 读取，其余的都已恢复。';
  }

  @override
  String backupRestorePicturesLater(int months) {
    return '还有 $months 个月的图片没能从 iCloud 取回，下次打开动筷日记时会再试。';
  }

  @override
  String backupRestoreRefused(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    return '备份里有 $countString 条记录读不了。';
  }

  @override
  String get backupRestoreTooNew =>
      '这个版本的动筷日记读不了那份备份里的大部分餐，备份没有改动。请先更新 App，再恢复一次。';

  @override
  String get backupRestoreFailed => '无法从 iCloud 读取备份，请稍后再试。';

  @override
  String get backupTakeOverTitle => '从这台 iPhone 备份？';

  @override
  String backupTakeOverBody(int theirs, int mine) {
    return 'iCloud 里的备份有 $theirs 餐，这台 iPhone 有 $mine 餐。';
  }

  @override
  String get backupTakeOverUnreadable => 'iCloud 里的文件不是动筷日记能读取的备份。替换会删除它的内容。';

  @override
  String get backupTakeOverMerge => '合并后备份';

  @override
  String get backupTakeOverReplace => '替换备份…';

  @override
  String get backupReplaceTitle => '替换备份？';

  @override
  String get backupReplaceBody => '备份里有而这台 iPhone 上没有的餐会丢失，无法撤销。';

  @override
  String get backupReplaceAction => '替换';

  @override
  String get backupDone => '已备份。';

  @override
  String get backupActionFailed => '没有成功，请稍后再试。';

  @override
  String get backupCombineDone => '两份备份已合并。上传完成前，请让这台 iPhone 保持联网。';

  @override
  String get backupTurnOffTitle => '关闭 iCloud 备份？';

  @override
  String get backupTurnOffKeep => '保留 iCloud 里的备份';

  @override
  String get backupTurnOffDelete => '删除备份…';

  @override
  String get backupDeleteTitle => '删除 iCloud 备份？';

  @override
  String get backupDeleteBody =>
      '这台 iPhone 的备份会从 iCloud 删除，这台 iPhone 上的餐食记录会保留。无法撤销。';

  @override
  String get backupDeleted => 'iCloud 备份已删除。';

  @override
  String get backupDeletePartial =>
      '有些备份文件暂时无法删除（iCloud 可能还在把它们下载到这台 iPhone 上）。请过一会儿再试。';

  @override
  String get importChooseFile => '选择文件…';

  @override
  String get importNoMatchingMeals => '这些图片都不属于这台手机上的餐。请先导入备份或导出文件。';

  @override
  String get importTooBig => '超过 100 MB 的文件没有导入。';

  @override
  String get importPickUnavailable => '这里无法打开文件，请改用「从剪贴板导入」粘贴文件内容。';

  @override
  String importDeletedLeftOut(int count) {
    return '你在这台手机上删除过的 $count 餐没有被恢复。';
  }

  @override
  String get bodyLoadFailed => '无法加载体重和围度记录。';

  @override
  String get bodySaveFailed => '没能保存，请再试一次。';

  @override
  String get diagStatusPass => '通过';

  @override
  String get diagStatusWarn => '警告';

  @override
  String get diagStatusFail => '未通过';

  @override
  String get leftoverLoadFailed => '无法加载今天和昨天的记录。';

  @override
  String get leftoverSaveFailed => '没能完成剩菜扣除，请再试一次。';

  @override
  String get covWindowLabel => '检查天数';

  @override
  String get bodyDeleteFailed => '没能删除，请再试一次。';

  @override
  String get errStorageFull => '手机存储空间已满。请清理一些空间，然后再试一次。';

  @override
  String get reasonStorageFull => '手机存储空间已满';

  @override
  String get startStorageFull =>
      '手机存储空间已满，动筷日记打不开饮食记录。记录还在这台手机上。请清理一些空间，然后点「重试」。';

  @override
  String get serverHttpConsentNote =>
      '这个服务器地址以 http:// 开头，动筷日记发送的内容和你的上传密钥都会以未加密的方式经过网络。';

  @override
  String get serverHttpsRequiredConsentNote =>
      '这个服务器地址不是以 https:// 开头的。在你把地址改成 https:// 之前，动筷日记不会向它发送任何内容。';

  @override
  String get serverHttpFooter =>
      '这个地址以 http:// 开头：照片、餐食文字和上传密钥都会以未加密的方式传输。服务器有了证书后，请改成 https://。';

  @override
  String get serverNeedsHttpsFooter =>
      '需要 https:// —— 地址不是以 https:// 开头时，动筷日记不会发送任何内容：不发照片、不发餐食文字，也不发上传密钥。请先为服务器配置 https，再在这里修改地址。';

  @override
  String get serverNeedsHttpsField => '需要 https://';

  @override
  String get setupLinkNeedsHttps =>
      '这个配置链接里的服务器地址不是 https://。动筷日记不会向普通的 http:// 服务器发送任何内容，所以没有进行任何设置。';

  @override
  String get errServerNeedsHttps =>
      '你的服务器地址不是以 https:// 开头的 —— 动筷日记不会向它发送任何内容。请在设置里把它改成 https:// 地址。';

  @override
  String get reasonServerNeedsHttps => '服务器地址需要 https://';

  @override
  String get diagServerNeedsHttps => '服务器地址不是以 https:// 开头的，所以不会向它发送任何内容。';

  @override
  String get diagFixServerHttps => '先为服务器配置 https，再到设置里把服务器地址改成 https://…。';

  @override
  String shareConsentDeclinedMany(int count) {
    return '$count 张分享的照片没有分析 — 没有发送任何内容。';
  }

  @override
  String get exportNotIncluded => '目标、饮食偏好、单位、API Key 和其他设置不在文件里，需要在新手机上重新填写。';

  @override
  String get exportSheetTitle => '导出数据';

  @override
  String get exportSaveToDevice => '保存到设备…';

  @override
  String get exportShare => '分享…';

  @override
  String get exportSaved => '导出文件已保存。';

  @override
  String get exportSaveBusy => '另一个文件窗口还开着。关掉它再试一次。';

  @override
  String get exportSaveFailed => '导出文件没能保存。可以改用「分享…」。';

  @override
  String get latePickPhoto => '选择时系统关闭了动筷日记。请重新选择照片。';

  @override
  String get latePickFile => '选择时系统关闭了动筷日记。请重新选择文件。';

  @override
  String get settingsHealthReminder => '动筷日记不提供医疗建议。涉及健康或饮食的决定，请咨询医疗专业人士。';

  @override
  String backupSizeNearLimit(String size) {
    return '这里的数据有 $size。Android 自带的备份对每个应用最多保存 25 MB，超过后会停止备份，也不会提示你：请用「导出数据」→「保存到设备…」留一份副本。';
  }

  @override
  String get diagBackupSizeTitle => 'Android 备份';

  @override
  String diagBackupSizeLine(String size) {
    return 'Android 自带的备份大约要保存 $size，它对每个应用最多保存 25 MB。';
  }

  @override
  String get autoScanNeedsHttps =>
      '自动记录没有运行：你的服务器地址不是以 https:// 开头的，动筷日记不会向它发送任何内容。请到「AI 服务」›「你自己的服务器」修改地址。';

  @override
  String get diagBgStopNeedsHttps => '没有运行：服务器地址不是以 https:// 开头的。';

  @override
  String get addChooseAllPhotos => '从所有照片中选择…';

  @override
  String get addPickerNote => 'Android 的照片选择器会显示你的所有照片，动筷日记只会收到你选中的那一张。';

  @override
  String addPickerNoteSeveral(int count) {
    return 'Android 的照片选择器会显示你的所有照片，动筷日记只会收到你选中的照片，一次最多 $count 张。';
  }

  @override
  String addSomePhotosUnreadable(int count) {
    return '有 $count 张照片无法读取。';
  }

  @override
  String get addPickerUnavailable => '这台手机上无法打开照片选择器。你仍然可以在相册应用里把照片分享给动筷日记。';

  @override
  String addOldPhotoLoggedToday(String taken, int days) {
    return '这张照片拍摄于 $taken，已超过 $days 天，所以这餐记在了今天。如需记到拍摄当天，请打开这餐修改日期。';
  }

  @override
  String get discardChangesTitle => '放弃更改？';

  @override
  String get discardChangesBody => '你在这里的更改尚未保存。';

  @override
  String get discardChangesKeep => '继续编辑';

  @override
  String get discardChangesDiscard => '放弃';

  @override
  String get summaryBatteryRestrictedHint => '电池使用受限 —— 每日总结无法送达。';

  @override
  String get notificationsAllowAction => '允许通知';

  @override
  String get notificationMealChannelName => '自动记录的餐食';

  @override
  String get notificationMealChannelDescription => '从相册自动记录每一餐时发送的卡片';

  @override
  String get watcherAllowAllPhotos => '允许访问所有照片';

  @override
  String coachWeekday(String weekday) {
    String _temp0 = intl.Intl.selectLogic(weekday, {
      'mon': '周一',
      'tue': '周二',
      'wed': '周三',
      'thu': '周四',
      'fri': '周五',
      'sat': '周六',
      'sun': '周日',
      'other': '',
    });
    return '$_temp0';
  }

  @override
  String coachTitleOnDay(String day, String kcal) {
    return '$day：$kcal 千卡';
  }

  @override
  String coachEmptyTitleOnDay(String day) {
    return '$day：没有记录';
  }

  @override
  String diagBgRunNotFinished(String step) {
    return '尚未完成 —— 仍在运行，或之后被停止；最后一步：$step。';
  }

  @override
  String get watcherLimitedFooterIos =>
      '动筷日记无法访问你的全部照片，新拍的照片不会被自动记录。请在系统「设置」里允许访问所有照片。';

  @override
  String get watchRetiredTitle => '「监控相册」已关闭';

  @override
  String get watchRetiredBody =>
      'Google Play 版动筷日记没有自动记录相册照片的功能，所以「监控相册」已经关闭。你的餐食和设置都还在。\n\n要记录餐食照片，请点「记录」›「从最近照片选择」，或者在相册应用里把照片分享给动筷日记。';

  @override
  String get diagChannelPlay =>
      '版本：Google Play 版。它无法访问你的相册：照片只能通过 Android 的照片选择器选择，或从其他应用分享给动筷日记。';

  @override
  String get diagChannelGithub => '版本：GitHub 版（完整功能）。';

  @override
  String get todayEmptyHintPlay =>
      '点击下方「记录」，用照片、文字或手动输入添加一餐；也可以在相册应用里把食物照片分享给动筷日记。';

  @override
  String get settingsWelcomeBodyPlay =>
      '食物照片由 AI 服务识别。动筷日记用 API Key（类似密码）连接它：在该服务的网站上获取，粘贴进来后马上就能看到 Key 是否有效。\n之后在「今天」页点「记录」用照片添加一餐，或者在相册应用里把食物照片分享给动筷日记。\n中国大陆用户请选择 DeepSeek 深度求索、Qwen 通义千问、Doubao 豆包或 GLM 智谱（GLM 默认模型免费）——Gemini、OpenAI、Claude、Grok 需要 VPN。';

  @override
  String aiStopSharingBodyPlay(String provider) {
    return '动筷日记不再把照片和餐食文字发送给 $provider。已记录的餐食仍保存在这台手机上。下次使用 AI 分析时，动筷日记会再次征求你的同意。';
  }

  @override
  String aiStopSharingBodyWithLookupsPlay(String provider) {
    return '动筷日记不再把照片、餐食文字和餐厅营养查询发送给 $provider，餐厅营养查询会关闭，未完成的查询会被取消。已记录的餐食仍保存在这台手机上。再向 $provider 发送任何内容之前，动筷日记会再次征求你的同意。';
  }

  @override
  String errServerFailedFinalPlay(String reason) {
    return '你的服务器没能分析这张照片：$reason。要重试，请在「记录」里重新选择这张照片，或再分享一次。';
  }

  @override
  String errServerRejectedPlay(String code) {
    return '你的服务器拒绝了这次请求（$code）。请把动筷日记和服务器更新到匹配的版本，然后重新记录这张照片。';
  }

  @override
  String get coachEmptyPlay => '下一餐可以用照片、文字或手动输入来记录。';

  @override
  String get settingsAiFooterPausedPlay =>
      '分析已暂停 — 已达 Gemini 当日上限（免费额度每天只能处理有限的请求）。现在添加的照片不会被分析：可以先手动记录这一餐，或等暂停结束后重新添加照片。想立即恢复：在 Google AI Studio 开通付费后运行「测试当前服务」，或在 AI 服务页更换模型、Key 或服务。';

  @override
  String get providerQuotaPausedPlay =>
      '分析已暂停 — 已达 Gemini 当日上限（免费额度每天只能处理有限的请求）。现在添加的照片不会被分析：可以先手动记录这一餐，或等暂停结束后重新添加照片。想立即恢复：在 Google AI Studio 开通付费后运行「测试当前服务」，或更换 Key 或服务。';

  @override
  String providerQuotaPausedUntilPlay(String time) {
    return '分析已暂停到 $time — 已达 Gemini 当日上限（免费额度每天只能处理有限的请求）。现在添加的照片不会被分析：可以先手动记录这一餐，或等暂停结束后重新添加照片。想立即恢复：在 Google AI Studio 开通付费后运行「测试当前服务」，或更换 Key 或服务。';
  }

  @override
  String get diagFixWaitRateLimitPlay => '等一分钟再试。期间添加的照片可能没有被分析，之后请重新添加。';

  @override
  String get diagFixPhotoTempPlay => '通常是限流或服务器繁忙 —— 一分钟后再试，没有被分析的照片请重新添加。';

  @override
  String get diagFixQuotaPlay =>
      '等暂停结束后再重新添加照片（期间照片不会被分析），或更换模型 / Key / 服务立即恢复。';

  @override
  String outcomeFailedKeptMsgPlay(String reason) {
    return '照片没能记录。$reason可以重新添加这张照片，或手动记录这一餐。';
  }

  @override
  String get watchGlassesAndroidNote =>
      '在 Android 上，「包括 Meta 眼镜拍的照片」默认关闭：这些照片无法先在手机上检查有没有食物，打开后每一张都会不经检查就发送给 AI 服务。';

  @override
  String get errServerKeyOtherHost =>
      '你的服务器上传密钥是为另一个服务器地址保存的，动筷日记只会把它发送到那里。请到「AI 服务」›「你自己的服务器」粘贴这台服务器的密钥，或把已保存的密钥用于它。';

  @override
  String get reasonServerKeyOtherHost => '上传密钥是为另一个服务器地址保存的';

  @override
  String serverKeyOtherHostField(String host) {
    return '为 $host 保存：不会发送到上面的地址。';
  }

  @override
  String serverKeyUseHere(String host) {
    return '将此密钥用于 $host';
  }

  @override
  String get serverKeyUnknownHostField =>
      '保存时没有记下服务器地址：在你把它用于某个地址之前，不会发送到任何地方。';

  @override
  String get serverKeyRemoveKept => '删除此密钥';

  @override
  String get autoScanServerKeyOtherHost =>
      '自动记录没有运行：你的服务器上传密钥是为另一个服务器地址保存的，动筷日记只会把它发送到那里。请到「AI 服务」›「你自己的服务器」修改。';

  @override
  String get diagServerKeyOtherHost => '上传密钥是为另一个服务器地址保存的，所以不会发送给这台服务器。';

  @override
  String get diagFixServerKeyOtherHost =>
      '在设置 ›「AI 服务」›「你自己的服务器」里粘贴这台服务器的上传密钥，或把已保存的密钥用于它。';

  @override
  String get mealViewAction => '查看';

  @override
  String shareSkippedPhotoType(int count, String type) {
    return '有 $count 个分享的文件被跳过：动筷日记暂时无法读取 $type 格式的照片。';
  }

  @override
  String shareSkippedVideo(int count) {
    return '有 $count 个分享的文件被跳过：动筷日记只记录照片，不记录视频。';
  }

  @override
  String shareSkippedFileType(int count) {
    return '有 $count 个分享的文件被跳过：动筷日记无法读取这类文件。';
  }

  @override
  String shareSkippedTooBig(int count) {
    return '有 $count 个分享的文件超过 25 MB，已跳过。';
  }

  @override
  String shareSkippedUnreadable(int count) {
    return '有 $count 个分享的文件无法读取，已跳过。';
  }

  @override
  String shareSkippedSomeTooBig(int count, int some) {
    return '有 $count 个分享的文件被跳过，其中 $some 个超过 25 MB。';
  }

  @override
  String shareSkippedSomeUnreadable(int count, int some) {
    return '有 $count 个分享的文件被跳过，其中 $some 个无法读取。';
  }

  @override
  String shareSkippedSomePhotoType(int count, int some, String type) {
    return '有 $count 个分享的文件被跳过，其中 $some 个是动筷日记暂时无法读取的 $type 格式照片。';
  }

  @override
  String shareSkippedSomeVideo(int count, int some) {
    return '有 $count 个分享的文件被跳过，其中 $some 个是视频：动筷日记只记录照片，不记录视频。';
  }

  @override
  String shareSkippedSomeFileType(int count, int some) {
    return '有 $count 个分享的文件被跳过，其中 $some 个是动筷日记无法读取的文件类型。';
  }

  @override
  String get mealGroupSummaryTitle => '🍽️ 已自动记录餐食';

  @override
  String get mealGroupSummaryBody => '点按查看';

  @override
  String get mealNoteHeader => '用一句话修正';

  @override
  String get mealNoteLabel => '你的说明';

  @override
  String get mealNoteHint => '哪里不一样？例如：「米饭只吃了一半」或「加一个煎蛋」';

  @override
  String mealNoteFooter(String provider) {
    return '你的说明，以及这一餐的描述、食物、数值和之前的说明，会发送给 $provider。点「保存」之前不会保存任何改动。';
  }

  @override
  String get mealNoteSend => '让 AI 修正';

  @override
  String mealNoteAsking(String provider) {
    return '正在询问 $provider…';
  }

  @override
  String get mealNoteStop => '停止';

  @override
  String get mealNoteChangedTitle => '已按你的说明修改，尚未保存';

  @override
  String mealNoteYourNote(String note) {
    return '你的说明：$note';
  }

  @override
  String mealNoteDescChange(String before, String after) {
    return '这一餐：$before → $after';
  }

  @override
  String mealNoteTotalChange(String before, String after) {
    return '总计：$before → $after 千卡';
  }

  @override
  String mealNoteMacroChange(String macro, String before, String after) {
    return '$macro：$before → $after 克';
  }

  @override
  String mealNoteItemChanged(String name, String kcalBefore, String kcalAfter) {
    return '$name：$kcalBefore → $kcalAfter 千卡';
  }

  @override
  String mealNoteItemRenamed(
    String before,
    String after,
    String kcalBefore,
    String kcalAfter,
  ) {
    return '$before → $after：$kcalBefore → $kcalAfter 千卡';
  }

  @override
  String mealNoteItemAdded(String name, String kcal) {
    return '新增$name，$kcal 千卡';
  }

  @override
  String mealNoteItemRemoved(String name, String kcal) {
    return '去掉$name，$kcal 千卡';
  }

  @override
  String mealNoteUnnamedFood(int n) {
    return '第 $n 项食物';
  }

  @override
  String mealNoteMoreChanges(int count) {
    return '还有 $count 处修改';
  }

  @override
  String mealNoteUnchangedCount(int count) {
    return '其他 $count 种食物未改';
  }

  @override
  String get mealNoteCheckThenSave => '请核对上面的数字，然后点「保存」。';

  @override
  String get mealNoteUndoLabel => '撤销按说明做的修改';

  @override
  String mealNoteUnclear(String reply) {
    return '还没有修改。AI 问：$reply';
  }

  @override
  String mealNoteNoChange(String reply) {
    return '没有修改。AI 说：$reply';
  }

  @override
  String get mealNoteNoChangeBare => 'AI 认为这一餐不需要修改。';

  @override
  String get mealNoteUnusable => '❌ AI 的回答无法使用，所以没有修改。请换个说法再试。';

  @override
  String get mealNoteEmpties => '❌ AI 的回答会让这一餐变空，所以没有修改。要删除这一餐，请用「删除这一餐」。';

  @override
  String get mealNoteUnsentTitle => '这条说明还没有用到这一餐上';

  @override
  String get mealNoteUnsentBody => '保存会保留现在显示的数字。要使用这条说明，请先点「让 AI 修正」。';

  @override
  String get mealNoteUnsentSave => '仍然保存';

  @override
  String get mealNoteSavedHeader => '这一餐的说明';

  @override
  String get aiConsentUpdateLeadMealNote =>
      '新增：在「编辑这一餐」里，你可以告诉 AI 这一餐哪里不一样。只有你点「让 AI 修正」或「重新估算」时，才会发送你的说明，连同这一餐的描述、食物、数值和之前的说明。选择「暂不」不会发送说明。';

  @override
  String editorRemoveItemNamed(String item) {
    return '移除「$item」';
  }

  @override
  String editorRemoveItemNth(int n) {
    return '移除第 $n 项食物';
  }

  @override
  String editorItemFieldNamed(String label, String field, String item) {
    String _temp0 = intl.Intl.selectLogic(field, {
      'calories': '热量',
      'protein': '蛋白质',
      'carbs': '碳水',
      'other': '脂肪',
    });
    return '$label，「$item」的$_temp0';
  }

  @override
  String editorOldNumbers(String name) {
    return '数值仍是「$name」的。';
  }

  @override
  String get editorEstimateAgain => '重新估算';

  @override
  String get editorNoNumbers => '还没有数值，会按 0 千卡计。';

  @override
  String editorAddedNote(String food) {
    return '「$food」是手动加的，还没有数值。请估算它，其他不变。';
  }

  @override
  String editorItemRemoved(String item) {
    return '已移除「$item」';
  }

  @override
  String editorItemRemovedNth(int n) {
    return '已移除第 $n 项食物';
  }

  @override
  String editorPortionTimes(String times) {
    String _temp0 = intl.Intl.selectLogic(times, {
      'half': '一半',
      'threeQuarters': '四分之三',
      'same': '原来的量',
      'oneAndHalf': '一倍半',
      'other': '两倍',
    });
    return '份量，$_temp0';
  }

  @override
  String editorRenamedNote(String before, String after) {
    return '「$before」其实是「$after」';
  }

  @override
  String editorPortionNamed(String item) {
    return '份量，「$item」';
  }

  @override
  String editorItemFieldNth(String label, String field, int n) {
    String _temp0 = intl.Intl.selectLogic(field, {
      'calories': '热量',
      'protein': '蛋白质',
      'carbs': '碳水',
      'other': '脂肪',
    });
    return '$label，第 $n 项食物的$_temp0';
  }

  @override
  String get errProfileTooLong =>
      '你的饮食偏好太长，你的服务器不接受：请在「设置 › 饮食偏好」里缩短后，再重试这张照片。';

  @override
  String autoScanPausedProfile(String time) {
    return '监控相册已暂停：你的饮食偏好太长，你的服务器不接受。照片都会保留 —— 在「设置 › 饮食偏好」里缩短后，在「记录 › 从最近照片选择」里添加一张照片即可立即恢复（$time 自动再试）。';
  }

  @override
  String autoScanPausedModel(String time) {
    return '监控相册已暂停：所选模型无法使用。照片都会保留 —— 在 AI 服务里换一个模型即可立即恢复（$time 自动再试）。';
  }

  @override
  String get serverAddressInvalidField =>
      '只填写服务器地址，例如 https://your.server，后面不要加 /api 等内容';

  @override
  String get connectUnreachable => '连不上你的服务器。请检查地址，并确认服务器正在运行。';

  @override
  String connectServerAnswered(String status) {
    return '无法使用你的服务器的回应（HTTP $status）。请确认它正在运行，并且已经更新。';
  }

  @override
  String get connectKeyRejected => '你的服务器没有接受上传密钥。请检查上方的密钥，或从服务器的设置中重新复制。';

  @override
  String get connectCliMissing => '你的服务器上没有安装 Claude 命令行工具。请先在服务器上安装，然后重试。';

  @override
  String get connectExpired => '这次登录已过期，或已被新的登录取代。请点「连接 Claude」重新开始。';

  @override
  String get connectCodeRejected => '授权码无效。请点「连接 Claude」重新登录，并粘贴完整的授权码。';

  @override
  String get connectNotAnthropic => '你的服务器发来的登录地址不属于 Anthropic，因此没有打开。';

  @override
  String get connectCertificateFailed =>
      '无法验证你的服务器的 https 证书。请检查服务器的 https 设置。';

  @override
  String connectFailedReason(String reason) {
    return '无法连接 Claude。服务器的说明：$reason';
  }

  @override
  String get diagFixServerAddress =>
      '在设置 ›「AI 服务」›「你自己的服务器」里只填写服务器地址，例如 https://your.server，然后重新测试。';

  @override
  String get diagServerKeyNotChecked => '无法检查上传密钥：没有从你的服务器得到可用的回应。';

  @override
  String usualMoreActionsNamed(String name) {
    return '「$name」的更多操作';
  }

  @override
  String usualUnhideNamed(String name) {
    return '重新显示「$name」';
  }

  @override
  String get autoScanBadServerAddress =>
      '自动记录没有运行：你的服务器地址不是有效的网址，动筷日记不会向它发送任何内容。请到「AI 服务」›「你自己的服务器」只填写服务器地址，例如 https://your.server。';

  @override
  String get diagBgStopBadAddress => '没有运行：服务器地址不是有效的网址。';

  @override
  String mealNoteRemoveNamed(String start) {
    return '删除说明「$start」';
  }

  @override
  String get assistWhyRange => '公布的是热量范围，不是单个数值，无法直接采用。你可以自己输入热量。';

  @override
  String get assistAcceptNothing => '这些公布的数值无法用于这一餐，所以没有改动。';

  @override
  String get assistWhyLeftover => '这餐已扣除剩菜 — 公布的数值是一整份，无法直接采用。';

  @override
  String get assistWhyShare => '这餐你只吃了一部分 — 公布的数值是一整份，按整餐计算时才能采用。';

  @override
  String get errServerKeyUnsendable => '设置里的上传密钥含有无法发送的字符 —— 请重新复制密钥。';

  @override
  String get reasonServerKeyUnsendable => '上传密钥含有无法发送的字符';

  @override
  String get nlCorrectionMealChanged => '❌ 处理修正期间那一餐被改动了，所以没有应用这次修正。请再发一次。';

  @override
  String get nlCorrectionMealDeleted => '❌ 处理修正期间那一餐被删除了，所以没有做任何改动。';

  @override
  String get errServerCertificate =>
      '无法验证你的服务器的 https 证书：它可能已过期，或不是手机信任的机构签发的，也可能是手机的日期不对。照片已保留，稍后会自动重试。';

  @override
  String get errServerNotHttps =>
      '你的服务器没有用 https 回应：地址可能指向了它的 http 端口，也可能是 Wi-Fi 登录页面在回应。照片已保留，稍后会自动重试。';

  @override
  String get reasonServerCertificate => '服务器的 https 证书无法验证';

  @override
  String get reasonServerNotHttps => '服务器没有用 https 回应';

  @override
  String get reasonBadServerAddress => '服务器地址不是有效的网址';

  @override
  String get diagServerCertificate => '无法验证你的服务器的 https 证书。';

  @override
  String get diagFixServerCertificate =>
      '请检查你的服务器上的 https 证书（它可能已过期，或不是手机信任的机构签发的），并确认手机的日期和时间正确。';

  @override
  String get diagServerNotHttps => '你的服务器没有用 https 回应。';

  @override
  String get diagFixServerNotHttps =>
      '在设置 ›「AI 服务」›「你自己的服务器」里确认地址指向服务器的 https 端口，而不是它的 http 端口（例如 :5000）；如果 Wi-Fi 要求登录，请先登录。然后重新测试。';

  @override
  String get outcomeLeftoverUpdated => '剩菜扣除已更新';

  @override
  String outcomeLeftoverUpdatedMsg(String summary) {
    return '剩菜扣除已更新：$summary';
  }

  @override
  String outcomeLeftoverRiseSummary(String name, String delta, String total) {
    return '$name —— 加 $delta 千卡，现约 $total 千卡';
  }

  @override
  String outcomeLeftoverSameSummary(String name, String total) {
    return '$name —— 没有变化，仍约 $total 千卡';
  }

  @override
  String leftoverResultLineRise(String pct, String was, String now) {
    return '吃了约 $pct% — 这餐从 $was 千卡改为 $now 千卡。';
  }

  @override
  String leftoverResultLineSame(String pct, String now) {
    return '吃了约 $pct% — 没有变化，这餐仍是 $now 千卡。';
  }

  @override
  String get leftoverUpdateTitle => '确认更新剩菜扣除？';

  @override
  String get leftoverUpdated => '剩菜扣除已更新。';

  @override
  String get mealCardLeftoverUpdatedTitle => '🍽️ 剩菜扣除已更新';

  @override
  String get outcomeUndoLeftoverUpdateDone => '已撤销更新，之前那一餐已恢复原样。';

  @override
  String get diagKeyUnsendable =>
      '保存的 Key 含有无法发送的字符（可能是复制时带上的不可见空格或字母），所以没有用它发送任何内容。';

  @override
  String diagFixRecopyKeyFrom(String site) {
    return '从 $site 重新复制 Key，粘贴到设置里，然后重新测试。';
  }

  @override
  String get errPhotoNotSaved => '动筷日记没能把这张照片的记录保存到手机上。';

  @override
  String get reasonPhotoNotSaved => '无法保存到手机上';

  @override
  String get mealNoteReloadFailed => '没能读取这一餐的最新内容，你的说明没有发送，请再试一次。';

  @override
  String get aiConsentRelayChinaNote =>
      '根据你所选的模型，OpenRouter 可能会把这些内容转交给在中国大陆的服务器上处理它们的公司，例如深度求索（DeepSeek）或阿里云（通义千问）。';

  @override
  String get restaurantConsentRelayChinaNote =>
      '根据你所选的模型，OpenRouter 可能会把你的查询转交给在中国大陆的服务器上处理它们的公司，例如深度求索（DeepSeek）或阿里云（通义千问）。';

  @override
  String errServerNotReady(String gap, String setting) {
    String _temp0 = intl.Intl.selectLogic(gap, {
      'off': '服务器上的 AI 分析已关闭',
      'cli': '服务器上没有 claude 命令',
      'npx': '服务器上没有 npx 命令（随 Node.js 安装）',
      'other': '服务器上没有设置 $setting',
    });
    return '你的服务器无法运行 AI：$_temp0。';
  }

  @override
  String autoScanPausedServer(String time) {
    return '监控相册已暂停：你的服务器无法运行 AI。照片都会保留 —— 在服务器上解决后，「测试当前服务」通过即可立即恢复（$time 自动再试）。';
  }

  @override
  String autoScanWaiting(String reason, String time) {
    return '监控相册正在等待（$reason）。照片都会保留，$time 自动再试。';
  }

  @override
  String get mealCheckTitle => '快速核对';

  @override
  String get mealCheckHint => '照片看不出这些，点一下就能修正数字。';

  @override
  String get mealCheckAte => '我吃了';

  @override
  String get mealCheckAteAll => '全部';

  @override
  String mealCheckShareSpoken(String share) {
    String _temp0 = intl.Intl.selectLogic(share, {
      'quarter': '四分之一',
      'third': '三分之一',
      'half': '一半',
      'threeQuarters': '四分之三',
      'other': '全部',
    });
    return '$_temp0';
  }

  @override
  String get mealCheckOil => '油和酱料';

  @override
  String get mealCheckOilNone => '没放';

  @override
  String get mealCheckOilLight => '少放';

  @override
  String get mealCheckOilNormal => '正常';

  @override
  String get mealCheckOilHeavy => '多放';

  @override
  String get mealCheckSugar => '饮料糖度';

  @override
  String get mealCheckSugarNone => '无糖';

  @override
  String get mealCheckSugarFull => '全糖';

  @override
  String mealCheckCounted(String grams, String kcal) {
    return '已算入约 $grams 克，$kcal 千卡';
  }

  @override
  String mealCheckChipOil(String grams) {
    return '核对油和酱料（约 $grams 克）';
  }

  @override
  String mealCheckChipSugar(String grams) {
    return '核对糖量（约 $grams 克）';
  }

  @override
  String get mealCheckChipShare => '合吃的？选你吃了多少';

  @override
  String mealCardAte(String share) {
    return '吃了 $share';
  }

  @override
  String foodPortionAte(String portion, String share) {
    return '$portion，吃了 $share';
  }

  @override
  String foodNamePortionAte(String food, String portion, String share) {
    return '$food（$portion，吃了 $share）';
  }

  @override
  String foodNameAte(String food, String share) {
    return '$food（吃了 $share）';
  }

  @override
  String get settingsWelcomeBodyMainland =>
      '动筷日记用通义千问识别照片。到阿里云百炼创建一个 API Key，粘贴进来（输入即保存），再点「测试当前服务」。\n之后打开「监控相册」，新的食物照片会自动记录。';

  @override
  String get apiProviderFooterMainland => 'API Key 保存在这台手机上。阿里云按用量收费，新用户有免费额度。';

  @override
  String watcherDisclosureBodyMainland(String provider, int days) {
    return '开启监控相册后，相册里之后的新照片，以及最近 $days 天内的照片（包括不是食物的照片），都会发送给 $provider，由它判断是不是食物。每张照片都是一次 AI 请求：有免费额度时先用免费额度，用完后按用量收费。你可以随时关闭。';
  }

  @override
  String get backgroundScanIosHintMainland =>
      'iPhone 不允许动筷日记在你拍照时启动。新照片会在你打开应用时，或 iOS 给它一小段后台时间时检查（时间由 iOS 决定，可能相隔几个小时）。每段后台时间大约 30 秒，最多只够检查几张照片。在多任务界面上滑关闭动筷日记后，就不会再有后台时间，直到你再次打开它。';

  @override
  String errRegionBlockedMainland(String provider) {
    return '$provider 在当前网络下不可用，请换一个网络再试。';
  }

  @override
  String autoScanPausedRegionMainland(String provider, String time) {
    return '监控相册已暂停：$provider 在当前网络下不可用。照片都会保留。换一个网络后，点「测试当前服务」或在「记录 › 从最近照片选择」里添加一张照片，就能立即恢复（$time 自动再试）。';
  }

  @override
  String get errNetworkMainland =>
      '连不上 AI 服务。请检查网络，并在 iPhone「设置 › App › 动筷日记」里打开「无线数据」。照片已保留，稍后会自动重试。';

  @override
  String get wirelessDataOffMainland =>
      '如果没有允许动筷日记联网，请在 iPhone「设置 › App › 动筷日记」里打开「无线数据」。';

  @override
  String get diagIntroMainland =>
      '逐步检查你的 AI 配置，并准确指出问题所在：配置、网络、Key、账户余额、返回格式和额度。运行测试最多会用掉三次很小的 AI 请求。';

  @override
  String get diagEditionMainland => '版本：中国大陆 App Store 版，只提供通义千问（Qwen）。';

  @override
  String get diagFixVpnRegionMainland => '换一个网络再试，例如从 Wi-Fi 换到蜂窝网络。';

  @override
  String get diagFixTopUpMainland => '到阿里云控制台充值。如果在百炼里开启了「免费额度用完即停」，请关掉它再试。';

  @override
  String get diagFixNetworkMainland =>
      '检查网络连接，并在 iPhone「设置 › App › 动筷日记」里打开「无线数据」，然后重试。';

  @override
  String get setupLinkMainland => '这个版本不支持连接自建服务器，设置没有改动。';

  @override
  String get aiModelRowMainland => 'AI 模型';

  @override
  String get filingRowMainland => 'App 备案号';

  @override
  String get firstLaunchTitleMainland => '欢迎使用动筷日记';

  @override
  String get firstLaunchBodyMainland =>
      '你的饮食记录保存在这台手机上；开启 iCloud 备份时，也会复制到你自己的 iCloud。\n\n照片和文字描述只有在你允许之后，才会发送给阿里云（通义千问），用来估算热量和营养。';

  @override
  String get firstLaunchKeptMainland => '这个版本只使用通义千问。你之前的 AI 服务设置仍保存在这台手机上。';

  @override
  String get firstLaunchButtonMainland => '开始使用';

  @override
  String get aiNumbersMainland => '热量和营养由AI生成，仅供参考';

  @override
  String get settingsRowWatchGlassesMainland => '包括智能眼镜拍的照片';

  @override
  String get captureMetaGlassesMainland => '智能眼镜';

  @override
  String covGlassesOffCountMainland(int count) {
    return '$count 张智能眼镜照片（已在 设置 › 照片 里关闭）';
  }

  @override
  String get diagGlassesIntroMainland =>
      '过去 14 天里最近 20 张智能眼镜照片，以及每张的处理结果。不显示任何位置。';

  @override
  String get diagGlassesNoneMainland => '过去 14 天里没有智能眼镜照片。';

  @override
  String lighterModelOffer(String model) {
    return 'Gemini 还有一个较简单的模型 $model，每日上限单独计算，改用它现在就能继续。它的估算可能粗略一些，会一直使用，直到你改回来。';
  }

  @override
  String get lighterModelUse => '改用简单模型';

  @override
  String lighterModelInUse(String model) {
    return '已改用 $model。想改回时，到「设置 › AI 服务 › API Key」里选择模型。';
  }

  @override
  String settingsPhotosFooterOff(String provider, int days) {
    return '自动记录新的食物照片。开启后，新照片（不论是不是食物）都会发送给 $provider；打开时还会发送最近 $days 天的照片。';
  }

  @override
  String settingsPhotosFooterOnIos(String provider) {
    return '新照片（不论是不是食物）都会发送给 $provider。打开动筷日记时会检查，平时也会不时在后台检查，时间由 iOS 决定。';
  }

  @override
  String settingsPhotosFooterOnAndroid(String provider) {
    return '新照片（不论是不是食物）都会发送给 $provider。你打开动筷日记时会检查，Android 允许时也会在后台检查。';
  }

  @override
  String settingsPhotosFooterOnOpen(String provider) {
    return '新照片（不论是不是食物）都会发送给 $provider。你打开动筷日记时会检查。';
  }

  @override
  String get settingsNearCopiesFooter => '3 分钟内拍的两张几乎相同的照片，通常只发送一张。';

  @override
  String get settingsRowCoverageHint => '查找没有记录下来的照片';

  @override
  String apiKeyGet(String provider) {
    return '获取 $provider API Key';
  }

  @override
  String apiKeyHowTo(String site, String provider) {
    return '会在浏览器中打开 $site。登录后创建一个 Key 并复制，再回到这里点「粘贴」。之后会向 $provider 检查 Key 是否有效，不会发送饮食数据。';
  }

  @override
  String get apiKeyPaste => '粘贴';

  @override
  String get apiKeyPasteNew => '粘贴新的 Key';

  @override
  String get apiKeyPasteNothing => '没有找到可以粘贴的 API Key';

  @override
  String apiKeyPasteNothingFix(String site) {
    return '请先在 $site 复制 Key，再点「粘贴」。';
  }

  @override
  String apiKeyOfOther(String provider) {
    return '这是 $provider 的 Key';
  }

  @override
  String apiKeyOfOtherNotSaved(String provider) {
    return '它不能用于 $provider，所以没有保存。';
  }

  @override
  String apiKeyNotOfThis(String provider) {
    return '这不是 $provider 的 Key';
  }

  @override
  String get apiKeyNotOfThisFix => '请先在本页的列表里选择它所属的服务，再粘贴一次。这个 Key 没有保存，也没有发送。';

  @override
  String apiKeyNotAllowed(String provider) {
    return 'Key 已保存。允许发送给 $provider 后才会检查。';
  }

  @override
  String get apiKeyCheck => '检查 Key';

  @override
  String get apiKeyRestore => '恢复原来的 Key';

  @override
  String apiKeySwitchTo(String provider) {
    return '改用 $provider';
  }

  @override
  String get apiKeyChecking => '正在检查 Key…';

  @override
  String get apiKeyWorks => 'Key 有效';

  @override
  String get apiKeyWorksNext => '现在可以用照片或文字描述来记录了。';

  @override
  String apiKeyRefused(String provider) {
    return '$provider 不接受这个 Key';
  }

  @override
  String get apiKeyRefusedFix => '请重新完整复制 Key，或者新建一个，再粘贴进来。';

  @override
  String get apiKeySavedNotChecked => 'Key 已保存，但没能检查是否有效。';

  @override
  String apiKeyServiceDown(String provider) {
    return '已经连上 $provider，但它现在出了问题或太忙，与你的网络无关。请过几分钟再试。';
  }

  @override
  String get apiKeyPickModel => '请在下面换一个模型。';

  @override
  String get apiKeyModelNotActivated => 'Key 有效，但这个模型还没有开通。';

  @override
  String get apiKeyActivateDoubao => '请到火山引擎控制台的「开通管理」里开通它，再点「重试」。';

  @override
  String get apiKeyFooterQwenMainland =>
      '从 bailian.console.aliyun.com（阿里云百炼 → API-KEY）获取。新账户每个模型约有 100 万免费 tokens。安全存储在本机。';

  @override
  String get summaryOffFooter => '每天发一条通知，总结当天吃了多少。';

  @override
  String diagBgRunLoggedCount(int count) {
    return '已记录 $count 张照片';
  }

  @override
  String diagBgRunLaterCount(int count) {
    return '$count 张留到下次扫描';
  }

  @override
  String diagBgRunNoneLogged(int count) {
    return '检查了 $count 张照片，没有新记录';
  }

  @override
  String get diagBgRunNoNewPhotos => '没有新照片';

  @override
  String get diagBgRunsIntroShort => 'App 关闭时，最近几次扫描做了什么，最新的在前。';

  @override
  String outcomeQuotaPausedLighterMsg(
    String model,
    String time,
    String lighter,
  ) {
    return '$model 今天的额度已用完（$time 恢复），这张照片没有发送。较简单的模型 $lighter 额度单独计算：改用它就能马上分析，也可以手动记录这一餐。它的估算可能粗略一些，会一直使用，直到你改回来。';
  }

  @override
  String get describeOnToday => '会记在今天。';

  @override
  String get describeDayLabel => '这一餐记在';

  @override
  String get describeDayLabelMeals => '这几餐分别记在';

  @override
  String get describeNow => '现在';

  @override
  String describeYesterday(String date) {
    return '昨天 $date';
  }

  @override
  String describeDayTime(String day, String time) {
    return '$day $time';
  }

  @override
  String get errModelNotFree =>
      'Google 没有为这个模型提供免费额度。请在设置里换一个模型，或在 Google AI Studio 开通付费。';

  @override
  String describedQuotaPausedLighter(String time, String model) {
    return 'Gemini 今天的额度已用完，暂停到$time。较简单的模型 $model 额度单独计算，改用它现在就能继续。它的估算可能粗略一些，会一直使用，直到你改回来。';
  }

  @override
  String get editorTimeTitle => '时间';

  @override
  String get restaurantRowPaused => '已暂停';

  @override
  String get restaurantRowUnavailable => '暂不可用';

  @override
  String get backupICloudFooterQuota =>
      '你的餐食现在传不到 iCloud，所以重新安装动筷日记后，或者在没有从这台 iPhone 的备份恢复或传输数据的新 iPhone 上，可能找不回来。请清出一些 iCloud 储存空间，或者在那之前先导出一个文件，之后再导入。API Key 绝不会包含在内，开发者也收不到任何内容。';

  @override
  String get backupDoneUploading => '已存入 iCloud 云盘。上传完成前，请让这台 iPhone 保持联网。';
}
