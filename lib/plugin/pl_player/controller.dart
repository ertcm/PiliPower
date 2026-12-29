import 'dart:async' show Completer, StreamSubscription, Timer, unawaited;
import 'dart:convert' show ascii;
import 'dart:io' show Platform;
import 'dart:math' show max, min;

import 'package:PiliPlus/common/assets.dart';
import 'package:PiliPlus/http/browser_ua.dart';
import 'package:PiliPlus/http/constants.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/http/video.dart';
import 'package:PiliPlus/models/common/account_type.dart';
import 'package:PiliPlus/models/common/audio_normalization.dart';
import 'package:PiliPlus/models/common/super_resolution_type.dart';
import 'package:PiliPlus/models/common/video/video_type.dart';
import 'package:PiliPlus/models/user/danmaku_rule.dart';
import 'package:PiliPlus/models/video/play/url.dart';
import 'package:PiliPlus/models_new/video/video_shot/data.dart';
import 'package:PiliPlus/pages/danmaku/danmaku_model.dart';
import 'package:PiliPlus/pages/danmaku/sent_echoes.dart';
import 'package:PiliPlus/pages/sponsor_block/block_mixin.dart';
import 'package:PiliPlus/plugin/pl_player/models/data_source.dart';
import 'package:PiliPlus/plugin/pl_player/models/data_status.dart';
import 'package:PiliPlus/plugin/pl_player/models/double_tap_type.dart';
import 'package:PiliPlus/plugin/pl_player/models/duration.dart';
import 'package:PiliPlus/plugin/pl_player/models/fullscreen_mode.dart';
import 'package:PiliPlus/plugin/pl_player/models/heart_beat_type.dart';
import 'package:PiliPlus/plugin/pl_player/models/play_repeat.dart';
import 'package:PiliPlus/plugin/pl_player/models/play_status.dart';
import 'package:PiliPlus/plugin/pl_player/models/video_fit_type.dart';
import 'package:PiliPlus/plugin/pl_player/preview_cache.dart';
import 'package:PiliPlus/plugin/pl_player/utils/danmaku_options.dart';
import 'package:PiliPlus/plugin/pl_player/utils/playback_wakelock.dart';
import 'package:PiliPlus/plugin/pl_player/utils/fullscreen.dart';
import 'package:PiliPlus/plugin/pl_player/utils/play_url_refresh.dart';
import 'package:PiliPlus/plugin/pl_player/utils/session_buffer.dart';
import 'package:PiliPlus/plugin/pl_player/utils/track_routes.dart';
import 'package:PiliPlus/plugin/pl_player/utils/video_codecs.dart';
import 'package:PiliPlus/plugin/pl_player/utils/vod_diagnostics.dart';
import 'package:PiliPlus/plugin/pl_player/utils/playback_watchdog.dart';
import 'package:PiliPlus/plugin/pl_player/utils/frame_guard.dart';
import 'package:PiliPlus/pages/danmaku/native_danmaku.dart';
import 'package:PiliPlus/plugin/pl_player/widgets/screenshot_layout.dart';
import 'package:PiliPlus/services/service_locator.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/android/android_helper.dart';
import 'package:PiliPlus/utils/android/bindings.g.dart';
import 'package:PiliPlus/utils/asset_utils.dart';
import 'package:PiliPlus/utils/desktop/window_controller.dart';
import 'package:PiliPlus/utils/device_utils.dart';
import 'package:PiliPlus/utils/duration_utils.dart';
import 'package:PiliPlus/utils/extension/box_ext.dart';
import 'package:PiliPlus/utils/extension/native_geometry_ext.dart';
import 'package:PiliPlus/utils/extension/num_ext.dart';
import 'package:PiliPlus/utils/feed_back.dart';
import 'package:PiliPlus/utils/global_data.dart';
import 'package:PiliPlus/utils/image_utils.dart';
import 'package:PiliPlus/utils/ios/pip_helper.dart';
import 'package:PiliPlus/utils/page_utils.dart';
import 'package:PiliPlus/utils/path_utils.dart';
import 'package:PiliPlus/utils/platform_utils.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:archive/archive.dart' show getCrc32;
import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/services.dart'
    show DeviceOrientation, HapticFeedback, KeyDownEvent;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:flutter_volume_controller/flutter_volume_controller.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:native_device_orientation/native_device_orientation.dart';
import 'package:nativeapi/nativeapi.dart' as nativeapi show Size, Rectangle;
import 'package:path/path.dart' as path;
import 'package:screen_brightness_platform_interface/screen_brightness_platform_interface.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:window_manager/window_manager.dart';

typedef PlayCallback = Future<void>? Function();
typedef PlayOwner = ({String tag, Type? type});

class PlPlayerController with BlockConfigMixin, AudioNormalizationMixin {
  Player? _videoPlayerController;
  VideoController? _videoController;

  static PlPlayerController? _instance;

  PlayerStatus playerStatus = .paused;

  final Rx<DataStatus> dataStatus = Rx(.none);

  Duration? seekToPos;
  bool hasToasted = false;
  final RxBool isSeeking = false.obs;

  final RxInt position = RxInt(0);
  final RxInt seekPosition = RxInt(0);
  int get progress =>
      isSeeking.value && hoverDx == null ? seekPosition.value : position.value;

  int get positionInMilliseconds =>
      videoPlayerController?.state.position.inMilliseconds ?? 0;

  final RxInt buffered = RxInt(0);
  final _sessionBuffer = SessionBuffer();

  final RxInt duration = RxInt(0);

  int durationInMilliseconds = 0;

  void updateDuration(Duration value) {
    duration.value = value.inSeconds;
    durationInMilliseconds = value.inMilliseconds;
  }

  int _playerCount = 0;

  late double lastPlaybackSpeed = 1.0;
  final RxDouble _playbackSpeed = Pref.playSpeedDefault.obs;
  late final RxDouble _longPressSpeed = Pref.longPressSpeedDefault.obs;

  final RxDouble volume = RxDouble(
    PlatformUtils.isDesktop ? Pref.desktopVolume : 1.0,
  );
  final setSystemBrightness = Pref.setSystemBrightness;

  final RxDouble brightness = (-1.0).obs;

  final RxBool showControls = false.obs;

  final RxBool showBrightnessStatus = false.obs;

  final RxBool longPressStatus = false.obs;

  final RxBool controlsLock = false.obs;

  final RxBool isFullScreen = false.obs;
  bool isLive = false;

  bool _isVertical = false;

  final Rx<VideoFitType> videoFit = Rx(.contain);

  late final RxBool continuePlayInBackground =
      Pref.continuePlayInBackground.obs;

  bool _autoPlay = false;

  // 记录历史记录
  int? _aid;
  int? get currentAid => _aid;
  String? _bvid;
  int? cid;
  int? _epid;
  int? _seasonId;
  int? _pgcType;
  VideoType _videoType = VideoType.ugc;
  int _heartDuration = 0;
  int? width;
  int? height;

  late final tryLook = !Accounts.get(AccountType.video).isLogin && Pref.p1080;

  late DataSource dataSource;

  Timer? _timer;

  Box setting = GStorage.setting;

  // final Durations durations;

  String get bvid => _bvid!;

  /// 视频播放速度
  double get playbackSpeed => _playbackSpeed.value;

  // 长按倍速
  double get longPressSpeed => _longPressSpeed.value;

  /// [videoPlayerController] instance of Player
  Player? get videoPlayerController => _videoPlayerController;

  /// [videoController] instance of Player
  VideoController? get videoController => _videoController;

  bool isMuted = false;

  /// 听视频
  late final RxBool onlyPlayAudio = false.obs;

  /// 镜像
  late final RxBool flipX = false.obs;

  late final RxBool flipY = false.obs;

  final RxBool isBuffering = true.obs;

  /// 全屏方向
  // ignore: unnecessary_getters_setters
  bool get isVertical => _isVertical;

  set isVertical(bool value) {
    _isVertical = value;
  }

  /// 弹幕开关
  late final RxBool enableShowDanmaku = Pref.enableShowDanmaku.obs;
  late final RxBool enableShowLiveDanmaku = Pref.enableShowLiveDanmaku.obs;
  RxBool get enableShowDanmakuAdaptive =>
      isLive ? enableShowLiveDanmaku : enableShowDanmaku;

  late final bool autoPiP = Pref.autoPiP;
  bool get isPipMode =>
      (Platform.isAndroid && AndroidHelper.isPipMode) ||
      (PlatformUtils.isDesktop && isDesktopPip);
  late bool isDesktopPip = false;
  late nativeapi.Rectangle _lastWindowBounds;
  static nativeapi.Rectangle? _lastPipBounds;

  nativeapi.Rectangle _adjustPipBounds(
    nativeapi.Rectangle lastRect,
    nativeapi.Size size,
    double aspectRatio,
  ) {
    final lastSize = lastRect.size;
    final lastOrientation = lastSize.orientation;
    final orientation = size.orientation;

    if (lastOrientation != orientation) {
      final double width, height;
      switch (orientation) {
        case .portrait:
          if (lastSize.width > size.height) {
            height = min(lastSize.width, _lastWindowBounds.size.height);
            width = height * aspectRatio;
          } else {
            height = size.height;
            width = size.width;
          }
        case .landscape:
          if (lastSize.height > size.width) {
            width = lastSize.height;
            height = width / aspectRatio;
          } else {
            height = size.height;
            width = size.width;
          }
      }

      return _lastPipBounds = nativeapi.Rectangle(
        x: lastRect.x,
        y: lastRect.y,
        width: width,
        height: height,
      );
    }
    return _lastPipBounds = nativeapi.Rectangle(
      x: lastRect.x,
      y: lastRect.y,
      width: lastSize.width,
      height: lastSize.width / aspectRatio,
    );
  }

