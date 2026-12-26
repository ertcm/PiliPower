# PiliPower 手机版

PiliPower 2.3.0 基于 [PiliPlus 手机版 8800b6e05](https://github.com/bggRGjQaUbCoE/PiliPlus/tree/8800b6e05)。它保留手机端的触屏操作、MPV 播放器、账号体系和视频详情页，移植了 [PiliPlus TV 的部分共享修复](https://github.com/ertcm/PiliPlus/tree/android-tv)，针对手机播放生命周期单独处理。原项目许可见 [GPL v3](LICENSE)。本地维护的弹幕渲染器及来源见 [canvas_danmaku](third_party/canvas_danmaku/README.md)。

## 安装与迁移

- Android 应用名为 PiliPower，包名为 `com.pilipower.app`，可以与上游手机版和电视版并存。三架构通用包覆盖 ARM64、ARMv7 和 x86_64，最低 Android 7.0。
- 首次启动使用独立数据目录。可在“关于”页导入上游设置。普通备份省略账号凭据。完整备份包含可用于登录的明文数据，请勿分享或上传。WebDAV 连接信息和本机设备标识保留在各自设备上。
- 项目地址和正式更新源为 [ertcm/PiliPower](https://github.com/ertcm/PiliPower)。
- 原生类命名空间和 Dart 包名保留原值，供 JNI 绑定和现有导入路径使用。后续覆盖安装须使用同一签名。

## AI 评论过滤

打开「设置 → 评论设置 → AI 评论过滤」。首次安装和从旧版升级都默认关闭。第一次试用建议开启后选「仅标记」，先看看常看的评论区里哪些会被标出。即使过滤关闭，也能点「试一条评论」在本机试算。样例不会发布或计入记忆。

| 方式 | 使用场景 |
| --- | --- |
| 纯规则 | 不需要模型。按昵称、正文、鱼系人设、模板组合、等级和首尾 @ 等特征评分。 |
| 智能混合 | 默认方式。规则先筛选，本地模型复核可疑评论。单靠模型高分最多标记。未安装模型或推理失败时规则照常运行。 |
| 纯 AI | 用本地模型判断长度足够的正文。未安装模型时暂停正文识别。手动名单、保护项、共享名单、平台标签和严格 @ 仍按开关处理。 |

**怎样调得更准**

- 分数表示特征匹配程度，无法证明谁是机器人。规则分达到 50 分开始提示，达到所设阈值才按选择的方式处理。智能混合可根据模型反证降低处理强度。发言里出现「鱼」字、提到别人的昵称、低等级或蓝色头像，单项都不会自动隐藏。
- 「识别规则」可调规则与模型阈值、鱼灾组合项数、长文长度、等级、降权和保护选项。智能 @ 使用长评论首尾提及作为信号。还可单独过滤纯 @ 或提到昵称特征词的评论。严格 @ 会直接处理正文中的提及。这两项默认关闭，排除回复前缀、邮箱和带引号的引用。仅在评论接口明确返回 AI 标签时识别官方总结。接口缺少作者签名时不请求额外的个人资料。
- 「楼中楼」默认逐条判断。折叠或隐藏主评论仍会保留正常子回复预览。整楼处理只依据已加载的预览，不改变服务器条数。由子回复触发时，点提示旁的详情按钮可直接纠正该子回复作者的标记。保存评论卡片时不叠加判定标签。
- 点标记或长按评论选择「AI 评论过滤」可查看理由、撤销手动标记、将误判账号加入真人名单。只想收起一条评论可点「仅本次折叠这条评论」，关闭过滤或重启应用后恢复。真人名单优先于自动判断。已有正则、黑名单、关键词屏蔽独立生效。手动 AI 名单按完整 UID 匹配，与原有的部分文字匹配不同。
- 可选头像识别只在已有其他线索时读取 B 站图床的小图。手动采集只在样本库中保存图像特征。短期账号记忆只记录强特征命中，单靠记忆最多标记，超时自动失效。「过滤统计」中可以逐条移除或一次清除短期记忆、重置统计和释放缓存。长评论的规则匹配和模型推理都在后台进行，滑出屏幕或更改设置后会忽略失效结果。

**模型、名单与网络**

1. Android 用户可在「本地 AI 模型」下载约 7.2 MiB 的 [v4 压缩包](https://raw.githubusercontent.com/Tomorisuki2333/BlockerBiliAI/db07bbbdcb2aa3d2c5d9028208ed3976ab760ac8/app/src/main/assets/builtin_yubagu_onnx_v4.zip)。可选 GitHub、jsDelivr 或导入原始 ZIP。下载可取消，失败时默认换源一次，可关闭。默认只允许 Wi-Fi 或有线网络。换源前会再次检查联网方式，中断时保留原有模型。程序校验 SHA-256，并在本机跑一组正反样例，成功后才替换已有文件。推理引擎随 APK 签名安装，无需单独安装模块。可以随时测试或删除模型。
2. 「共享名单」默认关闭。开启后可点「立即更新」，或选择浏览评论时自动更新。只读取[公开的 UID 文本](https://github.com/Tomorisuki2333/BlockerBiliAI/blob/main/shared/uids.txt)，下载失败时保留上次结果。可为名单设置例外并清空本地副本。默认只允许通过 Wi-Fi 或有线网络下载模型、更新名单。
3. 过滤不会上传评论、账号凭据、手动标记或头像样本，不调用云端推理，不执行 B 站拉黑或举报。普通设置备份及 WebDAV 同步会包含开关、阈值、自定义词库、手动 UID 名单和头像特征。公开备份前请先检查这些内容。模型文件、共享名单内容、本机推断记录及统计不随设置备份同步。

## 评论过滤来源与许可

感谢以下开源项目和维护者。PiliPower 按 Flutter 评论组件与 Android 后台任务机制重新集成，保留项目 GPL v3 许可及各组件的版权声明。

- [屏蔽鱼八股](https://github.com/Tomorisuki2333/BlockerBiliAI/tree/db07bbbdcb2aa3d2c5d9028208ed3976ab760ac8) 提供可选 MiniRBT v4 模型及公开名单。参考 [Tomorisuki2333 的 PiliPlus 适配](https://github.com/Tomorisuki2333/PiliPlus/commit/66bda9d56c74af883e78b9cbfc1d83f9f0a1e025) 修改句式评分、分词和 Android 推理。
- [QingMu 的 B站鱼灾抑制器](https://greasyfork.org/zh-CN/scripts/601170) 提供组合特征、头像颜色与图像指纹匹配的实现思路。
- [Mrgaols 的 bili-ai-comment-filter](https://github.com/Mrgaols/bili-ai-comment-filter/tree/a4eea1c3801ad1a60d8ca9f8050556bd33849932) 提供鱼系昵称、正文规则、误判保护和手动名单设计。参考 [viko-max 的同名项目](https://github.com/viko-max/bili-ai-comment-filter/tree/ee5808dac935028e6886279cd531c572929a0e2a) 的保守复核策略。
- [ONNX Runtime Android 1.23.2](https://github.com/microsoft/onnxruntime/tree/v1.23.2) 作为 Maven 依赖打包。许可和变更说明见 [reply_filter.txt](assets/licenses/reply_filter.txt) 及 [onnxruntime.txt](assets/licenses/onnxruntime.txt)。

## 图片分享与排查

长按评论，选「保存评论」，在预览页点分享图标。普通分享不写入相册，返回预览后可换一个应用重试。每张临时图片单独保存，生成后最多可重新打开 10 分钟。已经发送或保存的副本不受此限制。

Android 10 及以上也可点「保存并分享」，将图片保留在系统相册，随后直接打开分享面板。若接收应用无法读取临时图片，可从相册再次选择已保存的图片。

若微信提示「获取资源失败」且手机使用了隐藏应用列表（HMA），请检查微信对应的隐藏规则，允许正在使用的微信实例看到 PiliPower（`com.pilipower.app`）。仅放行原版 PiliPlus 不会同时放行 PiliPower。无需关闭全部隐藏规则。

## WebDAV 恢复

在「设置 → WebDAV 设置」填写服务器地址、用户名、应用密码和备份文件夹的上级路径。若原版目录在根目录，路径填 `/`。可直接点「从 PiliPlus 恢复设置」，也可点右下角保存配置供下次使用。确认文件路径和设置数量后再恢复，重启应用使全部设置生效。原版文件只读，上传始终使用 PiliPower 目录。

| 操作 | 根目录下的手机备份路径 |
| --- | --- |
| 从 PiliPlus 恢复设置 | `/PiliPlus/piliplus_settings_phone.json` |
| 备份设置、恢复 PiliPower | `/PiliPower/pilipower_settings_phone.json` |

平板和桌面分别使用 `pad` 和 `desktop` 后缀。恢复前可从「关于 → 导入/导出设置」留一份本地副本。空的视频配置会替换原有的视频设置。登录状态和本机 WebDAV 配置保留。

## 2.2.6 的使用入口

| 功能 | 使用方法 |
| --- | --- |
| 最旧投稿 | 进入 UP 主主页的投稿列表，点排序按钮选择「最旧发布」。App 版、Web 版和视频内的投稿列表都支持。Web 版可先选分区，再按最旧顺序翻页或跳页。 |
| 最旧评论 | 在视频、动态、独立评论区或楼中楼点排序按钮，选择「最旧优先」。在「设置 → 评论设置」中可分别设置「评论展示」与「楼中楼评论展示」的默认顺序。精选评论保留原有次序。 |
| 评论关键词屏蔽 | 「设置 → 评论设置 → 评论关键词屏蔽」，也可长按评论或楼中楼回复，填入当前昵称、UID 或正文，再编辑并保存。 |
| 动态未读圆点 | 在外观相关设置中开启「动态页显示所有已关注UP主」和「全部关注UP的未读提醒」，重启后刷新动态页。圆点以哔哩哔哩返回的更新状态为准。 |
| 推荐视频与关注更新 | 在「设置」右上角点铃铛，或进入「动态设置 → 视频与动态通知」。两类通知分别开启，也可以单独设置系统提示音和锁屏显示。 |
| 扫一扫 | Android「我的」顶部点扫码图标。用相机扫描或从相册识别自己设备上的哔哩哔哩网页端、电视端或平板端登录码。确认账号和设备类型后再授权。 |
| 合并弹幕 | 「设置 → 弹幕设置 → 合并弹幕」。默认按条数统计，另可开启「按发送人数统计合并弹幕」。重新打开视频生效。 |

**投稿来源** 网页投稿的首屏遇到网络故障或接口暂不可用时，未筛选的最新、最多播放、最旧三种顺序可以切换到 App 投稿。列表顶部会显示提示，下拉刷新可重试网页投稿。App 接口按游标继续加载，不提供数字跳页。已指定分区、特殊类型、最多收藏或跳页时保留原条件。

**评论规则**支持正文和昵称或数字 UID 两组包含匹配，任意一项命中就会处理。每行一个词，也可用中英文逗号分隔。英文忽略大小写，符号按字面匹配。完全隐藏会一起收起主评论的回复预览。灰化保留阅读、回复和图片操作。修改后刷新列表可找回之前已被隐藏的条目。黑名单、正则过滤和带货等已有过滤仍然直接隐藏。普通设置备份包含自定义关键词，请注意分享范围。

**通知**默认关闭。开启后由 Android 系统定期安排后台联网检查，关注更新使用主账号，首页推荐沿用推荐账号。首次检查只建立关注进度，之后提醒新视频，也可包含图文和转发。每次最多提醒 3 条关注更新，推荐最多 1 条，可设置 3、6、12 或 24 小时的间隔。两类通知共享去重记录。点击通知打开对应视频或动态。系统授权、通知开关与检查记录保存在本机。

ColorOS 可在通知中心显示这两类通知。当前版本未接入 OPPO PUSH 云端通道。实际检查时间受系统调度、网络和省电策略影响，停留在后台很久时可能延迟或错过更新。回到应用时会检查是否错过了检查周期，必要时补查一次。ColorOS 可在应用电池管理中允许后台活动。如果使用 Thanox 等后台管理工具，需允许 PiliPower 后台启动。强行停止后需手动打开应用。可以点「发送测试通知」检查系统权限，再点「立即检查」查看接口状态。关闭两类通知会取消周期任务。

**扫码授权**只识别受支持的哔哩哔哩登录地址，不打开二维码中的任意链接。照片留在本机处理，授权请求只发至哔哩哔哩账户服务。缺少授权所需信息时请先使用扫码方式登录 PiliPower。若服务端要求额外身份验证，请使用哔哩哔哩官方客户端完成。请勿扫描他人发来的登录二维码。

## 参考的上游改动与许可

本版基于手机端现有架构适配下列 PiliPlus 提案。表中版本为审阅时的提案提交，感谢原作者。

| 提案与贡献者 | 在 PiliPower 中的处理 |
| --- | --- |
| [#2476](https://github.com/bggRGjQaUbCoE/PiliPlus/pull/2476) · Meteor-3 · `fec815c40a` | 在线与离线点播按 15 秒分组，同文弹幕可按人数统计。保留原有过滤、自发弹幕及完整列表。 |
| [#3414](https://github.com/bggRGjQaUbCoE/PiliPlus/pull/3414) · zidou-kiyn · `7ba05f62a1` | 从音视频地址、嵌套链接和播放列表中提取最早失效时间，在续播、跳转等时机提前 30 秒检查。 |
| [#3745](https://github.com/bggRGjQaUbCoE/PiliPlus/pull/3745) · milk2715093695 · `e8b9ffaa4d` | 将重新取流整合进现有播放器恢复流程，保留播放位置、暂停、倍速、字幕和手动选择，切集后丢弃过时结果。 |
| [#2801](https://github.com/bggRGjQaUbCoE/PiliPlus/pull/2801) · yescomputer · `40b477d5a6` | 直播弹幕在独立 Dart isolate 中按序解压、解析和校验，限制解压大小和嵌套深度。 |
| [#3588](https://github.com/bggRGjQaUbCoE/PiliPlus/pull/3588) · azkbzxf · `5ee0e2a3e4` | 补齐全部关注列表的未读圆点，额外实现 Android 通知、去重和账号隔离。 |

扫码登录的接口流程参考 [susulqx 的 #3376](https://github.com/bggRGjQaUbCoE/PiliPlus/pull/3376)。本项目独立实现了二维码来源校验、相机、相册和确认页，未引入该提案中的设备指纹功能。PiliPlus 相关代码继续按 [GPL v3](LICENSE) 分发。二维码识别使用 [ZXing Core 3.5.4](https://github.com/zxing/zxing/tree/zxing-3.5.4)，许可与附带声明见 [ZXing 许可文件](assets/licenses/zxing.txt)。

## 主要改动

| 模块 | 处理 |
| --- | --- |
| 点播 | 校验可用音视频轨，保留签名地址和多段时间线。播放停滞时有界重试，可手动重新取流。离开页面时取消旧请求。 |
| 直播 | 过滤不可用的流和线路，按协议、格式和编码选择可用组合。快速切换画质时使旧请求失效。 |
| 弹幕与字幕 | 分段缓存、时间补偿、轨道释放、过期结果隔离。处理字幕时间、编码和快速切集。 |
| 缓存 | 校验断点、文件长度和返回内容。按分集持久化任务，失败项可单独重试。 |
| 空降助手 | 校验片段边界，处理重叠区间、音量恢复及不同分集的草稿。 |
| 账号与网络 | 按账号隔离历史暂停状态和弹幕规则。防止旧请求写回已退出的账号。限制自动重试范围。 |
| 配置 | 导入前检查两组设置，写入失败时尝试恢复原值。对旧版枚举、失效导航项和数值类型提供兼容处理。 |

## 点播起播和线路恢复

音视频可能来自不同节点。若详情能打开、播放器停在 0%，可先在「设置 → 音视频设置 → CDN 设置」选择「备用URL」，保持清晰度、音质和解码格式不变，然后重新打开同一视频。若仍无法起播，恢复原有线路后单独改变首选解码格式，方便区分影响因素。

播放器仍会先尝试用户选中的线路。网络打开失败时，按视频和音频分别检查有限个备用地址，优先替换失败的一轨。已验证正常的轨道可以继续使用。若两轨都未读取到数据，优先组合已有响应的备选地址。音视频已有可用组合时会提前结束等待。能辨认失败轨道时，重试提示会注明音频或视频线路。切换不改写用户的 CDN 偏好。正式包在正常起播时不会另发探测请求。线路恢复最多两次，持续播放 10 秒后重置次数。过期地址另由取流逻辑更新，不能保证每条线路或所有视频均能成功。

## 弹幕和视频恢复

以 PiliPlus TV 的 `aa4daca30ae8fdf8322074e1a6d37e2705144891` 为参考基线，对照 DM v4 参考包。保留手机的 MPV 音视频管线。Android 使用原生绘制线程和独立的动画时钟，窗口内用 Texture，全屏且无遮挡时可用独立的透明 SurfaceView。控制栏只改变明暗，不重新分配轨道。Android 16 的 raphael / qcom 组合因系统字体栅格化崩溃，和原生初始化失败时一样，自动使用 Flutter 弹幕。诊断文件中的 `renderer=canvas` 行统计 Flutter 动画时钟和轨道事件，需直接查看。脚本弹幕及其他平台继续走 Flutter 路径。

调整显示范围后，原有滚动弹幕继续离场，新弹幕只进入新范围。拖动进度、切换视频、主动屏蔽或关闭弹幕会清理旧内容。手动暂停、缓冲和路由覆盖分别控制暂停状态。

在线弹幕先请求移动端 gRPC。等待满 4 秒仍无结果才切换到 Web WBI 接口，两个请求共用 10 秒预算。合法的空分段和关闭状态保留，不把损坏的响应记为空分段。离线文件仍在本地读取。网络账号变化或离开页面后，旧请求结果失效。

Android 在线点播读取视频纹理时间戳，每秒最多一次。视频时间戳没有变化、音频进度推进或有足够缓冲时，首帧和后续停滞的观察时间分别为 10 秒和 8 秒。缺少有效探针时不按黑屏切换编码。一次播放最多自动恢复画面两次。手选编码不被替换，字幕、音轨与最后确认的播放位置随恢复保留。连续出画约 10 秒后可短暂记住成功编码，限同一分集、画质和解码方式，最多保存 16 项，30 分钟失效。

Android 插件来自 [media_kit_video](https://github.com/bggRGjQaUbCoE/media-kit/tree/42ad16c34cd16ddc65f99cf2135aa6b5698dfb20/media_kit_video)，本地只维护 [Android 部分](third_party/media_kit_video/android) 的帧时间读取接口，保留 [MIT 许可](third_party/media_kit_video/LICENSE)。弹幕绘制和播放器代码遵循项目及对应依赖的许可。独立的 Python 诊断脚本沿用各自文件头及 [LICENSE-MITNC](LICENSE-MITNC)，不参与应用编译。

## Windows 构建

本次构建使用 Flutter 3.50.4、Dart 3.14.4、JDK 21、Android SDK 37 和 Gradle 9.5.0。使用独立的 Flutter SDK 和依赖缓存应用上游补丁，避免影响其他项目。将 Flutter SDK 放在项目的 `.local/flutter`，配置好 Android SDK、NDK 与 Java 环境，然后在 PowerShell 中执行下列命令。

```powershell
$env:FLUTTER_ROOT = Join-Path $PWD '.local/flutter'
$env:PUB_CACHE = Join-Path $PWD '.local/pub'
$env:PATH = "$env:FLUTTER_ROOT/bin;$env:PATH"
flutter pub get
./tool/patch_mobile.ps1
dart analyze lib test third_party/canvas_danmaku/lib
./tool/test_mobile.ps1
```

打包前在本机 `android/key.properties` 中配置 `storeFile`、`storePassword`、`keyAlias` 和 `keyPassword`。签名材料不随源码分发。缺失配置时上游 Gradle 逻辑会使用调试签名。发布前应核对签名证书。

```powershell
$time = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
flutter build apk --release --no-pub --no-tree-shake-icons `
  --target-platform=android-arm,android-arm64,android-x64 `
  --build-name=2.2.6 --build-number=5715 `
  --dart-define=pili.name=2.2.6 --dart-define=pili.code=5715 `
  --dart-define=pili.hash=v2.2.6 --dart-define=pili.time=$time
```

本机离线打包使用 Gradle 的 `:app:assembleRelease` 和本机 Maven 缓存，版本参数与上面相同。Windows 测试脚本在独立临时目录运行测试，仅跳过 Windows 原生 DLL 的构建。Android 安装包保留完整原生库。

## 独立诊断包

在上方的正式构建命令中额外传入 `--dart-define=power.trace=true`，得到独立应用 `com.pilipower.app.diagnostic`。两种包可同时安装，各有自己的登录态和配置。正常构建不启用文件日志。

诊断包每次启动进程后写入 `/sdcard/Download/PiliPower-DM-*.txt`。Android 9 及以下需允许旧版共享存储读写权限，较新系统使用 MediaStore。单文件上限 4 MiB。复现时先正常播放一段，再多次唤出和隐藏控件，最后保持隐藏约 20 秒，保留对应时间的文件。记录设备型号、分段耗时、压缩方式、画布帧间隔和出入场计数，不写登录凭据、URL、视频标识或弹幕文本。

点播复现后可执行 `python tool/vod_trace.py <日志文件>`。加 `--candidates` 可查看备用线路的探测结果。仅输出允许的字段和枚举值。工具测试见 `python tool/vod_trace_test.py`。

| 诊断事件 | 如何阅读 |
| --- | --- |
| `open`、`retry`、`exhausted` | `run` 标识一次取流会话，`step` 标识第几次打开，`ms` 为该次打开经过的毫秒数。`policy` 记录硬解偏好。 |
| `rangeProbe`、`candidate` | 独立发出 `Range: bytes=0-1023` 请求，分别记录音视频、节点类别、端口、HTTP 状态、响应头和首个非空数据块的耗时。有效的 206 响应会记录从第 0 字节开始的区间终点。只跟随最多两次符合条件的 HTTPS 媒体跳转，并分别记录首次跳转状态与最终结果。未跟随的 302 仍可交由播放器处理。不会把探测结果当成 mpv 自身的响应。跳过的地址显示 `skipped`，无 HTTP 状态显示 0，无耗时显示 -1。 |
| `mpvLog`、`error`、`endFile` | mpv 实际上报的错误类别、可辨认的 HTTP 状态和结束原因。只有明确指向单条音视频地址时才标记轨道。同一个错误可同时出现在日志流和错误流。 |
| `fileLoaded`、`videoConfig`、`audioConfig`、`restart` | 文件加载、解码配置和播放启动。核对 `hw` 的实际解码方式，勿仅依据设置值判断。 |
| `clock`、`progress`、`textureAdvanced` | 分别观察播放位置、缓冲位置和纹理时间戳变化。纹理变化采用定期采样，不能精确代表首帧显示时间。 |

- 用 `python tool/tv_dm_trace.py --timeline <日志文件>` 汇总间隔、抢占和分段情况。正常连续播放期间，`scrollIn` 应等于 `active + exited + removed`。主动拖动时依照 `clear removedNow` 区分预期清除。
- `player state` 的 1 到 6 依次记录视频纹理采样、确认停滞、开始恢复、恢复次数用尽、缓冲变化、控件变化。`ptsMs` 是纹理时间戳转换得到的毫秒值，不能作为视频播放进度。
- `python tool/tv_dm_trace_test.py` 验证解析器。`tool/tv_danmaku_motion.py` 可逐帧跟踪一条滚动弹幕，需要 NumPy、ffmpeg 和 ffprobe。坐标参数和示例见脚本文件头。

## 回归重点

Android 16 上报告为 raphael / qcom 的特定组合使用 Flutter 弹幕。该路径日志中的 `renderer=canvas` 表示 Flutter 时钟回调，不能当作屏幕呈现帧率。`rejected` 表示在第一次绘制前因无法安排轨道而撤销的新项，不计入 `scrollIn` 或 `removed`。分析脚本用层号 -1 标记这一组数据。原生路径中的 `direct` 是直接绘制到 SurfaceView 的帧数。

切换视频后检查声音、字幕和弹幕是否跟随当前分集。手动暂停后等待超过播放恢复超时时间，确认不会自行播放。缓存同一分集时核对是否只生成一条任务。对直播长时间缓冲、不同账号、不同硬件解码器及低性能设备的表现，需要分别验证。
