# PiliPower

[![Release](https://img.shields.io/github/v/release/ertcm/PiliPower)](https://github.com/ertcm/PiliPower/releases/latest) [![Downloads](https://img.shields.io/github/downloads/ertcm/PiliPower/total)](https://github.com/ertcm/PiliPower/releases) [![Android](https://img.shields.io/badge/Android-7.0%2B-3ddc84)](PILIPOWER.md) [![License](https://img.shields.io/badge/License-GPLv3-blue)](LICENSE)

PiliPower 是基于 [PiliPlus 手机版](https://github.com/bggRGjQaUbCoE/PiliPlus/tree/8800b6e05) 的非官方 Android 下游项目，沿用触屏交互与 MPV 播放器，移植了 [PiliPlus TV](https://github.com/ertcm/PiliPlus/tree/android-tv) 的部分播放器和弹幕优化。感谢上游作者、贡献者和第三方库维护者。本项目与哔哩哔哩官方无关联。

**[下载最新 APK](https://github.com/ertcm/PiliPower/releases/latest)** · [反馈问题](https://github.com/ertcm/PiliPower/issues/new/choose) · [参与开发](CONTRIBUTING.md) · [构建与依赖说明](PILIPOWER.md)

## 安装与更新

Android 7.0 及以上，通用 APK 包含 arm64-v8a、armeabi-v7a 和 x86_64。包名 `com.pilipower.app`，可与原版及电视版共存。

**[2.3.3 更新说明](https://github.com/ertcm/PiliPower/releases/tag/v2.3.3)** · [完整更新记录](CHANGELOG.md)

- **推荐页** 点 UP 主名字进主页，点封面或标题进视频。普通视频卡片增加投稿日期，可在「外观设置」调整卡片间距。
- **合集** 在简介中切换上一集、下一集，点合集名选集。「播放器设置 → 合集播完自动切换下一集」可选择跟随播放顺序、播完本集停止或自动播放下一集。
- **弹幕** 在「弹幕设置 → 弹幕发送预设」保存常用的位置、字号和颜色。也可以在发送面板直接点「设为默认」。修复部分横竖屏、暂停和满轨场景下本人弹幕不显示的问题。
- **评论与动态** 在「评论设置」开启本地推广评论折叠。投票可选择只隐藏卡片或屏蔽整条内容。

[2.3.2 特别关注、评论与扫码修复](https://github.com/ertcm/PiliPower/releases/tag/v2.3.2) · [2.3.1 通知与更新说明](https://github.com/ertcm/PiliPower/releases/tag/v2.3.1) · [2.3.0 评论过滤指南](PILIPOWER.md#ai-评论过滤) · [设置入口、通知限制和上游贡献](PILIPOWER.md#226-的使用入口)

## 和 PiliPlus 手机版有什么区别？

以下对照 [PiliPlus 8800b6e05](https://github.com/bggRGjQaUbCoE/PiliPlus/tree/8800b6e05) 与 PiliPower 2.3.3。上游后续版本可能已有相似改进。PiliPower 保留了原版的手机触屏界面、MPV 播放器、账号体系和视频详情页。以下是这个下游版本累积的改动。

| 场景 | 原版基础 | PiliPower 的改进 |
| --- | --- | --- |
| 视频一直转圈、有声音但画面停住 | MPV 播放，提供画质、编码及软硬解设置 | 区分手机支持的编码和可用硬解，自动模式下跳过不支持的硬解尝试。「播放信息」可查看实际解码方式。通过视频纹理时间戳识别停帧。首帧迟迟未出或缓冲充足但画面停滞时，尝试重新取流或切换兼容编码。画面恢复最多尝试两次，尽量保留进度、字幕和手动选择。 |
| 视频停在 0%，点重试仍然失败 | 选择基础 URL 或备用 URL | 音频和视频分轨检查。遇到打开失败时，尽量保留正常轨道，自动尝试可用的备选地址。详见[线路恢复和排查](PILIPOWER.md#点播起播和线路恢复)。 |
| 长时间暂停后播放或拖动 | 过期地址在重新连接时可能无法继续取流 | 检查音视频链接有效期，必要时重新获取地址，保留进度和播放状态，切集后忽略旧结果。 |
| 找早期投稿与评论 | 投稿支持最新发布、最多播放等顺序，评论支持时间和热度排序 | 投稿可选「最旧发布」，从最早的作品开始浏览。主评论和楼中楼可分别选择最新、最热或最旧，并记住各自的默认设置。 |
| 分享评论和动态 | 生成图片后调用系统分享 | 连续分享时，每张图片独立保留。Android 10 及以上还能选择「保存并分享」。详见[图片分享与排查](PILIPOWER.md#图片分享与排查)。 |
| 评论关键词屏蔽 | 黑名单和正则过滤 | 按正文、昵称或 UID 的部分文字匹配。可完全隐藏或保留灰化评论，长按评论能快速添加规则。 |
| AI 评论过滤 | 沿用已有屏蔽机制 | B 站主页提示、评论生成标签和本地 AI 人设识别可分别开关。可按 UID 核对依据并试算短评。支持鱼灾识别、模板句式、可选本地模型及共享 UID 名单。模型可单独下载、导入、验证或卸载。默认关闭，启用后可选择标记、灰化、折叠、隐藏并留提示或完全隐藏。长按可纠正误判。 |
| 关注和推荐 | 应用内查看更新 | 全部关注列表补齐未读圆点。Android 可分别开启 UP 更新和推荐视频通知，由系统定期安排检查。 |
| 辅助其他设备登录 | 提供登录本机的二维码 | Android「我的 → 扫一扫」支持相机和相册识别，明确确认后辅助网页登录和电视端登录。 |
| 弹幕合并与直播 | 按分段合并相同内容，直播同步解压 | 点播按 15 秒分组，可按人数计数。直播压缩消息在后台解析，保留消息顺序。 |
| 同一视频再次打开 | 按播放偏好选流 | 编码切换后持续正常出画才记住可用方案。同分集、画质和解码配置下，30 分钟内可复用，减少反复试错。 |
| 显示播放控件时弹幕卡顿 | Flutter 画布绘制弹幕 | 普通弹幕可由 Android 独立线程绘制，全屏时可直接使用 SurfaceView。反复开关控件时复用渲染层。高级弹幕和部分兼容设备保留 Flutter 绘制。 |
| 滚动弹幕中途消失 | 按轨道安排滚动和固定弹幕 | 固定弹幕入场时优先找空轨道。缩小显示范围后，已入场的滚动弹幕可以继续离场，后续弹幕按新范围排列。缓冲和手动暂停分别处理。 |
| 某段视频突然没有弹幕 | 使用移动端 gRPC 分段接口 | 主请求失败或等待达到 4 秒时尝试 Web WBI 接口，共用 10 秒预算。损坏的响应不会当作正常空段缓存，失败后可以重试。 |
| 直播切画质、切线路 | 提供多种直播流和画质 | 校验协议、编码和线路，处理带查询参数的播放地址，快速切换时忽略旧请求返回的结果。 |
| 离线缓存 | 支持分集下载和断点续传 | 连点同一分集时拦截重复任务，检查断点和文件长度，失败的分集可单独重试。 |
| 空降助手与账号切换 | 支持跳过片段、静音和多账号 | 处理重叠片段、静音结束后的音量恢复和分集草稿，隔离不同账号的历史暂停状态与弹幕规则。 |
| 坚果云备份 | 从 PiliPlus 目录读写原版设置 | 可以直接读取原版设置，也可以恢复自己的备份。上传只写入 PiliPower 目录。导入前校验配置，写入失败时尝试回滚。 |

**使用边界**　设备声明支持某种编码仍可能实际解码失败。画面时间戳持续推进的纯黑画面无法由当前检测方法识别。高密度弹幕或低性能设备仍可能出现慢帧。本项目不提供额外会员权益。

## 从哪个版本升级？

- **正在使用原版 PiliPlus**　两个应用包名不同。安装后可继续保留原版，单独登录 PiliPower，再按下方说明迁移设置。设置备份不迁移登录凭据和离线视频。
- **已安装同签名的 PiliPower 2.2.3 或更早版本**　下载本次 APK 直接覆盖安装，无需卸载或重新导入设置。2.2.4 起可在「关于」检查本仓库的正式更新。
- **已经使用 2.2.3 的坚果云恢复功能**　原版设置迁移在 2.2.3 已经可用。2.2.4 主要补充页面说明，并接入独立的项目地址、意见反馈和版本更新。

## 从 PiliPlus 的坚果云备份恢复设置

1. 先在 PiliPlus 中备份设置。建议在 PiliPower 的「关于 → 导入/导出设置」中另存当前设置。
2. 打开 PiliPower 的「设置 → WebDAV 设置」，填写 `https://dav.jianguoyun.com/dav/`、坚果云账号和应用密码。
3. 如果原版备份在 `/PiliPlus/piliplus_settings_phone.json`，**路径填 `/`**。自定义路径填写 PiliPlus 文件夹的上级目录。
4. 点击「从 PiliPlus 恢复设置」，核对文件名和设置数量，确认后重启应用。恢复会替换设置和视频配置，保留登录态、本机设备标识和 WebDAV 配置。

原版备份只读。点击「备份设置」会写入独立的 PiliPower 目录。请勿在公开反馈中上传个人备份或应用密码。

## 参与和许可

欢迎提交 Issue 和 Pull Request。应用沿用 [GPL v3](LICENSE)。仅[逐文件清单](LICENSING.md)列出的独立工具、文档及模板采用 [MITNC 1.0](LICENSE-MITNC)（MIT + NO CLAUDE）。该限制不适用于应用、APK、第三方依赖或用户提交的内容。第三方代码保留各自的版权与许可，详见 [canvas_danmaku](third_party/canvas_danmaku/LICENSE) 和 [media_kit_video](third_party/media_kit_video/LICENSE)。评论过滤集成的项目、模型来源与许可见[说明](PILIPOWER.md#评论过滤来源与许可)、[过滤组件声明](assets/licenses/reply_filter.txt)和 [ONNX Runtime 声明](assets/licenses/onnxruntime.txt)。请遵守服务条款和内容授权。