  bool updatePipBounds(Window window) {
    if (isDesktopPip) {
      _lastPipBounds = window.bounds;
      return true;
    }
    return false;
  }

  late final showWindowTitleBar = Pref.showWindowTitleBar;
  late final RxBool isAlwaysOnTop = false.obs;
  void setAlwaysOnTop(bool value, {Window? window}) {
    window ??= WindowController.instance.window;
    if (window == null) return;

    isAlwaysOnTop.value = value;
    window.isAlwaysOnTop = value;
  }

  void exitDesktopPip() {
    final window = WindowController.instance.window;
    if (window == null) return;

    isDesktopPip = false;
    isFullScreen.value = false;
    if (showWindowTitleBar) window.titleBarStyle = .normal;
    window
      ..minimumSize = DeviceUtils.desktopMinSize
      ..bounds = _lastWindowBounds
      ..aspectRatio = 0;
    setAlwaysOnTop(false, window: window);
  }

  void enterDesktopPip() {
    final window = WindowController.instance.window;
    if (window == null) return;

    if (isFullScreen.value) return;

    isDesktopPip = true;
    isFullScreen.value = true;

    _lastWindowBounds = window.bounds;

    if (showWindowTitleBar) window.titleBarStyle = .hidden;

    const shortSide = 280.0;
    const minShortSide = 160.0;
    final nativeapi.Size size;
    final nativeapi.Size minimumSize;
    final state = videoPlayerController!.state;
    int width = state.width;
    int height = state.height;
    if (width == 0) width = this.width ?? 16;
    if (height == 0) height = this.height ?? 9;
    final aspectRatio = width / height;
    if (height > width) {
      size = nativeapi.Size(width: shortSide, height: shortSide / aspectRatio);
      minimumSize = nativeapi.Size(
        width: minShortSide,
        height: minShortSide / aspectRatio,
      );
    } else {
      size = nativeapi.Size(width: shortSide * aspectRatio, height: shortSide);
      minimumSize = nativeapi.Size(
        width: minShortSide * aspectRatio,
        height: minShortSide,
      );
    }

    window.minimumSize = minimumSize;
    setAlwaysOnTop(true, window: window);
    if (_lastPipBounds != null) {
      window.bounds = _adjustPipBounds(_lastPipBounds!, size, aspectRatio);
    } else {
      window.contentSize = size;
    }
    window.aspectRatio = aspectRatio;
  }

  void toggleDesktopPip() {
    if (isDesktopPip) {
      exitDesktopPip();
    } else {
      enterDesktopPip();
    }
  }

  late bool _isAutoEnterPip = false;
  bool get isAutoEnterPip => _isAutoEnterPip;

  static bool get _isCurrVideoPage {
    final routing = Get.routing;
    if (routing.route is! GetPageRoute) {
      return false;
    }
    return _isVideoPage(routing.current);
  }

  static bool _isVideoPage(String routeName) {
    return routeName == '/videoV' || routeName == '/liveRoom';
  }

  void enterPip({bool autoEnter = false}) {
    if (videoPlayerController case NativePlayer(:final state)) {
      if (Platform.isIOS) {
        if (videoController?.id.value case final textureId?) {
          IOSPipHelper.enter(
            textureId,
            width: state.width == 0 ? width : state.width,
            height: state.height == 0 ? height : state.height,
            autoEnter: autoEnter,
            state: _iosPipState(state),
          );
        }
        return;
      }
      PageUtils.enterPip(
        autoEnter: autoEnter,
        width: state.width == 0 ? width : state.width,
        height: state.height == 0 ? height : state.height,
        isLive: isLive,
        isPlaying: playerStatus.isPlaying,
      );
    }
  }

  void _disableAutoEnterPip() {
    if (_isAutoEnterPip) {
      if (Platform.isIOS) {
        IOSPipHelper.disableAutoEnter();
      } else {
        PiliAndroidHelper.disableAutoEnterPip();
      }
    }
  }

  Map<String, Object> _iosPipState(PlayerState state, [Duration? position]) {
    return {
      'isPlaying': playerStatus.isPlaying,
      'isBuffering': isBuffering.value,
      'isLive': isLive,
      'position': (position ?? state.position).inMilliseconds,
      'duration': durationInMilliseconds,
      'speed': state.rate,
    };
  }

  void _updateIOSPip([Duration? position]) {
    if (Platform.isIOS && IOSPipHelper.needsUpdate) {
      if (_videoPlayerController case final player?) {
        IOSPipHelper.update(_iosPipState(player.state, position));
      }
    }
  }

  // 弹幕相关配置
  late final enableTapDm = PlatformUtils.isMobile && Pref.enableTapDm;
  late final enableTwoFingerDoubleTapDm =
      PlatformUtils.isMobile && Pref.enableTwoFingerDoubleTapDm;
  late RuleFilter _filters = Pref.danmakuFilterRule;
  RuleFilter get filters => _filters;
  int _filterRevision = 0;
  int get filterRevision => _filterRevision;
  set filters(RuleFilter next) {
    _filters = next;
    _filterRevision++;
  }

  // 关联弹幕控制器
  DanmakuController<DanmakuExtra>? danmakuController;
  final sentEchoes = SentEchoes();
  int _seekRevision = 0;
  int _appliedReopenSeek = -1;
  int? _trackingBeforeOpen;
  int get seekRevision => _seekRevision;
  bool showDanmaku = true;
  Set<int> dmState = <int>{};
  late final mergeDanmaku = Pref.mergeDanmaku;
  late final mergeDanmakuUsers = Pref.mergeDanmakuUsers;
  String get midHash => getCrc32(
    ascii.encode(Accounts.main.mid.toString()),
    0,
  ).toRadixString(16);
  late final RxDouble danmakuOpacity = Pref.danmakuOpacity.obs;

  late List<double> speedList = Pref.speedList;
  late bool enableAutoLongPressSpeed = Pref.enableAutoLongPressSpeed;
  late final showControlDuration = Pref.enableLongShowControl
      ? const Duration(seconds: 30)
      : const Duration(seconds: 3);
  // 字幕
  late double subtitleFontScale = Pref.subtitleFontScale;
  late double subtitleFontScaleFS = Pref.subtitleFontScaleFS;
  late int subtitlePaddingH = Pref.subtitlePaddingH;
  int? tmpSubtitlePaddingB;
  late int subtitlePaddingB = Pref.subtitlePaddingB;
  late double subtitleBgOpacity = Pref.subtitleBgOpacity;
  final bool showVipDanmaku = Pref.showVipDanmaku; // loop unswitching
  late double subtitleStrokeWidth = Pref.subtitleStrokeWidth;
  late int subtitleFontWeight = Pref.subtitleFontWeight;

  // settings
  late final showFSActionItem = Pref.showFSActionItem;
  late final enableShrinkVideoSize = Pref.enableShrinkVideoSize;
  late final darkVideoPage = Pref.darkVideoPage;
  late final enableSlideVolumeBrightness = Pref.enableSlideVolumeBrightness;
  late final enableSlideFS = Pref.enableSlideFS;
  late final enableScrollVolume = Pref.enableScrollVolume;
  late final enableDragSubtitle = Pref.enableDragSubtitle;
  late final fastForBackwardInSeconds = Pref.fastForBackwardDuration;
  late final fastForBackwardDuration = Duration(
    seconds: fastForBackwardInSeconds,
  );

  late final horizontalSeasonPanel = Pref.horizontalSeasonPanel;
  late final preInitPlayer = Pref.preInitPlayer;
  late final showRelatedVideo = Pref.showRelatedVideo;
  late final showVideoReply = Pref.showVideoReply;
  late final showBangumiReply = Pref.showBangumiReply;
  late final reverseFromFirst = Pref.reverseFromFirst;
  late final horizontalPreview = Pref.horizontalPreview;
  late final showDmChart = Pref.showDmChart;
  late final showViewPoints = Pref.showViewPoints;
  late final showFsScreenshotBtn = Pref.showFsScreenshotBtn;
  late final showFsLockBtn = Pref.showFsLockBtn;
  late final keyboardControl = Pref.keyboardControl;
  late final uiScale = Pref.uiScale;

  late final bool autoEnterFullScreen = Pref.autoEnterFullScreen;
  late final bool autoExitFullscreen = Pref.autoExitFullscreen;
  late final bool autoPlayEnable = Pref.autoPlayEnable;
  late final bool enableVerticalExpand = Pref.enableVerticalExpand;
  late final bool pipNoDanmaku = Pref.pipNoDanmaku;

  late final bool tempPlayerConf = Pref.tempPlayerConf;

  late int? cacheVideoQa = PlatformUtils.isMobile || Platform.isLinux
      ? null
      : Pref.defaultVideoQa;
  late int cacheAudioQa = Pref.defaultAudioQa;
  bool enableHeart = true;
  late final String? hwdec = Pref.enableHA ? Pref.hardwareDecoding : null;

  late final progressType = Pref.btmProgressBehavior;
  late final enableQuickDouble = Pref.enableQuickDouble;
  late final fullScreenGestureReverse = Pref.fullScreenGestureReverse;

  late final isRelative = Pref.useRelativeSlide;
  late final offset = isRelative
      ? Pref.sliderDuration / 100
      : Pref.sliderDuration * 1000;

  num get sliderScale => isRelative ? durationInMilliseconds * offset : offset;

  // 播放顺序相关
  late PlayRepeat playRepeat = Pref.playRepeat;

