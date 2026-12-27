# Chopstats · 动筷日记 — Support

[中文](#中文)

Chopstats is an iPhone app (iOS 15 or later) that turns your food photos
into calorie and macro estimates using the AI service you choose, with
your own API key. There is no account, and no server of ours in between:
your meal log stays on your phone (and, with iCloud Backup, in your own
iCloud Drive). Privacy details are in the [privacy policy](PRIVACY.md).

## What it does

- **Log a meal** from a photo (Today › **+ Log** › *From recent photos*,
  or share photos into Chopstats from Photos or Safari, up to 10 at
  once), by describing it (*Describe a meal*: the page closes at once, and
  the meal appears in your list by itself when it is estimated), or by
  typing the numbers yourself. While the app may see all your photos, the
  Log sheet itself shows the ones you just took; a tap logs one. Touch and
  hold the app icon to log a photo, describe a meal or open *My usual
  foods*.
- **Say when it was**: in *Describe a meal*, write "last night", "on
  Monday" or "Christmas Eve", and the page offers that day before you
  send. Describe a whole day at once, and each meal gets a time of its
  own.
- **Quick check**: after you pick a photo, a card asks how much of the
  meal you ate. If your AI counted at least 8 g of added oil, the card
  also asks how much oil and sauce went in; with at least 10 g of sugar
  added to a drink, it asks how sweet the drink was. A tap changes the
  numbers on your phone, and nothing is sent. **Edit meal** has the same
  card for a meal logged from a photo.
- **Watch Camera Roll** (Settings, optional): new food photos are logged
  for you. Every new photo, including ones that are not food, is sent to
  your AI provider so it can tell whether it is a meal. When two photos
  taken within 3 minutes of each other look the same, normally only one
  is sent, so the meal is logged once.
- **Fix anything**: open a meal to edit its items and numbers. In
  **Edit meal**, open a food and change its **Portion**, and its calories,
  protein, carbs and fat follow. Change the calories and the protein,
  carbs and fat follow in proportion; change the protein, carbs or fat and
  the calories move with it (4 kcal for each gram of protein or carbs, 9
  for each gram of fat). After you rename a food, **Estimate again** under
  it asks your AI for its numbers. Or, under **Correct with a note**, tell
  your AI what was different (such as "only half the rice") and tap
  **Correct with AI**; the answer fills in the numbers, and nothing is
  saved until you tap **Save**. Right after a photo, the button **Correct
  with a note** takes you there. *Fix or delete a meal* lists your newest
  meals: tap one to open it, or type something like "the noodles were
  roast duck rice".
- **Leftovers**: tap how much of a meal you ate, with no photo and no AI,
  or pick a photo of what is left; the meal shrinks to what you ate.
- **History**: the last 7, 30 or 90 days, or everything you logged. Touch
  the chart to read a day; the calendar opens any day. The search finds a
  meal by its name, by a food in it, or by its restaurant or brand, and
  lists the meals with the word itself first. To add a meal to a past
  day, open that day and tap **+**. You can share a past day as a picture,
  as you can today.
- Today, weight and body measurements, and an optional daily summary
  notification. An activity you type in *Fix or delete a meal* stands on
  Today, where you can delete it.

Calories and nutrients are AI estimates and can be wrong. Chopstats is not
a medical device and does not give medical or nutrition advice.

## Getting started: bring your own key

1. Open **Settings › AI Provider › API Key** and pick a provider.
2. Tap **Get your Gemini key** (the button names the provider you
   picked). The page where you make a key opens in your browser: create a
   key and copy it.
3. Come back and tap **Paste**. The first time anything is sent to a
   provider, Chopstats asks for your permission; tap **Allow**. The page
   says at once whether the key works. The key is saved for you; it is
   kept in the iOS Keychain on this phone.

Where each provider's key comes from:

- **Google Gemini**: create a key at aistudio.google.com/apikey (Google AI
  Studio); Gemini has a free tier. In the European Economic Area, the UK
  and Switzerland, Google requires billing to be on.
- **OpenAI**: create a key at platform.openai.com/api-keys; usage is billed
  to your OpenAI account.
- **Anthropic (Claude)**: create a key at platform.claude.com under API
  keys; usage is billed to your account.
- **xAI (Grok)**: create a key at console.x.ai under API keys; usage is
  billed to your account.
- **OpenRouter**: create a key at openrouter.ai/keys; one key reaches
  models from many companies, and a few models are free.
- **DeepSeek**: create a key at platform.deepseek.com under API keys; pay
  as you go.
- **Alibaba Cloud Qwen**: create a key at bailian.console.aliyun.com
  (Model Studio › API-KEY); after real-name verification a new account
  gets free tokens for 90 days.
- **ByteDance Doubao**: create a key at ark.volcengine.com, then
  activate the models you want to use there.
- **Zhipu GLM**: create a key at bigmodel.cn (the account needs
  real-name verification); the default flash model is free.

**Your own server** (Settings › AI Provider › Your own server) is for
people who run the open-source server from the app's GitHub repository
(<https://github.com/AkiyamaKunka/Chopstats>) with an AI plan signed in on it: enter the server's address and upload key there.
The app says so when the server's Claude plan has ended or the model you
chose does not exist.

## Troubleshooting

- **Something does not work.** Settings › AI Provider › **Test This
  Provider** checks the setup step by step and names what is broken: the
  configuration, the network, the key, the account's credit, the reply
  format or the quota.
- **Nothing was sent.** If you tapped *Not now* in the permission dialog,
  nothing goes to that provider; the next photo or request asks again.
- **"Not available from your current network region".** The provider does
  not serve the region your connection comes from. Choose another
  provider.
- **Qwen stopped working in October 2026.** On October 10, 2026 Alibaba
  switched off *qwen3-vl-flash*, the model Chopstats 1.9.0 and earlier use
  unless you chose another. Update Chopstats: from 1.10.0 on, the app
  changes the model for you. An older version may say that the API key was
  rejected, although the key is fine; there, in Settings › AI Provider ›
  API Key, under **Model**, choose *Custom — type a model name…* and enter
  `qwen3.8-flash`. Once Qwen works again, Watch Camera Roll checks only
  the last 2 days by itself, today and yesterday, or as many as you set
  under Settings › Photos › **Check Earlier Photos**. For older photos it
  missed, open Settings › **Photo Coverage**, choose up to 30 days and tap
  **Run check**: it lists them, and you can log them there.
- **"Out of credit or at a spending limit", or a daily limit.** Add credit
  or raise the limit in the provider's console, or wait for a free tier's
  daily limit to reset. Photos are kept and can be analyzed again. When
  Gemini's daily limit is reached, **Use simpler model** goes on at once:
  that Gemini model has a daily limit of its own, and its estimates can be
  rougher.
- **Watch Camera Roll misses photos.** It needs full photo access (iOS
  Settings › Privacy & Security › Photos › Chopstats › *Full Access*)
  and Background App Refresh (iOS Settings › General › Background App
  Refresh). iOS decides when background scans run, and each one checks
  the photos you just took first; opening Chopstats catches up, and
  Today shows the photos it is checking. When Watch Camera Roll is
  paused or cannot see all your photos, Today says so, with a button to
  the fix. When Settings › Photos › **Background Scan** reads *Not
  scheduled*, iOS has no background scan scheduled for Chopstats: the
  app asks again each time you open or leave it, and until then new
  photos are logged when you open it. A tap on that row opens *Recent
  background scans*, which says why a scan left photos for later, or iOS
  Settings when a setting there stops the scans. Photos that a network
  or service problem left unchecked are counted on Today, with
  **Retry**. From 1.10.0 on, photos missed during a pause or without a
  network are checked later, up to 30 days back; if more than 20 wait,
  the older ones are left to you, and Today says so. Settings › **Photo
  Coverage** shows which meal each logged photo became and lets you pick
  the others to log, retry or enter by hand.
- **A photo you picked could not be sent.** It waits on Today, with the
  reason and **Retry**, for up to a day.
- **Two photos became one meal.** With Watch Camera Roll on, a photo that
  looks the same as one taken within 3 minutes of it is normally not
  sent. Open that meal: **Edit meal** shows *+1 similar photo, not
  counted*, and **Log as a separate meal** logs it too, for a real second
  serving. Settings › Photos › **Skip Near-Copy Photos** turns this off.
  Photos you pick or share are never held back as near-copies.
- **A new photo is "already logged".** A photo you shared and the same
  photo in your library count as one meal. If the app took two photos for
  one, pick the photo in the app, and tap **Log as a separate meal** when
  it says *Already logged*.
- **A meal you described is not in your list.** It may be on the day
  your words named: look in **History**. Until it is estimated, a row
  above your meals shows it as *Estimating…*. When that does not work
  out, the row says why: tap **Retry**, or **Edit text** to say it
  another way. Chopstats keeps your words until the meal is logged, or
  until you remove them with the × on the row. If the phone closed
  Chopstats in between, open it again and the estimate goes on.
- **A number looks wrong.** Open the meal, answer **Quick check** if it
  is there, and change a food's **Portion** or any number, or use *Fix or
  delete a meal*.

## Your data: export, delete, stop sharing

- **Export**: Settings › Your Data › **Export Data…** saves your meals and
  their pictures, weight, body measurements, workouts and activities,
  fitness profile and the list of processed photos to a file you can share
  or keep (API keys are not included).
  **Import Data…** restores it: tap **Choose File…** and pick the file (a
  full export with its pictures is too big for the clipboard), paste a
  small export's text, or tap **Import from clipboard**. Meals already
  here are kept, and pictures are added to meals that have none. A meal
  you never changed on this phone takes the numbers you corrected in the
  file, or in the backup when you restore one.
- **iCloud Backup** (Settings › Your Data): on by default, after a notice;
  nothing is uploaded before you answer it. It copies everything an export
  holds, the meal pictures included, to a *Chopstats* folder in your own
  iCloud Drive, and after a reinstall, or on a new iPhone with the same
  Apple Account, Chopstats offers to restore the backup. API keys are
  never included, and the developer receives nothing. Turning the
  **iCloud Backup** switch off asks whether to **Keep the Backup in
  iCloud** or **Delete It…**.
- **Delete a meal**: swipe it to the left, or open it and tap the delete
  button; Chopstats asks first. Deleting a meal also deletes the notes
  you sent about it. To remove one note, tap the × next to it in **Edit
  meal** (VoiceOver names the button by the note's first words, as in
  *Remove note: the pork was lean*), then **Save**.
- **Delete everything**: uninstall Chopstats; that removes your meal log,
  settings and the rest of the app's data from the phone. Your iCloud or
  computer backups and exported files may still hold a copy. The copy
  iCloud Backup keeps in your iCloud Drive stays too. Uninstalling does
  not delete it: delete it in Settings › Your Data (turning **iCloud
  Backup** off offers **Delete It…**; with the switch already off, tap
  **Delete iCloud Backup…**), or in the Files app under iCloud Drive ›
  Chopstats. iOS can keep API keys in the Keychain after an app is
  deleted, so to remove them too, first clear each key you entered in
  Settings › AI Provider (and the **Server upload key** under *Your own
  server*; when that page says a key was *Saved without its server
  address*, its field is empty, so tap **Remove this key** under it
  instead).
- **Stop sharing with a provider**: Settings › **Stop Sharing with …**
  stops all sending to it and turns off Watch Camera Roll (and restaurant
  lookups that go to it). What was already sent is handled under that
  provider's own privacy policy.

## Contact

- **Questions and bug reports**: open an issue at
  <https://github.com/AkiyamaKunka/Chopstats/issues>. Please include the
  version shown at the bottom of Settings. Issues are public, so never post
  an API key, your photos or personal data there.
- **Email**: <junjia.wang.me@gmail.com> for anything you would rather not
  post publicly.

## 中文

动筷日记（1.11.0 及更早版本叫「筷拍」）是一款 iPhone 应用（iOS 15 或更高版本），用你自己选择的 AI 服务和你自己的 API Key，从食物照片估算热量和营养。没有账户，中间也没有我们的服务器。隐私说明见[隐私政策](PRIVACY.md#中文)。

- **设置 API Key**：打开「设置 › AI 服务 › API Key」，点「获取 Gemini API Key」打开创建 Key 的网页，复制后回到应用点「粘贴」，再点「允许」，马上就能看到 Key 是否有效。
- **出了问题**：打开「设置 › AI 服务」，点「测试当前服务」。它会逐项检查，指出具体哪里有问题、该怎么解决。
- **照片没有自动记录**：打开「设置 › 照片覆盖检查」，看最近的照片成了哪一餐，没有记录上的可以挑选出来记录、重试，或者手动记录。「监控相册」暂停了，或者无法访问全部照片时，「今天」会说明，并有按钮带你去解决。想知道后台扫描为什么没有记录，点「设置 › 照片 › 后台扫描」，可以看到最近几次扫描的情况。
- **你选的照片没能发送**：它会留在「今天」上，写明原因，可以点「重试」，最多保留一天。
- **Gemini 当天的额度用完了**：想马上继续，点「改用简单模型」：那个 Gemini 模型的每日上限单独计算，估算可能粗略一些。
- **用文字描述的一餐没有出现在列表里**：它可能记在了你写的那一天，可以到「历史」里看看。估算完成之前，餐食列表上方会有一行显示「估算中…」。没能估算出来时，那一行会说明原因：点「重试」再试一次，或点「修改文字」换个说法。你输入的文字会一直保留，直到这一餐记录完成，或者你点那一行的 × 把它移除。如果手机在中途关闭了应用，再次打开后会继续估算。
- **Qwen 通义千问从 2026 年 10 月起用不了**：阿里云在 10 月 10 日下线了 `qwen3-vl-flash`，1.9.0 和更早的版本默认用的就是这个模型。更新到 1.10.0 或更高版本，应用会自动换成可用的模型。更新后，「监控相册」默认只会自动补扫最近 2 天（今天和昨天）的照片，天数可以在「设置 › 照片 › 检查之前的照片」里改。更早漏掉的，打开「设置 › 照片覆盖检查」，把天数调大（最多 30 天），点「开始检查」，就能看到是哪些照片，并在那里补记。
- **还没解决**：请到 <https://github.com/AkiyamaKunka/Chopstats/issues> 提交 issue，并写上「设置」页底部的版本号。issue 是公开的，不要贴出 API Key、照片或个人信息；不想公开的内容，请发邮件到 <junjia.wang.me@gmail.com>。
