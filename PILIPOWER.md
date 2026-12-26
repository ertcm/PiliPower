# PiliPower 手机版

PiliPower 2.2.4 基于 [PiliPlus 手机版 8800b6e05](https://github.com/bggRGjQaUbCoE/PiliPlus/tree/8800b6e05)。它保留手机端的触屏操作、MPV 播放器、账号体系和视频详情页，移植了 [PiliPlus TV 的部分共享修复](https://github.com/ertcm/PiliPlus/tree/android-tv)，针对手机播放生命周期单独处理。原项目许可见 [GPL v3](LICENSE)。本地维护的弹幕渲染器及来源见 [canvas_danmaku](third_party/canvas_danmaku/README.md)。

## 安装与迁移

- Android 应用名为 PiliPower，包名为 `com.pilipower.app`，可以与上游手机版和电视版并存。三架构通用包覆盖 ARM64、ARMv7 和 x86_64，最低 Android 7.0。
- 首次启动使用独立数据目录。可在“关于”页导入上游设置。普通备份省略账号凭据。完整备份包含可用于登录的明文数据，请勿分享或上传。WebDAV 连接信息和本机设备标识保留在各自设备上。
- 项目地址和正式更新源为 [ertcm/PiliPower](https://github.com/ertcm/PiliPower)。
- 原生类命名空间和 Dart 包名保留原值，供 JNI 绑定和现有导入路径使用。后续覆盖安装须使用同一签名。

## WebDAV 恢复

在「设置 → WebDAV 设置」填写服务器地址、用户名、应用密码和备份文件夹的上级路径。若原版目录在根目录，路径填 `/`。可直接点「从 PiliPlus 恢复设置」，也可点右下角保存配置供下次使用。确认文件路径和设置数量后再恢复，重启应用使全部设置生效。原版文件只读，上传始终使用 PiliPower 目录。

| 操作 | 根目录下的手机备份路径 |
| --- | --- |
| 从 PiliPlus 恢复设置 | `/PiliPlus/piliplus_settings_phone.json` |
| 备份设置、恢复 PiliPower | `/PiliPower/pilipower_settings_phone.json` |

平板和桌面分别使用 `pad` 和 `desktop` 后缀。恢复前可从「关于 → 导入/导出设置」留一份本地副本。空的视频配置会替换原有的视频设置。登录状态和本机 WebDAV 配置保留。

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

## 弹幕和视频恢复

以 PiliPlus TV 的 `aa4daca30ae8fdf8322074e1a6d37e2705144891` 为参考基线，对照 DM v4 参考包。保留手机的 MPV 音视频管线。Android 使用原生绘制线程和独立的动画时钟，窗口内用 Texture，全屏且无遮挡时可用独立的透明 SurfaceView。控制栏只改变明暗，不重新分配轨道。Android 16 的 raphael / qcom 组合因系统字体栅格化崩溃，和原生初始化失败时一样，自动使用 Flutter 弹幕。诊断文件中的 `renderer=canvas` 行统计 Flutter 动画时钟和轨道事件，需直接查看。脚本弹幕及其他平台继续走 Flutter 路径。

调整显示范围后，原有滚动弹幕继续离场，新弹幕只进入新范围。拖动进度、切换视频、主动屏蔽或关闭弹幕会清理旧内容。手动暂停、缓冲和路由覆盖分别控制暂停状态。

在线弹幕先请求移动端 gRPC。等待满 4 秒仍无结果才切换到 Web WBI 接口，两个请求共用 10 秒预算。合法的空分段和关闭状态保留，不把损坏的响应记为空分段。离线文件仍在本地读取。网络账号变化或离开页面后，旧请求结果失效。

Android 在线点播读取视频纹理时间戳，每秒最多一次。视频时间戳没有变化、音频进度推进或有足够缓冲时，首帧和后续停滞的观察时间分别为 10 秒和 8 秒。缺少有效探针时不按黑屏切换编码。一次播放最多自动恢复画面两次。手选编码不被替换，字幕、音轨与最后确认的播放位置随恢复保留。连续出画约 10 秒后可短暂记住成功编码，限同一分集、画质和解码方式，最多保存 16 项，30 分钟失效。

Android 插件来自 [media_kit_video](https://github.com/bggRGjQaUbCoE/media-kit/tree/42ad16c34cd16ddc65f99cf2135aa6b5698dfb20/media_kit_video)，本地只维护 [Android 部分](third_party/media_kit_video/android) 的帧时间读取接口，保留 [MIT 许可](third_party/media_kit_video/LICENSE)。弹幕绘制和播放器代码遵循项目及对应依赖的许可。独立的三个 Python 诊断脚本沿用各自文件头及 [LICENSE-MITNC](LICENSE-MITNC)，不参与应用编译。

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
  --build-name=2.2.4 --build-number=5713 `
  --dart-define=pili.name=2.2.4 --dart-define=pili.code=5713 `
  --dart-define=pili.hash=v2.2.4 --dart-define=pili.time=$time
```

本机离线打包使用 Gradle 的 `:app:assembleRelease` 和本机 Maven 缓存，版本参数与上面相同。Windows 测试脚本在独立临时目录运行测试，仅跳过 Windows 原生 DLL 的构建。Android 安装包保留完整原生库。

## 独立诊断包

在上方的正式构建命令中额外传入 `--dart-define=power.trace=true`，得到独立应用 `com.pilipower.app.diagnostic`。两种包可同时安装，各有自己的登录态和配置。正常构建不启用文件日志。

诊断包每次启动进程后写入 `/sdcard/Download/PiliPower-DM-*.txt`。Android 9 及以下需允许旧版共享存储读写权限，较新系统使用 MediaStore。单文件上限 4 MiB。复现时先正常播放一段，再多次唤出和隐藏控件，最后保持隐藏约 20 秒，保留对应时间的文件。记录设备型号、分段耗时、压缩方式、画布帧间隔和出入场计数，不写登录凭据、URL、视频标识或弹幕文本。

- 用 `python tool/tv_dm_trace.py --timeline <日志文件>` 汇总间隔、抢占和分段情况。正常连续播放期间，`scrollIn` 应等于 `active + exited + removed`。主动拖动时依照 `clear removedNow` 区分预期清除。
- `player state` 的 1 到 6 依次记录视频纹理采样、确认停滞、开始恢复、恢复次数用尽、缓冲变化、控件变化。`ptsMs` 是纹理时间戳转换得到的毫秒值，不能作为视频播放进度。
- `python tool/tv_dm_trace_test.py` 验证解析器。`tool/tv_danmaku_motion.py` 可逐帧跟踪一条滚动弹幕，需要 NumPy、ffmpeg 和 ffprobe。坐标参数和示例见脚本文件头。

## 回归重点

Android 16 上报告为 raphael / qcom 的特定组合使用 Flutter 弹幕。该路径日志中的 `renderer=canvas` 表示 Flutter 时钟回调，不能当作屏幕呈现帧率。`rejected` 表示在第一次绘制前因无法安排轨道而撤销的新项，不计入 `scrollIn` 或 `removed`。分析脚本用层号 -1 标记这一组数据。原生路径中的 `direct` 是直接绘制到 SurfaceView 的帧数。

切换视频后检查声音、字幕和弹幕是否跟随当前分集。手动暂停后等待超过播放恢复超时时间，确认不会自行播放。缓存同一分集时核对是否只生成一条任务。对直播长时间缓冲、不同账号、不同硬件解码器及低性能设备的表现，需要分别验证。
