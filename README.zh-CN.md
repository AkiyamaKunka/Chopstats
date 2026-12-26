<!--
Maintainer notes. Nothing in this comment is shown on GitHub.

This is the Simplified Chinese README. It follows README.md section by section,
with the same facts, links and caveats. Change both files in the same commit.
The release-tied lines and the slide notes at the top of README.md apply here
too.

Rules for this file:
1. Screen, button and setting names are copied from app/lib/l10n/app_zh.arb and
   sit inside 「」. iOS's own setting names, such as 「后台App刷新」, are copied
   as iOS writes them. In prose the app is 动筷日记; the old name 筷拍 stands
   once, in the line on former names at the end.
2. Bold next to Chinese punctuation breaks on GitHub. A closing ** that comes
   right after 。 or 」 must be followed by punctuation, a space or the end of
   the line. An opening ** right before 「 must start the line or follow a
   space. So a bold label ends before its colon ("**标签**：正文"), and a
   control name in the middle of a sentence gets 「」 and no bold.
3. The slides are in docs/readme/zh/slides/ and show version 1.8.0 in Chinese,
   with Chinese demo data (the yogurt bowl's meal card and its Edit meal
   screen; 1.12.0 looks different, and the caption says so, as README.md's
   does). Each slide's alt text and caption describe the Chinese slide, so
   they are not word-for-word translations of README.md.
4. docs/PRIVACY.md has a Chinese half, linked here as docs/PRIVACY.md#中文.
   The other linked documents are in English only, and the text says so
   with （英文） after the link, or once at the top of 写给开发者.
5. One caveat is repeated on purpose. Step 1 of 开始使用 says again that the
   app is not on the mainland China App Store. Everything else has a
   counterpart in README.md, and nothing here goes beyond it.
6. Word map: "AI service" is AI 服务, "provider" is 服务商, "meal" is 一餐 or
   餐食, "portion" is 分量, "estimate" is 估算, "calories" is 热量.
