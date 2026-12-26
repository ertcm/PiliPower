# PiliPower

[![Release](https://img.shields.io/github/v/release/ertcm/PiliPower)](https://github.com/ertcm/PiliPower/releases/latest) [![Downloads](https://img.shields.io/github/downloads/ertcm/PiliPower/total)](https://github.com/ertcm/PiliPower/releases) [![Android](https://img.shields.io/badge/Android-7.0%2B-3ddc84)](PILIPOWER.md) [![License](https://img.shields.io/badge/License-GPLv3-blue)](LICENSE)

PiliPower 是基于 [PiliPlus 手机版](https://github.com/bggRGjQaUbCoE/PiliPlus/tree/8800b6e05) 的非官方 Android 下游项目，沿用触屏交互与 MPV 播放器，移植了 [PiliPlus TV](https://github.com/ertcm/PiliPlus/tree/android-tv) 的部分播放器和弹幕优化。感谢上游作者、贡献者和第三方库维护者。本项目与哔哩哔哩官方无关联。

**[下载最新 APK](https://github.com/ertcm/PiliPower/releases/latest)** · [反馈问题](https://github.com/ertcm/PiliPower/issues/new/choose) · [参与开发](CONTRIBUTING.md) · [构建与依赖说明](PILIPOWER.md)

## 安装与更新

Android 7.0 及以上，通用 APK 包含 arm64-v8a、armeabi-v7a 和 x86_64。包名 `com.pilipower.app`，可与原版及电视版共存。首次使用请单独登录。旧版 2.2.3 及更早的本地构建需要手动安装一次新版，此后可在「关于」检查本仓库的正式更新。

## 从 PiliPlus 的坚果云备份恢复设置

1. 先在 PiliPlus 中备份设置。建议在 PiliPower 的「关于 → 导入/导出设置」中另存当前设置。
2. 打开 PiliPower 的「设置 → WebDAV 设置」，填写 `https://dav.jianguoyun.com/dav/`、坚果云账号和应用密码。
3. 如果原版备份在 `/PiliPlus/piliplus_settings_phone.json`，**路径填 `/`**。自定义路径填写 PiliPlus 文件夹的上级目录。
4. 点击「从 PiliPlus 恢复设置」，核对文件名和设置数量，确认后重启应用。恢复会替换设置和视频配置，保留登录态、本机设备标识和 WebDAV 配置。

原版备份只读。点击「备份设置」会写入独立的 PiliPower 目录。请勿在公开反馈中上传个人备份或应用密码。

## 主要改动

- 播放器检测解码能力和画面停滞，限制自动重试次数，恢复播放时保留进度和字幕。
- Android 原生弹幕独立调度，固定弹幕与滚动弹幕分配轨道，部分设备回退到 Flutter 绘制。低性能设备仍可能出现慢帧。
- 弹幕分段优先使用移动端接口，等待 4 秒后可切换 Web 接口，主备共享 10 秒预算。
- 改进离线重复任务检查、直播线路选择和手动暂停后的进度同步。

## 参与和许可

欢迎提交 Issue 和 Pull Request。应用沿用 [GPL v3](LICENSE)。独立诊断工具按文件头的 [MITNC](LICENSE-MITNC) 授权。第三方代码保留各自的版权与许可，详见 [canvas_danmaku](third_party/canvas_danmaku/LICENSE) 和 [media_kit_video](third_party/media_kit_video/LICENSE)。请遵守服务条款和内容授权。