  TextStyle get subTitleStyle => TextStyle(
    height: 1.5,
    fontSize:
        16 * (isFullScreen.value ? subtitleFontScaleFS : subtitleFontScale),
    letterSpacing: 0.1,
    wordSpacing: 0.1,
    color: Colors.white,
    fontWeight: FontWeight.values[subtitleFontWeight],
    backgroundColor: subtitleBgOpacity == 0
        ? null
        : Colors.black.withValues(alpha: subtitleBgOpacity),
  );

  late final Rx<SubtitleViewConfiguration> subtitleConfig = getSubConfig.obs;

  SubtitleViewConfiguration get getSubConfig {
    final subTitleStyle = this.subTitleStyle;
    return SubtitleViewConfiguration(
      style: subTitleStyle,
      strokeStyle: subtitleBgOpacity == 0
          ? subTitleStyle.copyWith(
              color: null,
              background: null,
              backgroundColor: null,
              foreground: Paint()
                ..color = Colors.black
                ..style = PaintingStyle.stroke
                ..strokeWidth = subtitleStrokeWidth,
            )
          : null,
      padding: EdgeInsets.only(
        left: subtitlePaddingH.toDouble(),
        right: subtitlePaddingH.toDouble(),
        bottom: subtitlePaddingB.toDouble(),
      ),
      textScaleFactor: 1,
    );
  }

  void updateSubtitleStyle() {
    subtitleConfig.value = getSubConfig;
  }

  void onUpdatePadding(EdgeInsets padding) {
    tmpSubtitlePaddingB = null;
    subtitlePaddingB = padding.bottom.round().clamp(0, 200);
    updateSubtitleStyle();
    putSubtitleSettings();
  }

  static PlPlayerController? get instance => _instance;

  static bool instanceExists() {
    return _instance != null;
  }

  static void setPlayCallBack(
    PlayCallback? playCallBack, {
    PlayOwner? playOwner,
  }) {
    if (_playOwner != playOwner) {
      // The MPV instance is shared across routes. Invalidate the old route's
      // pending open even when no new source has reached the player yet.
      _instance?._detachSource();
    }
    _playCallBack = playCallBack;
    _playOwner = playOwner;
  }

  static PlayOwner? _playOwner;
  static PlayOwner? get playOwner => _playOwner;
  static PlayCallback? _playCallBack;

  static Future<void>? playIfExists() {
    return _playCallBack?.call();
  }

  // try to get PlayerStatus
  static PlayerStatus? getPlayerStatusIfExists() {
    return _instance?.playerStatus;
  }

  static Future<void>? pauseIfExists({
    bool notify = true,
    bool isInterrupt = false,
  }) {
    if (_instance?.playerStatus.isPlaying ?? false) {
      return _instance?.pause(notify: notify, isInterrupt: isInterrupt);
    }
    return null;
  }

  static Future<void>? seekToIfExists(Duration position) {
    return _instance?.seekTo(position);
  }

  static double? getVolumeIfExists() {
    return _instance?.volume.value;
  }

  static Future<void>? setVolumeIfExists(
    double volumeNew, {
    bool showIndicator = true,
  }) {
    return _instance?.setVolume(volumeNew, showIndicator: showIndicator);
  }

  Box video = GStorage.video;

  late final StreamSubscription<bool> _audioVisibility;
  bool _visible = true;
  bool get visible => _visible;
  set visible(bool value) {
    _visible = value;
    _syncWakeLock();
  }

  final _wakeLock = PlaybackWakeLock(
    (enabled) => WakelockPlus.toggle(enable: enabled),
  );

  void _syncWakeLock() {
    _wakeLock.update(
      visible: visible && _playerCount > 0,
      playing: playerStatus.isPlaying,
      audioOnly: onlyPlayAudio.value,
    );
  }

  DeviceOrientation? _orientation;
  late final checkIsAutoRotate = Platform.isAndroid && mode != .gravity;
  StreamSubscription<OrientationParams>? _orientationListener;

  void _stopOrientationListener() {
    _orientationListener?.cancel();
    _orientationListener = null;
  }

  void _onOrientationChanged(OrientationParams param) {
    _orientation = param.orientation;
    if (Platform.isIOS && !visible) return;
    if (controlsLock.value) return;
    final orientation = param.orientation;
    final isFullScreen = this.isFullScreen.value;
    if (checkIsAutoRotate &&
        param.isAutoRotate != true &&
        (!isFullScreen ||
            _isVertical ||
            orientation == .portraitUp ||
            orientation == .portraitDown)) {
      return;
    }
    switch (orientation) {
      case .portraitUp:
        if (!horizontalScreen && !_isVertical && isFullScreen) {
          if (!isManualFS) {
            triggerFullScreen(status: false, orientation: orientation);
          }
        } else {
          portraitUpMode();
        }
      case .portraitDown:
        if (!horizontalScreen) return;
        portraitDownMode();
      case .landscapeLeft:
        if (!horizontalScreen && !isFullScreen) {
          triggerFullScreen(orientation: orientation, isManualFS: false);
        } else {
          landscapeLeftMode();
        }
      case .landscapeRight:
        if (!horizontalScreen && !isFullScreen) {
          triggerFullScreen(orientation: orientation, isManualFS: false);
        } else {
          landscapeRightMode();
        }
    }
  }

  // 添加一个私有构造函数
  PlPlayerController._() {
    _audioVisibility = onlyPlayAudio.listen((_) => _syncWakeLock());
    if (PlatformUtils.isMobile && !DeviceUtils.isChromeOS) {
      _orientationListener = NativeDeviceOrientationPlatform.instance
          .onOrientationChanged(
            checkIsAutoRotate: checkIsAutoRotate,
            angleDegrees: Platform.isAndroid ? Pref.angleDegrees : null,
          )
          .listen(_onOrientationChanged);
    }

    if (!Accounts.heartbeat.isLogin || Pref.historyPause) {
      enableHeart = false;
    }

    if (Platform.isAndroid && autoPiP) {
      if (DeviceUtils.sdkInt < 31) {
        final func = Runnable.implement($Runnable(run: _onUserLeaveHint));
        AndroidHelper$ToDart.onUserLeaveHint = func;
        func.release();
      } else {
        _isAutoEnterPip = true;
      }
    } else if (Platform.isIOS && autoPiP && IOSPipHelper.isAvailable) {
      _isAutoEnterPip = true;
    }
  }

  void _onUserLeaveHint() {
    if (playerStatus.isPlaying && _isCurrVideoPage) {
      enterPip();
    }
  }

  // 获取实例 传参
  static PlPlayerController getInstance({bool isLive = false}) {
    // 如果实例尚未创建，则创建一个新实例
    return (_instance ??= PlPlayerController._())
      ..isLive = isLive
      .._playerCount += 1
      ..visible =
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
  }

  int _sourceRevision = 0;
  Future<void>? _opening;
  Future<void>? _reopening;
  final _lease = PlayUrlRefresh();
  bool _addressRejected = false;

  TrackRoutes? _routes;
  MediaProbe? _mediaProbe;
  VodDiagnostics? _vodTrace;
  bool _openError = false;
  bool _movedSinceOpen = false;
  final mediaFailure = ''.obs;

  void _endProbes() {
    _mediaProbe?.close();
    _mediaProbe = null;
  }

  void _releaseRoutes() {
    _routes?.close();
    _routes = null;
    _endProbes();
    _openError = false;
  }

  void _cancelLease() {
    mediaFailure.value = '';
    _releaseRoutes();
    _vodTrace?.close();
    _vodTrace = null;
    _lease.reset();
    _addressRejected = false;
  }

  // Use the transport error backoff to validate tracks in parallel.
  // A normal production open never waits for or starts extra network probes.
  void _checkRoutes(String message) {
    final network = dataSource;
    final routes = _routes;
    if (isLive ||
        network is! NetworkSource ||
        routes == null ||
        !_autoPlay ||
        !_recovery.active ||
        _addressRejected) {
      return;
    }
    _openError = true;
    final pair = routes.current;
    // "Failed to open edl://..." includes both and identifies neither.
    final track = TrackRoutes.failedTrack(message, pair);
    if (track == 'video' || track == 'audio') {
      mediaFailure.value = track == 'video' ? '视频线路打开失败' : '音频线路打开失败';
    } else if (mediaFailure.value.isEmpty &&
        VodLabels.problem(message) == 'timeout') {
      mediaFailure.value = '媒体连接超时';
    }
    if (network.videoBackups.isEmpty && network.audioBackups.isEmpty) return;
    if (track != null) {
      routes.reject(track == 'video' ? pair.video : pair.audio);
    }
    final probe = _mediaProbe ??= MediaProbe();
    final step = _vodTrace?.step;
    routes.prepare((url) async {
      final result = await probe(url);
      if (identical(_routes, routes) && _vodTrace?.step == step) {
        _vodTrace?.packet(
          url,
          url == network.audioSource || network.audioBackups.contains(url),
          network,
          result,
          validation: true,
        );
      }
      return result;
    }, audioOnly: onlyPlayAudio.value);
  }

  bool get _renewDue =>
      !isLive &&
      !_processing &&
      _lease.due(dataSource, force: _addressRejected);

  Media? _currentMedia;
  Duration _resumeAt = Duration.zero;
  Duration get resumePosition => _resumeAt;
  late final _recovery = PlaybackWatchdog(
    busy: () => _processing || _reopening != null,
    onRetry: (attempt) {
      if (_playerCount == 0 || _processing || _reopening != null) return;
      unawaited(_retrySource(attempt));
    },
    onExhausted: () {
      if (_playerCount == 0) return;
      _vodTrace?.exhausted();
      isBuffering.value = false;
      dataStatus.value = DataStatus.error;
      unawaited(pause());
    },
  );