7. Everything below this comment sits inside <div lang="zh-Hans"> so screen
   readers read it with a Chinese voice (GitHub's page is lang="en"). Keep the
   opening and closing div lines and the blank lines next to them. The
   > [!NOTE] alert sits between two divs: GitHub draws alerts only at the top
   level, never inside an HTML block.
-->

<div lang="zh-Hans">

<p align="center"><a href="README.md" lang="en" hreflang="en">English</a> · <b>简体中文</b></p>

<div align="center">

# Chopstats · 动筷日记

**让食物照片变成你的热量记录。**

免费、开源的 iPhone 热量记录应用，用你自己选的 AI。

<a href="https://apps.apple.com/app/id6828989410"><img src="https://toolbox.marketingtools.apple.com/api/v2/badges/download-on-the-app-store/black/zh-cn" width="180" alt="在 App Store 下载"></a>

</div>

<p align="center">
  <img src="docs/readme/zh/slides/01-hero.jpg" width="100%" alt="动筷日记 Chopstats：让食物照片变成你的热量记录。一张酸奶碗的照片，旁边是「今天」页面，放大的餐食卡片是一个估算示例，列出热量、蛋白质、碳水、脂肪和每样食物的分量。">
</p>

<div align="center">

免费 · 无 App 内购买 · iPhone，iOS&nbsp;15 或更高版本

需要准备一个你所选 AI 服务的 Key。默认选中的 Google Gemini 有免费额度。

[开始使用](#开始使用) · [费用](#费用) · [隐私](#隐私) · [Android](#android)

<sub>截图来自 1.8 版本，内容为演示数据；1.12 版的样子有所不同。食物照片来自 Unsplash，致谢见页尾。</sub>

</div>

<br>

<p align="center">
  <img src="docs/readme/zh/slides/02-how.jpg" width="100%" alt="拍照，估算，核对。第一步「拍照」：照常拍照，在应用里选一张，或者从「照片」分享进来（一叠餐食照片，最上面是酸奶碗）。第二步「估算」：AI 识别每样食物，写明假设的分量，估算热量、蛋白质、碳水和脂肪（「今天」页面，酸奶碗的卡片被高亮）。第三步「核对」：看着不对的，直接改（「编辑这一餐」页面）。">
</p>

<div align="center">

### 使用方法

照常拍下每一餐，然后在动筷日记里选一张，或者从「照片」分享进来。你的 AI 会识别每样食物，写明假设的分量，估算热量、蛋白质、碳水和脂肪，再由你核对。

<sub>动筷日记没有内置相机，照片来自「相机」。第一次发送前，应用会先征求你的同意。填写「饮食偏好」（例如“素食”），AI 分析每张照片时都会参考。</sub>

</div>

<br>

<p align="center">
  <img src="docs/readme/zh/slides/03-control.jpg" width="100%" alt="分量写明白，数字随你改。每样食物都写明 AI 假设的分量，估错了一眼就能看出来。改数字：热量、蛋白质、碳水、脂肪都能改；或者打一句话，让 AI 帮你改；没吃完？拍下剩菜，扣掉没吃的部分。「编辑这一餐」页面，其中一行被放大：原味希腊酸奶（约200克），146 千卡、蛋白质 20 克、碳水 8 克、脂肪 4 克，每个数字都可以改。旁边是一句打字修改：「酸奶其实是脱脂的」。">
</p>

<div align="center">

### 数字由你掌握

每样食物都写明 AI 假设的分量，例如“原味希腊酸奶（约200克）”，估错了一眼就能看出来。分量和每个数字都可以改，也可以直接打一句修改，例如「酸奶其实是脱脂的」。

<sub>没吃完？在「今天 › 记录 › 扣除剩菜」里点你吃了多少，或者选一张剩菜的照片，这一餐就会减为你实际吃掉的量。应用要求 AI 先读营养成分表或印出来的重量，再凭目测估算。估算可能有误，这款应用的准确度没有人测量过。</sub>

</div>

<br>

<p align="center">
  <img src="docs/readme/zh/slides/10-privacy.jpg" width="100%" alt="饮食记录，开发者看不到。无需账户，没有广告，不做追踪。你记录的照片和文字会发给你选的 AI，记录的备份存进你自己的 iCloud 云盘。示意图：你的 iPhone 上有你的饮食记录、体重和围度、设置，以及存在 iOS 钥匙串里的 API Key。一条箭头标着“你记录的照片或文字，以及必要的上下文”，指向你选的 AI 服务商或者你自己的服务器，以它的条款为准。另一条箭头标着“「iCloud 备份」复制你的记录，不含 API Key”，指向你自己的 iCloud 云盘：默认开启，会先显示一条说明。一条虚线标着“什么都不发”，指向虚线框：动筷日记服务器：没有，没有统计分析，没有广告。上方是「设置」里的「AI 服务」（Gemini）和「停止发送给 Gemini」，标注“随时可以停下”。「餐厅营养」打开后另有接收方，详见隐私政策。">
</p>

<div align="center">

### 无需账户，没有广告，不做追踪

你的餐食、体重和设置保存在你的手机上，开发者收不到你的任何数据。你记录的照片和文字，会发送给你选的 AI 服务商，或者你自己的服务器；「iCloud 备份」会把你的记录复制到你自己的 iCloud 云盘。

<sub>第一次发送前，应用会先征求同意；「停止发送给 …」随时可以停下。「监控相册」开启期间会发送每一张新照片，「餐厅营养」打开后另有接收方。「iCloud 备份」默认开启，会先显示一条说明，也可以关闭。详见[隐私](#隐私)。</sub>

</div>

<br>

## 还能做什么

- **记得更快**：长按 App 图标，可以直接选照片记录、用文字描述一餐，或打开「我常吃的」。允许应用访问所有照片时，「今天 › 记录」里会直接列出刚拍的照片，点一下就会记录。
- **「快速核对」**：有些东西照片上看不出来。选一张照片记录后，这一餐会自动打开，里面有一张卡片问你吃了多少。如果 AI 估算菜里放了 8 克以上的油，还会问油和酱料放了多少；如果饮料里加了 10 克以上的糖，还会问饮料有多甜。点一下，数字就在手机上改好，不发送任何内容。用照片记录的餐，「编辑这一餐」里也有这张卡片；「今天」上每次只提示一餐。
- **改份量，数字跟着变**：在「编辑这一餐」里展开一种食物，改它的「份量」，例如从 140 克改成 200 克，或者点 ×½ 减半，它的热量、蛋白质、碳水和脂肪都会跟着变。改热量，蛋白质、碳水和脂肪会按比例一起变；改蛋白质、碳水或脂肪，热量也会跟着变，每克蛋白质或碳水 4 千卡，每克脂肪 9 千卡。
- **「历史」能看全部记录**：可以看最近 7 天、30 天、90 天或全部，时间较长时按周或按月汇总，点开能看到每一天。点一下图表，可以看那一天的数值；用日历可以打开任意一天。想找某一餐，输入餐名、里面的某样食物，或者餐厅、品牌的名称，就能搜到；搜英文单词时，含有这个词的餐排在前面。打开过去的某一天，点 + 就能给那天补记一餐。
- **「iCloud 备份」**（默认开启，会先显示一条说明）：导出文件里的全部内容（包括餐食图片）会复制到你自己 iCloud 云盘里的「Chopstats」文件夹，重新安装应用后，或在登录同一 iCloud 账户的新 iPhone 上，都能找回。你回答那条说明之前，不会上传任何内容。API Key 绝不会包含在内，开发者也收不到任何内容。可以在「设置 › 你的数据」里关闭。
- **用一句话修正一餐**：在「编辑这一餐」里告诉 AI 哪里不一样，例如「米饭只吃了一半」或「加一个煎蛋」，再点「让 AI 修正」。刚用照片记录完一餐时，点「用一句话修正」就能直接到这里。AI 的回答会填进食物和数值，点「保存」之前不会保存任何改动。你的说明会连同这一餐的描述、食物、数值和之前的说明一起发送，不包括照片，并会和这一餐一起保留。
- **「我常吃的」**：最近 90 天里至少有 2 天记过的餐，以及昨天和今天记的餐，会出现在「今天 › 记录 › 我常吃的」里。点开「记录」，还会直接列出你在这个时间常吃的，最多两样。点一下就再记一次：不用拍照，不用 AI，不发送任何内容。如果你自己设过某种食物的数值，之后再拍到它时，动筷日记可能会以「你平时的数值」建议改用；你点「采用我的数值」之前不会改动。
- **「餐厅营养」**（默认关闭）：在美国连锁餐厅吃饭时拍下的餐，你的 AI 可以查找该连锁店公布的营养信息，用它代替自己的估算。这一餐会注明来源，你可以撤销、换份量，也可以点「不是这家」。没有找到餐厅时，可以自己选。只查在美国吃的餐，内置 403 家连锁店名单。需要 Anthropic 或 OpenRouter 的 Key，或者使用 Claude 套餐的你自己的服务器；Gemini 暂不支持。只有连锁店官网公布了数值且匹配明确时，才会替换 AI 的数值；否则只给出建议，使用你自己的服务器时也一律只给建议。公布的份量可能和你吃的量不一致。
- **「监控相册」**（默认关闭）：开启后，新的食物照片会自动记录，不用打开应用。开启期间，每一张新照片，不管是不是食物，都会发送给你的 AI，由它判断是不是一餐。3 分钟内拍下的两张几乎相同的照片，通常只发送其中一张，这一餐只记一次；可以在「设置 › 照片」里关闭「跳过几乎相同的照片」。后台扫描由 iOS 决定何时运行，新照片不一定马上记录；打开应用时会补扫，「今天」上会有一行显示正在检查几张照片。需要访问所有照片的权限，并打开「后台App刷新」。打开开关时还会发送最近的照片，往回看多少天由「检查之前的照片」决定（默认 2 天）。
- **Meta 眼镜拍的照片**：打开「监控相册」后，Meta AI 应用从眼镜存进相册的照片，会先在 iPhone 上检查有没有食物。有食物的发送给你的 AI 并记录，没有食物的不发送。动筷日记不连接眼镜。检查也可能判断错；如果检查无法运行，照片会像普通照片一样发送。可以在「设置 › 照片」里关闭「包括 Meta 眼镜拍的照片」；你自己选择或分享进来的照片仍会发送。
- **不拍照也能记**：用文字描述一餐，例如“一碗牛肉面加一个鸡蛋”，你的 AI 读得懂的语言都可以。写上「昨晚」「周一」或「元旦」，页面会先给出那一天，由你确认再发送；一次写下一整天吃的，每一餐都会有自己的时间。不用等估算结果：提交后页面马上关闭，估算好以后，这一餐会自动出现在列表里。你输入的文字和今天的日期会发送给你的 AI。也可以自己输入数字：不用 AI，不需要 Key，离线也能用。
- **今天和趋势**：「今天」把吃了多少和你平时一天的热量放在一起对照，平时的热量由此前 7 天的记录算出。「身体」在体重图上画出 7 天平均线（最近 7 天里至少称过三次），并写明 7 天、30 天、90 天或全部时间里体重变了多少；腰围、胸围和臀围各有一页。
- **简体中文和英文**：每个页面都有简体中文和英文。可以在「设置 › 语言」里选择，或者选「跟随系统」。未在中国大陆区 App Store 上架。
- **用你自己的 AI Key**：支持 Google Gemini（默认，有免费额度）、OpenAI、Anthropic、xAI、OpenRouter、DeepSeek 深度求索、Qwen 通义千问、Doubao 豆包和 GLM 智谱，也可以用你自己的服务器。应用本身免费，没有订阅，详见[费用](#费用)。

<div align="center">

**[在 App Store 下载](https://apps.apple.com/app/id6828989410)** · [从源码构建](#从源码构建) · [Android APK](#android)

<sub>iPhone，iOS 15 或更高版本 · MIT 许可 · Android：GitHub Releases 上有适用于 arm64 手机的签名 APK，未上架 Google Play</sub>

</div>

<br>

<details>
<summary><b>更多功能</b></summary>

这里列出的功能，App Store 版本里都有。

**记录**

- **饮品**：应用要求 AI 把咖啡、茶、果汁、汽水、奶茶、奶昔和啤酒记下来，白水不记。
- **订单、小票和营养成分表**：应用还要求 AI 读取外卖订单确认页、小票或营养成分表上的文字，据此记录一餐。效果如何，取决于你选的 AI。
- **饮食偏好**：写一句话，例如“素食”或“家常菜，少油”，AI 分析每张照片时都会参考。
- **剩菜的三种记法**：如果你的 AI 认出照片里是当天早些时候（凌晨 4 点前拍的照片，也包括前一天）记录过的某一餐剩下的，应用会扣减那一餐，不会再多记一餐。也可以打开「今天 › 记录 › 扣除剩菜」，选今天或昨天的一餐，直接点你吃了多少，不用照片，也不用 AI；或者在那里选一张剩菜的照片。
- **用你自己的话修改**：「今天 › 记录 › 修改或删除某餐」会列出最近的几餐，点一下就能打开。也可以输入「那碗面其实是烧鸭饭」或「删除刚才那杯咖啡」。删除一餐之前，应用一定会先请你确认。在这里输入的运动，例如「跑了 5 公里，消耗 450 千卡」，会显示在「今天」上，也可以在那里删除。
- **小改动**：在「编辑这一餐」里，点食物下面的 ×½ 就减半，移除的食物可以「撤销」。在「今天」或过去某一天的页面上，向左滑动一餐就能删除。
- **一餐的说明**：「编辑这一餐」会列出你为修正这一餐发过的说明，之后再修正时会一并发送，并标明已经应用过。要删除其中一条，点它旁边的 ×，再点「保存」。
- **给食物改名**：在「编辑这一餐」里给一种食物改名后，应用会提醒你，数值还是原来那种食物的。点「重新估算」，让 AI 按新名称再估一次；点「保存」之前不会保存任何改动。
- **隐藏不再吃的**：在「我常吃的」里点「不在列表里显示」，就能把你不再吃的食物从列表里去掉。

**照片**

- **一次选几张照片**：在「今天 › 记录 › 从最近照片选择」里可以接连点几张，应用会逐张检查，每张向你的 AI 发送一次请求，并在照片上标出结果。也可以在「照片」里一次分享最多 10 张。你选的照片如果没能发送，会留在「今天」上，写明原因，可以点「重试」，最多保留一天。
- **一张照片只分析一次**：同一个照片文件，应用不会分析第二次。
- **按照片的拍摄日期记录**：一餐会记在照片拍摄的那一天，前提是那一天在最近 45 天以内。周六拍的照片周一才记录，也会记在周六。更早的照片，在「历史」里打开它拍摄的那一天，点 + 添加，就会记在那一天。
- **缩略图一直保留**：用照片记录的每一餐，应用里都会留一张小缩略图。之后你把照片从相册里删掉，缩略图也还在。照片还在相册里时，在「编辑这一餐」里点一下缩略图，可以全屏查看。
- **「照片覆盖检查」**：这个页面列出最近的照片，标明已经记录的照片成了哪一餐；其余的可以挑选出来记录、重试，或者手动记录。
- **漏掉的照片会补上**：因为暂停或没有网络而没能检查的照片，「监控相册」之后会补查，最多往回 30 天。如果超过 20 张，较早的由你决定：「今天」上会有提示，点一下就能打开「照片覆盖检查」。「监控相册」暂停了，或者无法访问全部照片时，「今天」也会说明，并有按钮带你去解决。
- **几乎相同的照片**：「监控相册」跳过某一餐照片的近似副本时，「编辑这一餐」会显示「另有 1 张相似照片，未计入」。如果那其实是又吃了一份，点「单独记为一餐」，它也会被记录。你自己选择或分享的照片，绝不会被当作近似副本跳过。

**今天和趋势**

- **没有记录的日子和没过完的今天**：某一天什么都没记，「历史」会把它标为“没有记录”；今天要等过完才算进平均值。如果有几天记录很少，也会写明，并给出不计入这几天的平均值。
- **蛋白质、碳水和脂肪的占比**：每一餐都会显示蛋白质、碳水和脂肪各占多少热量。
- **热量目标和每日总结**：每天在你设定的时间发一条通知，列出当天的热量、餐数和蛋白质，旁边是你的热量目标；没有设目标时，是你平时一天的热量。时间设在中午 12 点之前时，总结的是前一天。连续三个晚上没有记录后会停发，再记一餐后恢复。这条通知可以关闭。打开「监控相册」后，每次自动记录要不要通知你，由「设置 › 照片」里的「自动记录后通知」决定。
- **公制或英制单位**：英文界面可以用磅和英寸显示体重和围度；手机的地区和时区都是美国时，新安装的应用在英文界面下默认用磅和英寸。
- **把一天变成一张图**：应用可以把今天或过去某一天的饮食生成一张图片，方便你分享。
- **原生 iOS 外观**：每个页面都使用 Apple 的系统颜色和文字样式，应用也会跟随「增强对比度」。
- **浅色和深色模式**：跟随手机的系统设置。

**你的 AI 和你的数据**

- **「测试当前服务」**：依次检查六项，分别是配置、网络、Key 与账户余额、文字分析、照片分析和额度。每一项都会说明哪里有问题、下一步该怎么做。
- **免费额度的上限**：Gemini 的免费额度达到当日上限后，应用会暂停分析，保留新照片，之后再重试。想马上继续，可以点「改用简单模型」：那个 Gemini 模型的每日上限单独计算，估算可能粗略一些。
- **导出**：「设置 › 你的数据 › 导出数据…」会生成一个 JSON 文件，里面有你的餐食和餐食图片、体重、身体围度、运动记录、活动和健身档案，以及已处理照片的列表。设置、饮食偏好和 API Key 不在文件里。
- **导入**：在另一台手机上打开「导入数据…」，点「选择文件…」选中导出的文件（带图片的完整导出文件太大，无法通过剪贴板），或者粘贴较小导出文件里的文字，或者点「从剪贴板导入」。导入只会补上缺少的内容，已有的餐食不会重复；没有图片的餐食会补上图片；在这台手机上没有改过的餐，会换成你在文件里改过的数字。
- **从「iCloud 备份」恢复**：重新安装应用后，或在登录同一 iCloud 账户的新 iPhone 上，应用会询问是否恢复备份。恢复是合并：不会删除手机上的任何东西，你在这台手机上删除过的照片餐也不会被恢复；在这台手机上没有改过的餐，会换成你在备份里改过的数字。目标、饮食偏好、单位、API Key 和其他设置不会被恢复，需要在「设置」里重新填写。关闭「iCloud 备份」开关时，应用会问你是「保留 iCloud 里的备份」还是「删除备份…」。

</details>

## 开始使用

1. **下载应用**：从 [App Store](https://apps.apple.com/app/id6828989410) 下载动筷日记（中国大陆区 App Store 未上架）。
2. **准备一个 API Key**：Key 是你在 AI 服务商网站上创建的一串字符。应用默认选中 Google Gemini，它有免费额度。打开「设置 › AI 服务 › API Key」，点「获取 Gemini API Key」，浏览器会打开创建 Key 的网页。各家的 Key 在哪里创建，见[支持页面](docs/SUPPORT.md#getting-started-bring-your-own-key)（英文）。如果产生费用，你付给的是服务商，不是动筷日记。
3. **粘贴 Key**：复制 Key 后回到应用，点「粘贴」。第一次向一家服务商发送任何内容之前，应用会先征求你的同意，点「允许」，马上就能看到 Key 是否有效。
4. **记录一餐**：打开「今天 › 记录 › 从最近照片选择」，选一张餐食照片。你的 AI 会识别菜品，并估算热量、蛋白质、碳水和脂肪。核对这些数字，看着不对的就改掉。

</div>

> [!NOTE]
> 热量和营养数据是 AI 根据照片和描述做出的估算，可能有误，请核对并修改。动筷日记不是医疗器械，不提供医疗或营养建议。做出健康相关决定前，请咨询医生或注册营养师。

<div lang="zh-Hans">

## 费用

应用免费，应用内也不出售任何东西。估算由你选择的 AI 服务商完成。如果服务商收费，费用由你直接付给它。

- **从 Google Gemini 开始**：它是应用的默认选项，有免费额度，每天有上限。按 Google 的说法，使用免费额度时，它可能把你发送的内容用于改进自己的产品。在欧洲经济区、英国和瑞士，Google 要求必须开通付费。
- **或者换一家服务商**：OpenAI、Anthropic 和另外六家，每家都需要它自己的 Key。价格和额度会变，请查看服务商的定价页面。
- **或者完全不用 AI**：自己输入一餐的数字，不需要 Key，离线也能用。

## 隐私

你的餐食、体重和设置保存在你的手机上；默认开启的「iCloud 备份」会把你的记录复制到你自己的 iCloud 云盘。应用里没有统计使用情况、上报崩溃或投放广告的代码。代码是公开的，任何人都可以核实这些说法。

交给 AI 分析的照片和文字，会发送给你的 AI 服务商。如果你运行了自己的服务器，则发送到那台服务器。应用还会附上 AI 需要的上下文，例如你的饮食偏好，或当天其他餐食的简短摘要（凌晨 4 点前拍的照片还包括前一天的）。

- **「iCloud 备份」存在你自己的 iCloud 云盘里**：它默认开启，会先显示一条说明，你回答之前不会上传任何内容。备份里的内容和导出的文件相同，包括餐食图片，但绝不包括 API Key 或你的设置。它由 Apple 保存在你的 iCloud 账户里，开发者看不到。可以在「设置 › 你的数据」里关闭，并选择保留还是删除这份备份。
- **照片不带位置**：应用发送的那份副本，不含拍摄地点和其他隐藏信息（元数据）。
- **「监控相册」开启期间会发送每一张新照片**：包括不是食物的照片。在 iPhone 上，Meta 眼镜拍的照片会先在手机上检查有没有食物，没有食物的不会发送。3 分钟内拍下的两张几乎相同的照片，通常只发送其中一张。
- **「餐厅营养」另有接收方**：它默认关闭，会在单独的页面上征求你的同意，并写明查询发给谁。
- **先征求同意**：第一次向某家服务商发送任何内容之前，应用会弹出对话框，写明公司名称和要发送的内容。要发送的内容有变化时，应用会再问一次。
- **你可以停止发送**：在「设置」里点「停止发送给 …」（后面是当前服务商的名称），应用就不再向这家服务商发送任何内容，包括还在等待发送的照片和发给它的餐厅查询，「监控相册」也会关闭。
- **以服务商自己的条款为准**：它如何处理你的数据，由它的隐私政策决定。免费额度的条款可能不一样，[Gemini 就是如此](#费用)。

<details>
<summary><b>逐项说明：每种情况下发送了什么</b></summary>

这份清单针对 App Store 版本。除了「餐厅营养」和「iCloud 备份」，接收方始终是你选择的 AI 服务商，或你自己的服务器。其中有两个会把数据再转交出去：OpenRouter 转交给你所选模型的厂商，你自己的服务器转交给服务器上登录的 AI 套餐。

- **用照片记录时**：一份缩小的照片副本，不含拍摄地点和其他元数据。一起发送的还有你的饮食偏好（如果你填写了），以及当天其他餐食的简短摘要（凌晨 4 点前拍的照片还包括前一天的），最多五餐。
- **打开「监控相册」时**：同上，对象是相册里的每一张新照片，不管是不是食物；3 分钟内拍下的两张几乎相同的照片，通常只发送其中一张。打开开关时还会发送最近的照片，往回看多少天由「检查之前的照片」这项设置决定；开启期间把天数调多，也会发送新增那几天的照片。
- **「监控相册」遇到 Meta 眼镜拍的照片时**：应用会识别 Meta AI 应用存进相册的照片。在 iPhone 上，苹果系统自带的图像分类器会先在手机上检查每一张有没有食物，没有食物的照片不会发送；如果检查无法运行，照片会像普通照片一样发送。Android 上没有这项检查。关闭「包括 Meta 眼镜拍的照片」，就不再自动记录这类照片。
- **扣除剩菜时**：剩菜照片，以及你选的那一餐。
- **用文字描述一餐时**：你输入的文字和今天的日期。如果 AI 服务连接不上或正忙，或者应用在这一餐记录完成之前被关闭，应用会自动重新发送，总共最多三次（你自己的服务器正忙时，询问的次数会更多）。
- **输入一句修改，或要求删除某餐时**：你输入的文字、今天的日期，以及最近 7 天的餐食。
- **在「编辑这一餐」里用一句话修正时**：你写的说明、之前为这一餐发过的说明，以及这一餐的描述和食物，连同它们的热量、蛋白质、碳水和脂肪。不发送照片、日期或时间，也不发送其他餐食。给一种食物改名后点「重新估算」，发送的内容相同，其中的说明由应用根据新旧两个名称写成。
- **粘贴或输入 API Key 时**：这个 Key 和「ping」这个词，只发送给这家服务商，而且要等你允许向它发送之后。不包含你的个人信息、照片或餐食。
- **点「测试当前服务」时**：一条固定的测试消息和一张内置的测试图片。如果你填写了饮食偏好，也会一起发送。不会发送你的任何照片或餐食。
- **打开「餐厅营养」时**：对在美国吃的餐，发送内置名单里最多三家连锁店的名称、食物名称和份量、国家代码 US 以及回复语言。它们发给你的 AI 服务，由它在网上查找该连锁店公布的营养信息：Anthropic；或者 OpenRouter，它会转交给你所选模型的厂商，并通过合作方 Exa 搜索；或者你自己的服务器，用 Claude 网页搜索。其他服务商不做查询。在附近找到的连锁店，说明你到过它附近。查询绝不发送照片、拍摄位置、饮食偏好或你的饮食记录。打开「使用照片位置」后，iPhone 会读取餐厅或外卖照片的拍摄位置；如果是在餐厅吃的，还会向 Apple 地图查询附近的餐饮场所。Apple 会收到这个位置，和你使用地图时一样。
- **使用你自己的服务器时**：同样的数据会发送到你运行的那台服务器。只要保存了服务器地址，应用还会把日期发给它，用来请求当天的 Garmin 活动摘要。
- **「iCloud 备份」开启时**：导出的文件里有的内容都会复制一份，包括餐食图片（已去掉相机嵌入的信息），存进你自己 iCloud 云盘里的「Chopstats」文件夹，由 Apple 按 iCloud 的条款保存。你的 API Key、你服务器的密钥和地址，以及你的设置，都不在其中。

应用不会向开发者发送任何内容。API Key 保存在 iOS 钥匙串里，也就是 iPhone 上存放密码和密钥的受保护区域。在 Android 上，Key 保存在由 Android Keystore 保护的加密存储里。手机自身的备份可能包含应用的数据。

</details>

你可以随时把数据导出为文件。完整细节见[隐私政策](docs/PRIVACY.md#中文)，其中也写明了[餐厅营养查询](docs/PRIVACY.md#餐厅营养查询只有你开启后才会使用)的细节。

## Android

动筷日记没有上架 Google Play。最新的 Android 版本 1.11.0 放在 [Releases 页面](https://github.com/AkiyamaKunka/Chopstats/releases/tag/v1.11.0)上，是一个 APK（Android 的安装文件）：`Chopstats-v1.11.0-b221-arm64-v8a.apk`，约 11.5 MB。它由本仓库的发布流程从打上 `v1.11.0` 标签的提交构建并签名，和本页介绍的 App Store 上的 iPhone 版是同一个版本。

- **只适用于 arm64 手机**：32 位处理器的手机会拒绝安装。
- **需要你自己安装**：Android 会要求你允许从浏览器或文件管理器安装应用。应用不会自动更新：点「设置 › 版本」会打开 Releases 页面，有新版本时，从那里安装新的 APK。
- **从 1.4.0 预览版升级**：那是 2026 年 8 月的版本，用的还是旧名字 Bitewise。它发送照片时会带上照片里嵌入的元数据（如果相机记录了拍摄地点，地点也在其中），也不会先征求同意。这个 APK 不能直接覆盖安装它：先在旧版里导出记录，卸载旧版，安装这个 APK，再打开「设置 › 你的数据 › 导入数据…」。
- **和 iPhone 版有几处不同**：「餐厅营养」只查询印出的品牌和你自己选的连锁店，绝不读取照片的拍摄位置。Meta 眼镜拍的照片不会先在手机上检查有没有食物，所以在你打开「设置 › 照片」里的「包括 Meta 眼镜拍的照片」之前，「监控相册」不会发送它们。没有「iCloud 备份」：Android 自身的备份照常适用，你也可以导出一个文件。只有允许动筷日记访问所有照片时，「今天 › 记录 › 从最近照片选择」才会列出照片，可以接连点几张；否则会打开 Android 的照片选择器，一次最多选 10 张。本页的截图都来自 iPhone。

开发者也可以[从源码构建应用](#从源码构建)。

## 常见问题

<details>
<summary><b>这些数字有多准？</b></summary>

这些数字都是估算，可能有误。没有人测量过这款应用的准确度，所以本页不给出任何准确率数字。

针对误差，应用做了四件事。第一，要求 AI 优先采用印出来的数字，其次才是猜测。第二，要求 AI 把假设的分量写进每样食物的名称里，假设错了你能看出来。第三，「快速核对」会问你照片上看不出来的事，例如这一餐你吃了多少。第四，每个数字你都可以改。

优先采用印出来的数字，是一条[写给 AI 的指令](shared/prompts/estimation_priority.txt)（英文）。效果如何，取决于你选的 AI。除了「餐厅营养」会注明数值来自连锁店的哪个页面，应用不会显示某个数字的来源，比如是来自营养成分表，还是目测估算。

</details>

<details>
<summary><b>不打开应用，它也能记录吗？</b></summary>

可以，前提是打开「监控相册」。它需要一个 API Key 和访问所有照片的权限，在 iPhone 上还要打开系统的「后台App刷新」。

在 iPhone 上，应用什么时候可以在后台扫描新照片，由 iOS 决定，所以新照片不一定马上记录。每次后台扫描都会先检查你刚拍的照片。如果你在多任务界面上滑关闭了动筷日记，扫描会停止，直到你再次打开它。打开时，应用会补扫这期间拍的照片。如果「设置 › 照片 › 后台扫描」显示「未安排」，说明 iOS 目前没有为动筷日记安排后台扫描；每次打开或离开动筷日记，它都会再请求一次。点这一行，可以看到最近几次后台扫描做了什么。如果你允许通知，应用在后台记录一餐后会发通知告诉你，点按通知就会打开那一餐。

在 Android 上，什么时候扫描由手机决定，两次扫描可能相隔几个小时。有些手机会限制后台扫描，要在系统的应用信息里把动筷日记的电池用量设为「无限制」，如果有「自启动」开关，也要打开。打开应用同样会补扫。

</details>

<details>
<summary><b>支持哪些 AI 服务商？它们在哪里处理我的数据？</b></summary>

有九家可以用 API Key 接入：Google Gemini、OpenAI、Anthropic Claude、xAI Grok、OpenRouter、DeepSeek 深度求索、Qwen 通义千问、Doubao 豆包和 GLM 智谱。全新安装时选中的是 Gemini。每家服务商都有一份简短的模型列表，模型就是它提供的某一个具体的 AI，你也可以自己输入模型名。更换服务商后，从下一次请求开始生效。

Gemini 有免费额度。GLM 的默认模型在应用里标为免费，GLM 账户需要实名认证。请查看服务商当前的定价。

DeepSeek、Qwen、Doubao 和 GLM 在中国大陆处理数据。在你允许之前，应用征求同意的对话框会写明这一点。每家服务商如何处理收到的数据，以它自己的隐私政策为准。

进阶用户也可以通过[自己运行的服务器](docs/SERVER.md)（英文）进行分析。

</details>

遇到问题？先试试「设置 › AI 服务 › 测试当前服务」，它会指出具体是哪里出了问题。然后可以看[支持页面](docs/SUPPORT.md#中文)，或者[提交 issue](https://github.com/AkiyamaKunka/Chopstats/issues)。issue 是公开的，千万不要在里面贴出 API Key、你的照片或个人信息。

## 写给开发者

动筷日记是一个面向 iPhone 和 Android 的 Flutter 应用，代码在 `app/`。仓库根目录还有一个可选的 Python 服务器，由你自行部署。App Store 上的 1.11.0 版由 [`v1.11.0`](https://github.com/AkiyamaKunka/Chopstats/tree/v1.11.0) 标签构建，你可以对照实际发布的代码核实本页的说法。`main` 分支上可能已经有更新的改动。本节链接的文档目前只有英文。

<p>
  <a href="https://apps.apple.com/app/id6828989410"><img src="https://img.shields.io/itunes/v/6828989410?label=version" width="96" alt="App Store 当前版本"></a>
  <a href="https://github.com/AkiyamaKunka/Chopstats/actions/workflows/python-tests.yml"><img src="https://img.shields.io/github/actions/workflow/status/AkiyamaKunka/Chopstats/python-tests.yml?branch=main&amp;label=tests" width="88" alt="main 分支的测试状态"></a>
  <a href="LICENSE"><img src="https://img.shields.io/github/license/AkiyamaKunka/Chopstats" width="78" alt="MIT 许可证"></a>
</p>

### 从源码构建

```bash
git clone https://github.com/AkiyamaKunka/Chopstats.git
cd Chopstats/app
flutter pub get
flutter run
```

需要安装 Flutter 3.47.8 或更高版本。用更早的版本构建的安卓应用会接受某些伪造的 https 证书（[安全公告](https://github.com/dart-lang/sdk/security/advisories/GHSA-frr6-h895-5pxp)）。然后按[开始使用](#开始使用)里的步骤，在应用里添加 Key。

- **装到 iPhone 真机**：用 Xcode 打开 `app/ios/Runner.xcworkspace`，设置你的签名团队。把两个 Bundle Identifier、App Group 和 iCloud 容器改成你自己的，因为工程里现有的属于 App Store 上的那个应用。
- **构建 Android APK**：在仓库根目录运行 `bash scripts/build_share_apk.sh`。脚本会在 `~/Desktop/Chopstats-share/` 里生成一个 arm64 的 APK。Android 构建需要 JDK 17。在 Linux 上，请先设置 `JAVA_HOME`。

<details>
<summary><b>它是怎么构建和测试的</b></summary>

- **两套实现，保持一致**：Dart 应用和 Python 服务器不共用任何运行时代码。一份[行为规范](docs/APP_PORT_SPEC.md)为每条规则标出文件和行号，并列出有意保留的差异。[共享的常量和提示词](shared/)会为两边分别生成代码，两套测试回放的是同一批 [golden vectors](shared/vectors/)（标准测试向量）。
- **服务商的报错，用同一套说法**：一个[一致性测试](app/test/analyzer/provider_feedback_matrix_test.dart)把每家服务商的错误响应对照八类故障逐一检查。账户余额用完的用户，看到的提示是去充值，而不是重新创建 Key。
- **每张照片都记入台账**：照片以原始字节的 md5 作为标识，在五种状态之间流转。同一个文件不会分析两次。你删除一餐之后，监控也不会把它再记一遍。

CI 会对每个 pull request 和每次推送到 `main` 的代码运行这两套测试。2026-11-10 在 `main` 分支上统计，Dart 测试超过 3,500 个，Python 测试超过 2,300 个。架构图和细节见 [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)：照片处理流程、拍摄日期的判定、剩菜的计算，以及服务器运维手册。

</details>

<details>
<summary><b>你自己的服务器（可选）</b></summary>

如果你对自己运行一台小型服务器没有把握，请跳过这一节。

仓库根目录里有一个 Python 服务器，由你在自己的机器上运行。在应用里选择「你自己的服务器」后，手机会用一个上传密钥，把照片和文字发送给它。

服务器通过 Claude Code CLI 执行分析，用的是这台服务器上已登录的 AI 套餐：Claude、GLM Coding Plan 或 Doubao Agent Plan。让应用的请求走这个套餐之前，请先查看套餐的使用条款。

- 手机上只保存一个上传密钥。套餐的登录凭证留在服务器上。
- 手机只把这个密钥发送给它所对应的服务器。把地址改成另一台服务器后，请粘贴那台服务器的密钥；如果是同一台服务器换了地址，请点「服务器上传密钥」下面的「将此密钥用于 …」。
- 地址不是以 `https://` 开头时，应用不会向它发送任何内容。
- 分析照片时，提示词由服务器自己生成。手机只提供其中用到的数据：你的饮食偏好、当天的餐食摘要（凌晨 4 点前拍的照片还包括前一天的），以及你选择的套餐、模型、思考力度和回复语言。
- 文字请求的提示词由手机发来，服务器运行它时不启用工具。
- 每次回复都会注明是哪个 AI 作答的，对不上时应用会拒收。
- 用一个配置链接或二维码，确认一次，就能填好应用里的服务器设置。
- 服务器上的 Claude 登录过期后，可以在手机上重新连接。Claude 套餐到期，或者你选的模型不存在时，应用也会说明。
- 使用 Claude 时，可以在手机上选择模型（opus、sonnet、haiku 或 fable）和思考力度（低、中或高）。
- 只要保存了服务器地址，应用就会把日期发给它，用来请求当天的 Garmin 活动摘要。
- 最初的 Telegram 机器人还在仓库里，和服务器运行在同一个进程中。设置 `TELEGRAM_POLLING=0`，可以只运行手机用的 API，不启动机器人。

文档：[docs/SERVER.md](docs/SERVER.md) 讲安装配置、API，以及应用和服务器之间的请求流程，[docs/SERVER_DEPLOY.md](docs/SERVER_DEPLOY.md) 讲部署，[docs/SERVER_TLS.md](docs/SERVER_TLS.md) 讲 HTTPS。

</details>

<details>
<summary><b>对每家 AI 服务商做实时检查</b></summary>

模型名称和接口地址会变，所以仓库里除了使用模拟数据的契约测试，还有一个连接真实接口的检查：

```bash
scripts/test_providers_live.sh
```

它会通过应用自己的分析器，向每一家在 `~/.bitewise/provider_keys.env` 里配了 Key 的服务商，发送一张真实的照片和一条真实的文字请求。模板是 `scripts/provider_keys.env.example`，这个文件保存在你自己的机器上。

没有配 Key 的服务商同样会被探测。真实接口必须拒绝一个无效的 Key，应用也必须把它报告为 Key 的问题。这样可以发现写错的 URL、已经停用的接口，或者被误读的错误。

一个 OpenRouter 的 Key 可以一次跑完整个热门模型矩阵。OpenRouter 的公开模型目录不用 Key 也会被检查，所以应用里精选的模型列表一旦过时，就会被发现。

在应用里，「设置 › AI 服务 › 测试当前服务」会对当前选中的服务商做同一类分步检查。

</details>

<details>
<summary><b>运行检查</b></summary>

```bash
# 服务器测试
python3 -m pytest -q
# 应用测试
(cd app && flutter analyze && flutter test)
# 服务器和应用的共享绑定保持一致
python3 scripts/sync_shared.py --check
# 没有密钥或个人数据
bash scripts/check_public_safety.sh
```

CI 会对每个 pull request 和每次推送到 `main` 的代码运行这四项。Python 测试在 3.9 和 3.10 两个版本上运行，另有 `ruff` 检查和覆盖率下限。设置 `PUBLIC_SAFETY_SCAN_HISTORY=1` 后，安全检查还会扫描完整的 git 历史。

</details>

<details>
<summary><b>项目结构</b></summary>

- `app/`：面向 iPhone 和 Android 的 Flutter 应用。从这里看起。
- `shared/`：常量、提示词和标准测试向量，两边的代码都由它们生成。
- `telegram_bot.py`：可选的服务器。给应用用的 Flask API，外加 Telegram 机器人。
- `scripts/`：让两边保持一致的脚本、测试向量生成、APK 构建和安全检查。
- `tests/` 和 `app/test/`：Python 测试和 Dart 测试。
- `docs/ARCHITECTURE.md`：应用的架构，它如何与服务器保持一致，以及服务器运维手册。
- `docs/APP_PORT_SPEC.md`：两套实现共同遵循的行为规范。
- `docs/SERVER.md`：运行你自己的服务器。分析后端、Telegram 机器人和应用 API。
- `docs/ACCURACY.md`：用称过重的食物检验估算结果的工具，以及它的数字能说明什么、不能说明什么。
- `docs/RELEASING.md`：App Store 和 Android 的签名发布流程，以及项目所有者的检查清单。
- `docs/PRIVACY.md` 和 `docs/SUPPORT.md`：隐私政策和支持页面，App Store 的应用页面上都有链接。
- `docs/readme/`：本页的幻灯片，以及生成它们的源文件。
- `android/` 和 `ios/`：早期给服务器用的上传客户端（Termux、快捷指令）。它们不是这个应用。

</details>

欢迎提交 issue 和 pull request。有两条规则比代码风格更重要：绝不提交任何凭证，并且让服务器和应用保持一致。细则见 [CONTRIBUTING.md](CONTRIBUTING.md) 和 [SECURITY.md](SECURITY.md)。涉及安全的内容不要发在公开的 issue 里，请发到[支持页面](docs/SUPPORT.md#contact)上的邮箱。

## 许可证

[MIT](LICENSE) © 2026 AkiyamaKunka

<sub>食物照片：Natalie Behn、Katka Pavlickova、Andrew Relf、Demi DeHerrera 和 Mikey Frost，来自 Unsplash，详见[致谢](docs/readme/CREDITS.md)（英文）。</sub><br>
<sub>1.11.0 及更早版本的中文名是「筷拍」。英文曾用名 Bitewise，更早叫 CalorieTracker。旧链接会跳转到这里。</sub><br>
<sub>iPhone 是 Apple Inc. 在美国和其他国家及地区注册的商标。App Store 是 Apple Inc. 的服务标记。Android 和 Google Play 是 Google LLC 的商标。其他产品、公司和餐厅名称归各自的所有者所有，动筷日记与它们没有关联。</sub>

</div>