  Timer? _pictureTimer;
  final _pictureClock = Stopwatch()..start();
  final _picture = FrameGuard();
  FrameRecoveryBudget? _frameBudget;
  bool Function(Duration)? _changeCodec;
  VoidCallback? _rememberCodec;
  VoidCallback? _onReopened;
  int _pictureEpoch = 0;
  void _trace(int state, [int? stamp]) {
    if (TvNativeDanmaku.tracing) {
      TvNativeDanmaku.playback(
        state,
        isBuffering.value,
        showControls.value,
        stamp,
      );
    }
  }

  void _stopPicture() {
    _pictureTimer?.cancel();
    _pictureTimer = null;
    _pictureEpoch++;
    _picture.reset(_resumeAt.inMilliseconds);
  }

  void _watchPicture() {
    _stopPicture();
    if (!Platform.isAndroid || isLive || isFileSource || _frameBudget == null) {
      return;
    }
    final epoch = _pictureEpoch;
    _pictureTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      unawaited(_inspectPicture(epoch));
    });
  }

  Future<void> _inspectPicture(int epoch) async {
    final player = _videoPlayerController;
    if (player == null || epoch != _pictureEpoch) return;
    bool monitoring() =>
        _playerCount > 0 &&
        _recovery.active &&
        !_processing &&
        _reopening == null &&
        !isSeeking.value &&
        _autoPlay &&
        !onlyPlayAudio.value &&
        (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed ||
            isPipMode);
    if (!monitoring()) {
      _picture.reset(_resumeAt.inMilliseconds);
      return;
    }
    final stamp = await FrameGuard.read(player.handle);
    if (epoch != _pictureEpoch || !monitoring()) return;
    final pos = player.state.position.inMilliseconds;
    _trace(1, stamp == null ? null : stamp ~/ 1000000);
    _vodTrace?.tick(
      pos,
      player.state.buffer.inMilliseconds,
      stamp,
      isBuffering.value,
    );
    final stalled = _picture.sample(
      now: _pictureClock.elapsedMilliseconds,
      stamp: stamp,
      position: pos,
      ahead: player.state.buffer.inMilliseconds - pos,
      buffering: isBuffering.value,
    );
    if (_picture.stable) {
      _rememberCodec?.call();
      _rememberCodec = null;
    }
    if (!stalled) return;
    _trace(2);
    _resumeAt = Duration(milliseconds: _picture.confirmed);
    position.value = _resumeAt.inSeconds;
    if (!_frameBudget!.take()) {
      _trace(4);
      dataStatus.value = DataStatus.error;
      await pause();
      return;
    }
    _trace(3);
    _vodTrace?.retry(1, 'frame');
    if (_changeCodec?.call(_resumeAt) == true) return;
    await _retrySource(1);
  }

  void _detachSource() {
    _sessionBuffer.reset();
    _cancelLease();
    _stopPicture();
    _changeCodec = null;
    _rememberCodec = _onReopened = null;
    _frameBudget = null;
    _sourceRevision++;
    _autoPlay = false;
    _recovery.stop();
    _currentMedia = null;
  }

  bool _processing = false;
  bool get processing => _processing;

  // offline
  bool get isFileSource => dataSource is FileSource;

  // 初始化资源
  Future<void> setDataSource(
    DataSource dataSource, {
    bool isLive = false,
    bool autoplay = true,
    // 初始化播放位置
    Duration? seekTo,
    // 初始化播放速度
    double speed = 1.0,
    int? width,
    int? height,
    Duration? duration,
    // 方向
    bool? isVertical,
    // 记录历史记录
    int? aid,
    String? bvid,
    int? cid,
    int? epid,
    int? seasonId,
    int? pgcType,
    VideoType? videoType,
    VoidCallback? onInit,
    FrameRecoveryBudget? frameBudget,
    bool Function(Duration)? changeCodec,
    VoidCallback? rememberCodec,
    Volume? volume,
    bool autoFullScreenFlag = false,
    int? rotate,
  }) async {
    // Serialize operations on the shared native player. Skip queued requests
    // superseded by a newer episode or quality selection before they open.
    _cancelLease();
    _stopPicture();
    _frameBudget = frameBudget;
    _changeCodec = changeCodec;
    _rememberCodec = rememberCodec;
    _onReopened = onInit;
    _autoPlay = autoplay;
    final revision = ++_sourceRevision;
    bool current() => _playerCount > 0 && revision == _sourceRevision;
    final previous = _opening ?? _reopening;
    final done = Completer<void>();
    _opening = done.future;
    _processing = true;
    _recovery.stop();
    try {
      if (previous != null) await previous;
      if (!current()) return;
      _currentMedia = null;
      _resumeAt = seekTo ?? Duration.zero;
      _seekRevision++;
      this.isLive = isLive;
      _videoType = videoType ?? VideoType.ugc;
      this.width = width;
      this.height = height;
      this.dataSource = dataSource;
      // 初始化数据加载状态
      dataStatus.value = DataStatus.loading;
      // 初始化全屏方向
      _isVertical = isVertical ?? false;
      _aid = aid;
      _bvid = bvid;
      if (this.cid != cid || isLive) sentEchoes.clear();
      this.cid = cid;
      _epid = epid;
      _seasonId = seasonId;
      _pgcType = pgcType;

      if (showSeekPreview) {
        _clearPreview();
      }
      cancelLongPressTimer();
      if (_videoPlayerController != null &&
          _videoPlayerController!.state.playing) {
        await pause(notify: false);
      }

      if (!current()) return;
      await _createVideoController(dataSource, seekTo, volume, rotate, current);
      if (!current()) return;
      updateDuration(duration ?? _videoPlayerController!.state.duration);
      position.value = buffered.value = seekTo?.inSeconds ?? 0;

      dataStatus.value = .loaded;

      if (_autoPlay && autoFullScreenFlag && autoEnterFullScreen) {
        triggerFullScreen(status: true);
      }

      await _initializePlayer(current);
      if (current()) onInit?.call();
    } catch (err, stackTrace) {
      if (!current()) return;
      _vodTrace?.command(false);
      _recovery.stop();
      isBuffering.value = false;
      dataStatus.value = DataStatus.error;
      SmartDialog.showToast(isFileSource ? '本地视频打开失败，请检查缓存' : '播放初始化失败，请重试');
      if (kDebugMode) {
        debugPrint(stackTrace.toString());
        debugPrint('plPlayer: ${err.runtimeType}');
      }
    } finally {
      if (identical(_opening, done.future)) {
        _processing = false;
        _opening = null;
      }
      done.complete();
    }
  }

  String? shadersDirPath;
  Future<String> get copyShadersToExternalDirectory async {
    if (shadersDirPath != null) {
      return shadersDirPath!;
    }

    return shadersDirPath = await AssetUtils.getOrCopy(
      'assets/shaders',
      Assets.mpvAnime4KShaders.followedBy(Assets.mpvAnime4KShadersLite),
      path.join(appSupportDirPath, 'anime_shaders'),
    );
  }

  late final isAnim = _pgcType == 1 || _pgcType == 4;
  late final Rx<SuperResolutionType> superResolutionType =
      (isAnim ? Pref.superResolutionType : SuperResolutionType.disable).obs;
  Future<void> setShader([SuperResolutionType? type, NativePlayer? pp]) async {
    if (type == null) {
      type = superResolutionType.value;
    } else {
      superResolutionType.value = type;
      if (isAnim && !tempPlayerConf) {
        setting.put(SettingBoxKey.superResolutionType, type.index);
      }
    }
    pp ??= _videoPlayerController!;
    switch (type) {
      case SuperResolutionType.disable:
        return pp.command(const ['change-list', 'glsl-shaders', 'clr', '']);
      case SuperResolutionType.efficiency:
        return pp.command([
          'change-list',
          'glsl-shaders',
          'set',
          PathUtils.buildShadersAbsolutePath(
            await copyShadersToExternalDirectory,
            Assets.mpvAnime4KShadersLite,
          ),
        ]);
      case SuperResolutionType.quality:
        return pp.command([
          'change-list',
          'glsl-shaders',
          'set',
          PathUtils.buildShadersAbsolutePath(
            await copyShadersToExternalDirectory,
            Assets.mpvAnime4KShaders,
          ),
        ]);
    }
  }

  Future<Player> _initPlayer() async {
    assert(_videoPlayerController == null);
    if (Platform.isAndroid && hwdec != null && hwdec != 'no') {
      // VOD normally shares an already completed query. Do not add another
      // wait for late vendor services, live streams or local files.
      unawaited(tvVideoCodecs.probe());
    }
    final opt = {
      'video-sync': Pref.videoSync,
      if (Platform.isAndroid) 'ao': Pref.audioOutput,
    };
    final autosync = Pref.autosync;
    if (autosync != '0') {
      opt['autosync'] = autosync;
    }

    final player = await Player.create(
      configuration: PlayerConfiguration(
        logLevel: kDebugMode || VodDiagnostics.enabled ? .warn : .error,
        options: opt,
      ),
    );

    try {
      // >100% 的音量走 af 增益+限幅，避免直接放大 mpv volume 导致削波
      await setVolumeCapped(
        player,
        PlatformUtils.isMobile ? Pref.playerVolume / 100 : volume.value,
      );

      assert(_videoController == null);

      _videoController = await VideoController.create(
        player,
        configuration: VideoControllerConfiguration(
          enableHardwareAcceleration: hwdec != null,
          androidAttachSurfaceAfterVideoParameters: false,
          hwdec: hwdec,
        ),
      );

      if (Platform.isAndroid) {
        // Avoid sizing the surface using mpv's idle window between media loads.
        player.setProperty('force-window', 'no');
      }

      player.setMediaHeader(
        userAgent: BrowserUa.pc,
        referer: HttpString.baseUrl,
      );

      _startListeners(player);

      return player;
    } catch (_) {
      _videoController = null;
      _removeListeners();
      await player.dispose();
      rethrow;
    }
  }

  late final buffer = Pref.initBuffer(_playbackSpeed.value);
  late final liveBuffer = Pref.initLiveBuffer();

  // 配置播放器
  Future<void> _createVideoController(
    DataSource dataSource,
    Duration? seekTo,
    Volume? volume,
    int? rotate,
    bool Function() current,
  ) async {
    isBuffering.value = false;
    _heartDuration = 0;
    danmakuController?.clear();

    var player = _videoPlayerController;

    if (player == null) {
      player = await _initPlayer();
      if (_playerCount == 0) {
        _removeListeners();
        player.dispose();
        player = null;
        _videoController = null;
        return;
      }
      _videoPlayerController = player;
      if (!current()) return;
      if (isAnim && superResolutionType.value != .disable) {
        await setShader();
      }
    }

    if (Platform.isAndroid && tvVideoCodecs.hardware.containsValue(false)) {
      // One player is reused across qualities and videos. Limit eligibility
      // by codec, so an AV1 software path never disables AVC/HEVC hardware.
      final allowed = androidHwdecCodecs(
        player.getProperty('hwdec-codecs'),
        hwdec,
        tvVideoCodecs.hardware,
      );
      if (allowed != null) player.setProperty('hwdec-codecs', allowed);
    }

    final Map<String, String> extras = {
      if (dataSource is FileSource)
        'cache': 'no'
      else if (isLive)
        ...liveBuffer
      else
        ...buffer,
      'video-rotate': ?rotate?.toString(),
    };

    if (!current()) return;
    if (dataSource.audioSource?.isNotEmpty == true) {
      audioFilterExtras(volume, map: extras);
    }
    assert(!isLive || seekTo == null);
    final media = Media(
      dataSource.mpvInput(audioOnly: onlyPlayAudio.value),
      start: seekTo,
      extras: extras.isEmpty ? null : extras,
    );
    _currentMedia = media;
    if (!isLive && dataSource is NetworkSource) {
      _movedSinceOpen = false;
      final routes = _routes = dataSource.routes();
      if (VodDiagnostics.enabled && Platform.isAndroid) {
        _vodTrace = VodDiagnostics()
          ..open(
            player,
            dataSource,
            routes.current,
            audioOnly: onlyPlayAudio.value,
            attempt: 0,
            renewed: false,
            hwdec: hwdec,
          );
      }
    }
    _sessionBuffer.reset();
    await player.open(media, play: false).timeout(const Duration(seconds: 18));
    if (current()) _vodTrace?.command(true);
  }

  void _startRecovery() {
    if (dataSource is FileSource) return;
    _watchPicture();
    _recovery.start(position: _resumeAt.inMilliseconds, live: isLive);
    if (isBuffering.value) _recovery.buffering(true);
  }

  Future<void>? refreshPlayer() {
    if (_playerCount == 0 || _processing || dataSource is FileSource) {
      return null;
    }
    if (_reopening != null) return _reopening;
    if (_autoPlay) _startRecovery();
    return _retrySource(0, forceRenew: !isLive, allowPaused: true);
  }

  Future<void> _retrySource(
    int attempt, {
    bool forceRenew = false,
    bool allowPaused = false,
    bool seeking = false,
  }) async {
    final player = _videoPlayerController;
    final media = _currentMedia;
    if (media == null ||
        player == null ||
        _reopening != null ||
        _processing ||
        (!_recovery.active && !allowPaused)) {
      return;
    }
    final revision = _sourceRevision;
    final original = dataSource;
    bool current() =>
        _playerCount > 0 &&
        revision == _sourceRevision &&
        identical(player, _videoPlayerController);
    final done = Completer<void>();
    _stopPicture();
    _reopening = done.future;
    try {
      dataStatus.value = .loading;
      RenewedSource? renewed;
      // If every available pair has failed, obtain a new signed playlist
      // for the final attempt, still under the same finite recovery budget.
      final needsFresh =
          original is NetworkSource &&
          _openError &&
          attempt > 0 &&
          original.videoBackups.length < attempt &&
          original.audioBackups.length < attempt;
      final force = forceRenew || _addressRejected || needsFresh;
      _vodTrace?.retry(
        attempt,
        forceRenew
            ? 'manual'
            : _addressRejected
            ? 'rejected'
            : needsFresh
            ? 'refresh'
            : _renewDue
            ? 'expiry'
            : _openError
            ? 'transport'
            : 'stall',
      );
      if (!isLive &&
          original is NetworkSource &&
          _lease.due(original, force: force)) {
        // The old source may still be playing buffered frames while the
        // renewal request is pending. Never overwrite a pending backward seek.
        if (!seeking && player.state.playing) {
          _trackingBeforeOpen = _seekRevision;
        }
        renewed = await _lease.load(original, current, force: force);
        _trackingBeforeOpen = null;
        if (!current() || !identical(original, dataSource)) return;
        if (renewed != null && !renewed.current()) return;
      }
      final selectedSource = renewed?.source ?? original;
      StreamPair? pair;
      if (!isLive && selectedSource is NetworkSource) {
        if (renewed != null || attempt == 0) _releaseRoutes();
        final routes = _routes ??= selectedSource.routes();
        pair = await routes.next(
          renewed == null ? attempt : 0,
          audioOnly: onlyPlayAudio.value,
        );
        if (!current() ||
            !identical(routes, _routes) ||
            !identical(original, dataSource) ||
            (renewed != null && !renewed.current())) {
          return;
        }
        _endProbes();
        _openError = _movedSinceOpen = false;
        mediaFailure.value = '';
        _vodTrace?.open(
          player,
          selectedSource,
          pair,
          audioOnly: onlyPlayAudio.value,
          attempt: attempt,
          renewed: renewed != null,
          hwdec: hwdec,
        );
      }
      final intent = ReopenIntent(_seekRevision);
      final selected = media.copyWith(
        uri: selectedSource.mpvInput(
          audioOnly: onlyPlayAudio.value,
          attempt: renewed == null ? attempt : 0,
          route: pair,
        ),
        start: isLive ? null : _resumeAt,
      );
      // Do not play a newly opened stream until the owner has been checked
      // again. A seek or a pause may arrive at any await below.
      _sessionBuffer.reset();
      await player
          .open(selected, play: false)
          .timeout(const Duration(seconds: 10));
      if (!current()) return;
      _vodTrace?.command(true);
      if (!isLive && player.state.rate != playbackSpeed) {
        await player.setRate(playbackSpeed).timeout(const Duration(seconds: 3));
        if (!current()) return;
      }
      if (renewed != null) {
        if (!renewed.commit()) {
          dataStatus.value = DataStatus.error;
          await pause();
          return;
        }
        dataSource = renewed.source;
        _addressRejected = false;
      }
      _currentMedia = selected;
      dataStatus.value = .loaded;
      final resumed = await intent.settle(
        current: current,
        playRequested: () => _autoPlay && _recovery.active,
        seekRevision: () => _seekRevision,
        seekLatest: () => _seekPlayer(player, _resumeAt),
        applied: (revision) {
          if (!isLive) _appliedReopenSeek = revision;
        },
        play: player.play,
        pause: player.pause,
      );
      if (!current()) return;
      if (resumed && _autoPlay && _recovery.active) {
        _watchPicture();
        audioSessionHandler?.focus.acquire(this);
      }
      _onReopened?.call();
    } catch (_) {
      if (current()) {
        _vodTrace?.command(false);
        if (_recovery.active) {
          _recovery.failed();
        } else {
          dataStatus.value = DataStatus.error;
        }
      }
    } finally {
      if (current() && dataStatus.loading) dataStatus.value = .loaded;
      _trackingBeforeOpen = null;
      _reopening = null;
      done.complete();
    }
  }

  Future<void> _initializePlayer(bool Function() current) async {
    if (_instance == null) return;
    // 设置倍速
    if (_videoPlayerController != null) {
      final speed = isLive ? 1.0 : playbackSpeed;
      if (_videoPlayerController!.state.rate != speed) {
        await setPlaybackSpeed(speed);
      }
    }
    if (!current()) return;
    _initVideoFit();

    // 自动播放
    if (_autoPlay) {
      playIfExists();
    }
  }

  List<StreamSubscription>? _subscriptions;
  final Set<ValueChanged<Duration>> _positionListeners = {};
  final Set<ValueChanged<PlayerStatus>> _statusListeners = {};

  Timer? _wakeLockTimer;

  void _startWakeLockTimer() {
    _wakeLockTimer?.cancel();
    _wakeLockTimer = Timer(
      const Duration(milliseconds: 500),
      _stopWakeLock,
    );
  }

  void _stopWakeLockTimer() {
    _wakeLockTimer?.cancel();
    _wakeLockTimer = null;
  }

  void _stopWakeLock() {
    _syncWakeLock();
    _updatePlaybackState(debugLabel: 'onVideoPaused');
  }

  bool get _syncIdleBuffer =>
      Platform.isAndroid &&
      !isLive &&
      !_processing &&
      _reopening == null &&
      _currentMedia != null &&
      !dataStatus.error &&
      !playerStatus.isCompleted &&
      ((!_autoPlay && playerStatus == .paused) || isBuffering.value);

  void _publishIdleBuffer() {
    if (_syncIdleBuffer && _playerCount > 0) {
      _updatePlaybackState(debugLabel: 'onVideoPaused');
    }
  }

  void _updatePlaybackState({Duration? position, String? debugLabel}) {
    final player = _videoPlayerController;
    if (player == null) return;
    final playhead = position ?? player.state.position;
    videoPlayerServiceHandler?.onUpdateState(
      playerStatus,
      isBuffering.value,
      isLive,
      position: playhead,
      bufferedPosition: _processing || isLive
          ? Duration.zero
          : _sessionBuffer.at(playhead, player.state.duration),
      speed: playbackSpeed,
      debugLabel: debugLabel,
    );
    _updateIOSPip(position);
  }

  /// 播放事件监听
  void _startListeners(NativePlayer player) {
    assert(_subscriptions == null);
    final stream = player.stream;
    _subscriptions = [
      /// playing
      stream.playing.listen((bool playing) {
        if (_playerCount == 0 || !identical(player, _videoPlayerController)) {
          return;
        }
        if (playing) {
          playerStatus = .playing;
          _stopWakeLockTimer();
          _updatePlaybackState();
          _syncWakeLock();

          if (_isAutoEnterPip) {
            if (_isCurrVideoPage) {
              enterPip(autoEnter: true);
            } else {
              _disableAutoEnterPip();
            }
          }
        } else {
          playerStatus = .paused;
          _startWakeLockTimer();
          _disableAutoEnterPip();
          _updateIOSPip();
        }

        for (final element in _statusListeners) {
          element(playing ? .playing : .paused);
        }

        final seconds = player.state.position.inSeconds;
        if (seconds != 0) {
          makeHeartBeat(seconds, type: .status);
        }
      }),

      ///completed
      stream.completed.listen((bool completed) {
        if (completed &&
            _playerCount > 0 &&
            !_processing &&
            _reopening == null) {
          _stopPicture();
          _recovery.stop();
          playerStatus = .completed;
          _startWakeLockTimer();

          for (final element in _statusListeners) {
            element(.completed);
          }

          makeHeartBeat(-1, type: .completed);
        }
      }),

      /// position
      stream.position.listen((Duration position) {
        if (_picture.hold && _recovery.active) return;
        final posInSeconds = position.inSeconds;
        if (_recovery.active &&
            !_processing &&
            (_reopening == null || _trackingBeforeOpen == _seekRevision)) {
          if (position > _resumeAt) {
            if (_openError && _reopening == null) {
              // A short transport error can recover while the retry timer
              // is armed. Never reuse stale validation on a later failure.
              _routes?.recovered();
              _endProbes();
              _openError = false;
              mediaFailure.value = '';
            }
            _movedSinceOpen = true;
            _vodTrace?.progress();
            _resumeAt = position;
          }
          _recovery.position(position.inMilliseconds);
        }

        if (posInSeconds != this.position.value) {
          // AudioService extrapolates playback but cannot infer buffer depth.
          // Refresh the platform snapshot on first progress and at a low rate.
          if (playerStatus.isPlaying &&
              (posInSeconds == 0 ||
                  (!isLive &&
                      Platform.isAndroid &&
                      (this.position.value == 0 ||
                          posInSeconds ~/ 5 != this.position.value ~/ 5)))) {
            _updatePlaybackState(position: position);
          }

          this.position.value = posInSeconds;

          makeHeartBeat(posInSeconds);
        }

        for (final element in _positionListeners) {
          element(position);
        }
      }),
      stream.duration.listen((Duration duration) {
        updateDuration(duration);
        _updateIOSPip();
      }),
      stream.buffer.listen((Duration buffer) {
        if (_playerCount == 0 || !identical(player, _videoPlayerController)) {
          return;
        }
        buffered.value = buffer.inSeconds;
        if (!isLive && _currentMedia != null) {
          _sessionBuffer.update(
            buffer,
            onIdle: _syncIdleBuffer ? _publishIdleBuffer : null,
          );
        }
      }),
      stream.buffering.listen((bool buffering) {
        if (_playerCount == 0 || dataStatus.error) return;
        isBuffering.value = buffering && _autoPlay;
        _trace(5);
        _recovery.buffering(isBuffering.value);
        if (isBuffering.value && _reopening == null && _renewDue) {
          _recovery.failed();
        }
        if (!playerStatus.isCompleted) {
          if (playerStatus.isPlaying) _stopWakeLockTimer();
          _updatePlaybackState();
        }
      }),
      if (VodDiagnostics.enabled)
        stream.log.listen((event) {
          if (identical(player, _videoPlayerController)) {
            _vodTrace?.error(event.text, log: true);
          }
        }),
      stream.error.listen((String event) {
        if (_playerCount == 0 || !identical(player, _videoPlayerController)) {
          return;
        }
        _vodTrace?.error(event);
        // mpv reports a failed candidate before trying the next decoder.
        // The previous track can also emit this while a new stream opens.
        // Only an exhausted decoder list is a playback failure.
        if (event.startsWith('Could not open codec')) return;
        if (_currentMedia != null &&
            !onlyPlayAudio.value &&
            VodLabels.videoDecoderFailed(
              event,
              dataSource is NetworkSource
                  ? (dataSource as NetworkSource).codec
                  : null,
            )) {
          mediaFailure.value = '视频解码器初始化失败';
          _recovery.failed();
          return;
        }
        final reason = VodLabels.problem(event);
        final routes = _routes;
        if (!isLive &&
            routes != null &&
            VodLabels.unrelated(event, routes.current)) {
          // For example a failed external subtitle is not a failed DASH file.
          return;
        }
        if (event.startsWith('tcp: ffurl_read returned ') ||
            event.startsWith('Failed to open ') ||
            event.startsWith('Can not open external file ') ||
            event.startsWith('HTTP error ') ||
            (!isLive &&
                _routes != null &&
                const {
                  'timeout',
                  'tls',
                  'socket',
                  'dns',
                  'http',
                  'open',
                }.contains(reason))) {
          if (dataSource is NetworkSource) {
            if (!isLive &&
                _reopening == null &&
                const {403, 410}.contains(VodLabels.status(event))) {
              _addressRejected = true;
            }
            _checkRoutes(event);
            _recovery.failed(
              opening:
                  !_movedSinceOpen &&
                  routes != null &&
                  !isLive &&
                  (reason == 'timeout' ||
                      reason == 'open' ||
                      TrackRoutes.failedTrack(event, routes.current) != null),
            );
          } else if (event.startsWith('Failed to open file')) {
            dataStatus.value = DataStatus.error;
            isBuffering.value = false;
          }
          return;
        }
        // Native errors can include signed URLs. Do not persist the raw
        // message or the playlist in a crash report.
        if (kDebugMode) debugPrint('Player error while processing media');
      }),
    ];
  }

  /// 移除事件监听
  void _removeListeners() {
    _vodTrace?.close();
    _vodTrace = null;
    _subscriptions?.forEach((e) => e.cancel());
    _subscriptions?.clear();
    _subscriptions = null;
  }

  Future<void> _seekPlayer(Player player, Duration position) {
    // NativePlayer.state.buffer still describes the previous demuxer window
    // when the seek command completes. Wait for a new cache-time event.
    _sessionBuffer.reset();
    buffered.value = position.inSeconds;
    return player.seek(position);
  }

  /// 跳转至指定位置
  Future<void> seekTo(Duration position) async {
    if (_playerCount == 0) return;

    _heartDuration = position.inSeconds;
    _resumeAt = position;
    if (_recovery.active) _startRecovery();
    final seek = ++_seekRevision;
    final source = _sourceRevision;
    danmakuController?.clear();
    try {
      final player = _videoPlayerController;
      if (player == null) return;
      final pending = _reopening;
      if (pending != null) {
        await pending;
      } else if (_renewDue) {
        await _retrySource(0, allowPaused: true, seeking: true);
      }
      if (_playerCount == 0 ||
          source != _sourceRevision ||
          seek != _seekRevision ||
          !identical(player, _videoPlayerController)) {
        return;
      }
      if (seek != _appliedReopenSeek) await _seekPlayer(player, position);
      if (_playerCount == 0 ||
          source != _sourceRevision ||
          seek != _seekRevision ||
          !identical(player, _videoPlayerController)) {
        return;
      }
      // A paused seek may not emit a playback or buffering transition.
      // Publish the new position to the system media controls explicitly.
      _updatePlaybackState(position: position);
    } catch (e) {
      if (kDebugMode) debugPrint('seek failed: $e');
    }
  }

  /// 设置倍速
  Future<void> setPlaybackSpeed(double speed) async {
    lastPlaybackSpeed = playbackSpeed;

    if (speed == _videoPlayerController?.state.rate) return;

    await _videoPlayerController?.setRate(speed);
    if (!isLive) _playbackSpeed.value = speed;
    _updatePlaybackState();
    if (danmakuController != null) {
      try {
        danmakuController?.updateOption(
          danmakuController!.option.copyWith(
            duration: DanmakuOptions.danmakuDuration / speed,
            staticDuration: DanmakuOptions.danmakuStaticDuration / speed,
          ),
        );
      } catch (_) {}
    }
  }

  int _focusIntent = 0;

  /// 播放视频
  Future<void> play({bool repeat = false, bool hideControls = true}) async {
    if (_playerCount == 0) return;
    final intent = ++_focusIntent;
    _autoPlay = true;
    // 播放时自动隐藏控制条
    if (hideControls) controls = false;
    // repeat为true，将从头播放
    final episode = _sourceRevision;
    if (repeat) {
      await seekTo(Duration.zero);
      if (episode != _sourceRevision || !_autoPlay || _playerCount == 0) return;
    }

    final player = _videoPlayerController;
    if (player == null || player.disposed || intent != _focusIntent) return;
    final source = _sourceRevision;
    if (dataStatus.error && dataSource is NetworkSource) {
      await refreshPlayer();
      return;
    }
    if (!_recovery.active) _startRecovery();
    if (_reopening case final pending?) {
      await pending;
      if (!_autoPlay ||
          source != _sourceRevision ||
          _playerCount == 0 ||
          !identical(player, _videoPlayerController) ||
          player.state.playing) {
        return;
      }
    } else if (_renewDue) {
      await _retrySource(0);
      return;
    }
    if (intent != _focusIntent || player.disposed) return;
    final revision = _recovery.revision;
    try {
      await player.play();
    } catch (_) {
      if (source == _sourceRevision && revision == _recovery.revision) {
        if (_recovery.active) {
          _recovery.failed();
        } else {
          dataStatus.value = DataStatus.error;
        }
      }
      return;
    }
    if (intent != _focusIntent ||
        source != _sourceRevision ||
        revision != _recovery.revision ||
        _playerCount == 0) {
      return;
    }

    audioSessionHandler?.focus.acquire(this);

    playerStatus = .playing;
  }

  /// 暂停播放
  Future<void> pause({bool notify = true, bool isInterrupt = false}) async {
    // The silent pause while replacing an old source is internal. A user
    // pause or loss of audio focus during open must cancel pending autoplay.
    final intent = ++_focusIntent;
    _stopPicture();
    if (notify || isInterrupt) {
      _autoPlay = false;
      isBuffering.value = false;
    }
    _recovery.stop();
    final source = _sourceRevision;
    final revision = _recovery.revision;
    await _videoPlayerController?.pause();
    if (intent != _focusIntent ||
        source != _sourceRevision ||
        revision != _recovery.revision) {
      return;
    }
    playerStatus = .paused;

    // 主动暂停时让出音频焦点
    if (!isInterrupt) {
      await audioSessionHandler?.focus.release(this);
    }
  }

  bool tripling = false;

  /// 隐藏控制条
  void hideTaskControls() {
    _timer?.cancel();
    _timer = Timer(showControlDuration, () {
      if (!isSeeking.value && !tripling && hoverDx == null) {
        controls = false;
      }
      _timer = null;
    });
  }

  void onSeekStart(int seekFrom) {
    seekPosition.value = seekFrom;
    isSeeking.value = true;
  }

  void onSeekEnd() {
    hidePreviewIfNeeded();
    hasToasted = false;
    isSeeking.value = false;
    hideTaskControls();
  }

  final RxBool volumeIndicator = false.obs;
  Timer? volumeTimer;
  bool volumeInterceptEventStream = false;

  final double maxVolume = PlatformUtils.isDesktop ? Pref.maxVolume : 1.0;
  Future<void> setVolume(double volume, {bool showIndicator = true}) async {
    if (this.volume.value != volume) {
      this.volume.value = volume;
      try {
        if (PlatformUtils.isDesktop) {
          await setVolumeCapped(_videoPlayerController, volume);
        } else {
          FlutterVolumeController.updateShowSystemUI(false);
          await FlutterVolumeController.setVolume(volume);
        }
      } catch (err) {
        if (kDebugMode) debugPrint(err.toString());
      }
    }
    if (showIndicator) {
      volumeIndicator.value = true;
    }
    volumeInterceptEventStream = true;
    volumeTimer?.cancel();
    volumeTimer = Timer(const Duration(milliseconds: 200), () {
      volumeIndicator.value = false;
      volumeInterceptEventStream = false;
      if (PlatformUtils.isDesktop) {
        setting.put(SettingBoxKey.desktopVolume, volume.toPrecision(3));
      }
    });
  }

  /// Toggle Change the videofit accordingly
  void toggleVideoFit(VideoFitType value) {
    _prefFit = videoFit.value = value;
    video.put(VideoBoxKey.cacheVideoFit, value.index);
  }

  /// 读取fit
  var _prefFit = VideoFitType.values[Pref.cacheVideoFit];
  void _initVideoFit() {
    if (_prefFit == .fill && _isVertical) {
      videoFit.value = .contain;
    } else {
      videoFit.value = _prefFit;
    }
  }

  /// 设置后台播放
  void setBackgroundPlay(bool val) {
    videoPlayerServiceHandler?.enableBackgroundPlay = val;
    if (!tempPlayerConf) {
      setting.put(SettingBoxKey.enableBackgroundPlay, val);
    }
  }

  set controls(bool visible) {
    showControls.value = visible;
    _trace(6);
    _timer?.cancel();
    if (visible) {
      hideTaskControls();
    }
  }

  Timer? longPressTimer;
  void cancelLongPressTimer() {
    longPressTimer?.cancel();
    longPressTimer = null;
  }

  /// 设置长按倍速状态 live模式下禁用
  Future<void> setLongPressStatus(bool val) async {
    if (isLive) {
      return;
    }
    if (controlsLock.value) {
      return;
    }
    if (longPressStatus.value == val) {
      return;
    }
    if (val) {
      if (playerStatus.isPlaying) {
        longPressStatus.value = val;
        HapticFeedback.lightImpact();
        await setPlaybackSpeed(
          enableAutoLongPressSpeed ? playbackSpeed * 2 : longPressSpeed,
        );
      }
    } else {
      // if (kDebugMode) debugPrint('$playbackSpeed');
      longPressStatus.value = val;
      await setPlaybackSpeed(lastPlaybackSpeed);
    }
  }

  bool get isCompleted {
    // The overlay can rebuild before the native player exists or after disposal.
    final player = _videoPlayerController;
    if (player == null || player.disposed) return false;
    return player.state.completed ||
        (durationInMilliseconds > 0 &&
            durationInMilliseconds - player.state.position.inMilliseconds <=
                50);
  }

  void toggleDanmaku() {
    final newVal = !enableShowDanmakuAdaptive.value;
    enableShowDanmakuAdaptive.value = newVal;
    if (!tempPlayerConf) {
      setting.put(
        isLive
            ? SettingBoxKey.enableShowLiveDanmaku
            : SettingBoxKey.enableShowDanmaku,
        newVal,
      );
    }
  }

  // 双击播放、暂停
  Future<void> onDoubleTapCenter() async {
    final player = _videoPlayerController;
    if (player == null || player.disposed) return;
    if (!isLive && isCompleted) {
      await play(repeat: true);
    } else if (player.state.playing) {
      await pause();
    } else {
      await play(hideControls: false);
    }
  }

  final RxBool mountSeekBackwardButton = false.obs;
  final RxBool mountSeekForwardButton = false.obs;

  void onDoubleTapSeekBackward() {
    mountSeekBackwardButton.value = true;
  }

  void onDoubleTapSeekForward() {
    mountSeekForwardButton.value = true;
  }

  void onForward(Duration duration) {
    onForwardBackward(videoPlayerController!.state.position + duration);
  }

  void onBackward(Duration duration) {
    onForwardBackward(videoPlayerController!.state.position - duration);
  }

  void multiBackwardStart([_]) {
    isSeeking.value = true;
    seekPosition.value = max(0, seekPosition.value - fastForBackwardInSeconds);
  }

  void multiBackwardEnd() {
    if (isSeeking.value) {
      isSeeking.value = false;
      onForwardBackward(Duration(seconds: seekPosition.value));
    } else {
      onBackward(fastForBackwardDuration);
    }
  }

  void onForwardBackward(Duration duration) {
    seekTo(
      duration.clamp(Duration.zero, videoPlayerController!.state.duration),
    ).whenComplete(play);
  }

  void doubleTapFuc(DoubleTapType type) {
    if (!enableQuickDouble) {
      onDoubleTapCenter();
      return;
    }
    switch (type) {
      case DoubleTapType.left:
        // 双击左边区域 👈
        onDoubleTapSeekBackward();
        break;
      case DoubleTapType.center:
        onDoubleTapCenter();
        break;
      case DoubleTapType.right:
        // 双击右边区域 👈
        onDoubleTapSeekForward();
        break;
    }
  }

  /// 关闭控制栏
  void onLockControl(bool val) {
    feedBack();
    controlsLock.value = val;
    if (!val && showControls.value) {
      showControls.refresh();
    }
    controls = !val;
  }

  void _setFullScreen(bool val) {
    isFullScreen.value = val;
    updateSubtitleStyle();
  }

  double screenRatio = 0.0;
  bool isManualFS = true;
  late final FullScreenMode mode = Pref.fullScreenMode;
  late final horizontalScreen = GlobalData().horizontalScreen;
  late final removeSafeArea = Pref.removeSafeArea;

  Future<void>? changeOrientation({
    required bool isVertical,
    DeviceOrientation? orientation,
  }) {
    if (orientation == null && (mode == .none || mode == .gravity)) {
      return null;
    }
    if (orientation == null &&
        (mode == .vertical ||
            (mode == .auto && isVertical) ||
            (mode == .ratio && (isVertical || screenRatio < kScreenRatio)))) {
      return portraitUpMode();
    } else {
      // https://github.com/flutter/flutter/issues/73651
      // https://github.com/flutter/flutter/issues/183708
      if (Platform.isAndroid) {
        if ((orientation ?? _orientation) == .landscapeRight) {
          return landscapeRightMode();
        } else {
          return landscapeLeftMode();
        }
      } else {
        if (orientation == .landscapeLeft) {
          return landscapeLeftMode();
        } else {
          return landscapeRightMode();
        }
      }
    }
  }

  // 全屏
  bool _fsProcessing = false;
  Future<void> triggerFullScreen({
    bool status = true,
    bool inAppFullScreen = false,
    DeviceOrientation? orientation,
    bool isManualFS = true,
  }) async {
    if (isDesktopPip) return;
    if (isFullScreen.value == status) return;

    if (_fsProcessing) return;
    _fsProcessing = true;
    this.isManualFS = isManualFS;
    try {
      if (status) {
        if (PlatformUtils.isMobile) {
          hideSystemBar();
          await changeOrientation(
            isVertical: isVertical,
            orientation: orientation,
          );
        } else {
          enterDesktopFullScreen(inAppFullScreen: inAppFullScreen);
        }
      } else {
        if (PlatformUtils.isMobile) {
          if (!removeSafeArea) {
            showSystemBar();
          }
          if (orientation == null && mode == .none) {
            return;
          }
          await resetScreenRotation();
        } else {
          exitDesktopFullScreen();
        }
      }
    } finally {
      _setFullScreen(status);
      _fsProcessing = false;
    }
  }

  void addPositionListener(ValueChanged<Duration> listener) {
    if (_playerCount == 0) return;
    _positionListeners.add(listener);
  }

  void removePositionListener(ValueChanged<Duration> listener) =>
      _positionListeners.remove(listener);

  void addStatusLister(ValueChanged<PlayerStatus> listener) {
    if (_playerCount == 0) return;
    _statusListeners.add(listener);
  }

  void removeStatusLister(ValueChanged<PlayerStatus> listener) =>
      _statusListeners.remove(listener);

  // 记录播放记录
  Future<void>? makeHeartBeat(
    int progress, {
    HeartBeatType type = .playing,
    bool isManual = false,
    dynamic aid,
    dynamic bvid,
    dynamic cid,
    dynamic epid,
    dynamic seasonId,
    dynamic pgcType,
    VideoType? videoType,
  }) {
    if (_picture.hold && progress > 0 && !isManual) return null;
    if (isLive ||
        !enableHeart ||
        progress == 0 ||
        (playerStatus.isPaused && !isManual)) {
      return null;
    }

    Future<void> send() {
      return VideoHttp.heartBeat(
        aid: aid ?? _aid,
        bvid: bvid ?? _bvid,
        cid: cid ?? this.cid,
        progress: progress,
        epid: epid ?? _epid,
        seasonId: seasonId ?? _seasonId,
        subType: pgcType ?? _pgcType,
        videoType: videoType ?? _videoType,
      );
    }

    switch (type) {
      case .playing:
        if (progress - _heartDuration >= 5) {
          _heartDuration = progress;
          return send();
        }
      case .status:
        if (progress - _heartDuration >= 2) {
          _heartDuration = progress;
          return send();
        }
      case .completed:
        if (playerStatus.isCompleted &&
            (durationInMilliseconds - positionInMilliseconds) <= 1000) {
          progress = -1;
        }
        return send();
    }
    return null;
  }

  void setPlayRepeat(PlayRepeat type) {
    playRepeat = type;
    if (!tempPlayerConf) video.put(VideoBoxKey.playRepeat, type.index);
  }

  void putSubtitleSettings() {
    setting.putAllNE({
      SettingBoxKey.subtitleFontScale: subtitleFontScale,
      SettingBoxKey.subtitleFontScaleFS: subtitleFontScaleFS,
      SettingBoxKey.subtitlePaddingH: subtitlePaddingH,
      SettingBoxKey.subtitlePaddingB: subtitlePaddingB,
      SettingBoxKey.subtitleBgOpacity: subtitleBgOpacity,
      SettingBoxKey.subtitleStrokeWidth: subtitleStrokeWidth,
      SettingBoxKey.subtitleFontWeight: subtitleFontWeight,
    });
  }

  bool _isCloseAll = false;
  bool get isCloseAll => _isCloseAll;

  Future<void>? resetScreenRotation() {
    if (horizontalScreen) {
      return fullMode();
    } else {
      return portraitUpMode();
    }
  }

  void onCloseAll() {
    _isCloseAll = true;
    if (PlatformUtils.isDesktop) exitDesktopFullScreen();
    dispose();
    Get.until((route) => route.isFirst);
  }

  void dispose() {
    // 每次减1，最后销毁
    resetScreenRotation();
    cancelLongPressTimer();
    if (!_isCloseAll && _playerCount > 1) {
      _playerCount -= 1;
      _heartDuration = 0;
      return;
    }

    _playerCount = 0;
    unawaited(_audioVisibility.cancel());
    ++_focusIntent;
    unawaited(audioSessionHandler?.focus.release(this));
    _detachSource();
    if (removeSafeArea) {
      showSystemBar();
    }
    danmakuController = null;
    sentEchoes.clear();
    _stopOrientationListener();
    _disableAutoEnterPip();
    setPlayCallBack(null);
    dmState.clear();
    if (showSeekPreview) {
      _clearPreview();
    }
    if (Platform.isAndroid) {
      AndroidHelper$ToDart.onUserLeaveHint = null;
    } else if (Platform.isIOS) {
      IOSPipHelper.dispose();
    }
    _timer?.cancel();
    // _position.close();
    // _playerEventSubs?.cancel();
    // _sliderPosition.close();
    // _sliderTempPosition.close();
    // _isSliderMoving.close();
    // _duration.close();
    // _buffered.close();
    // _showControls.close();
    // _controlsLock.close();

    // playerStatus.close();
    // dataStatus.close();

    if (PlatformUtils.isDesktop && isAlwaysOnTop.value) {
      WindowController.instance.window?.isAlwaysOnTop = false;
    }

    _removeListeners();
    _positionListeners.clear();
    _statusListeners.clear();
    _stopWakeLockTimer();
    _syncWakeLock();
    if (kDebugMode) {
      debugPrint('dispose player');
    }
    _videoPlayerController?.dispose();
    _videoPlayerController = null;
    _videoController = null;
    _instance = null;
    videoPlayerServiceHandler?.clear();
  }

  static void updatePlayCount() {
    if (_instance?._playerCount == 1) {
      _instance?.dispose();
    } else {
      _instance?._playerCount -= 1;
    }
  }

  void setContinuePlayInBackground() {
    continuePlayInBackground.toggle();
    if (!tempPlayerConf) {
      setting.put(
        SettingBoxKey.continuePlayInBackground,
        continuePlayInBackground.value,
      );
    }
  }

  late final previewCache = PreviewCache();
  LoadingState<VideoShotData>? videoShot;
  double? hoverDx;
  late final RxBool showPreview = false.obs;
  late final showSeekPreview = Pref.showSeekPreview;
  late final previewIndex = RxnInt();

  void updatePreviewIndex(int seconds) {
    if (videoShot == null) {
      videoShot = LoadingState.loading();
      getVideoShot();
      return;
    }
    if (videoShot case Success(:final response)) {
      showPreview.value = true;
      final index = response.previewIndexAt(seconds);
      if (previewIndex.value != index) {
        previewIndex.value = index;
      } else if (hoverDx != null) {
        previewIndex.refresh();
      }
    }
  }

  void hidePreviewIfNeeded() {
    if (showSeekPreview) {
      hidePreview();
    }
  }

  void hidePreview() {
    hoverDx = null;
    showPreview.value = false;
  }

  int _previewGeneration = 0;

  void _clearPreview() {
    _previewGeneration++;
    hidePreview();
    previewIndex.value = null;
    videoShot = null;
    previewCache.clear();
  }

  Future<void> getVideoShot() async {
    if (cid == null || isLive || _playerCount == 0) return;
    final generation = _previewGeneration;
    final result = await VideoHttp.videoshot(bvid: bvid, cid: cid!);
    if (generation == _previewGeneration) videoShot = result;
  }

  int _screenshotState = 0;
  Future<void> takeScreenshot() async {
    if (_screenshotState > 0) return;
    _screenshotState = 1;
    SmartDialog.showToast('截图中');
    final image = await videoPlayerController?.screenshot();
    if (image != null) {
      SmartDialog.showToast('点击弹窗或按 Enter 保存截图');
      await showDialog(
        context: Get.context!,
        requestFocus: true,
        builder: (context) {
          Future<void> save() async {
            if (_screenshotState > 1) return;
            _screenshotState = 2;
            final bytes = await image.toByteData(format: .png);
            if (bytes != null) {
              final time = DurationUtils.formatDuration(
                positionInMilliseconds / 1000,
              ).replaceAll(':', '-');
              ImageUtils.saveByteImg(
                bytes: bytes.buffer.asUint8List(),
                fileName: 'screenshot_${cid}_$time',
              );
            } else {
              SmartDialog.showToast('保存失败');
            }
            Get.back();
          }

          return Focus(
            autofocus: true,
            onKeyEvent: (node, event) {
              if (event is KeyDownEvent) {
                final key = event.logicalKey;
                if (key == .keyS || key == .enter || key == .numpadEnter) {
                  save();
                  return .handled;
                }
              }
              return .ignored;
            },
            child: GestureDetector(
              onTap: save,
              child: ScreenshotLayout(
                color: ColorScheme.of(context).onInverseSurface,
                child: RawImage(image: image),
              ),
            ),
          );
        },
      );
      image.dispose();
    } else {
      SmartDialog.showToast('截图失败');
    }
    _screenshotState = 0;
  }

  void onPopInvokedWithResult(bool didPop, Object? result) {
    if (didPop) {
      if (playerStatus.isPlaying) {
        pause();
      }

      setPlayCallBack(null);

      if (Platform.isAndroid && _playerCount <= 1) {
        _disableAutoEnterPip();
        if (!setSystemBrightness) {
          ScreenBrightnessPlatform.instance.resetApplicationScreenBrightness();
        }
      }

      return;
    }

    if (controlsLock.value) {
      onLockControl(false);
      return;
    }
    if (isDesktopPip) {
      exitDesktopPip();
      return;
    }
    if (isFullScreen.value) {
      triggerFullScreen(status: false);
      return;
    }
    Get.back();
  }
}
