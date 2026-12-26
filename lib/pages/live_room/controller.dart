import 'dart:async' show Timer, StreamSubscription, TimeoutException;
import 'dart:convert' show jsonDecode;
import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:PiliPlus/common/widgets/dialog/report.dart';
import 'package:PiliPlus/common/widgets/flutter/text_field/controller.dart';
import 'package:PiliPlus/http/constants.dart';
import 'package:PiliPlus/http/live.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/http/video.dart';
import 'package:PiliPlus/models/common/super_chat_type.dart';
import 'package:PiliPlus/models/common/video/base_quality.dart';
import 'package:PiliPlus/models/model_owner.dart';
import 'package:PiliPlus/models_new/live/live_danmaku/danmaku_msg.dart';
import 'package:PiliPlus/models_new/live/live_danmaku/live_emote.dart';
import 'package:PiliPlus/models_new/live/live_dm_info/data.dart';
import 'package:PiliPlus/models_new/live/live_info_by_user/medal.dart';
import 'package:PiliPlus/models_new/live/live_medal_wall/uinfo_medal.dart';
import 'package:PiliPlus/models_new/live/live_room_info_h5/data.dart';
import 'package:PiliPlus/models_new/live/live_room_play_info/data.dart';
import 'package:PiliPlus/models_new/live/live_room_play_info/stream.dart';
import 'package:PiliPlus/models_new/live/live_superchat/item.dart';
import 'package:PiliPlus/models_new/live/live_trace/data.dart';
import 'package:PiliPlus/pages/common/publish/publish_route.dart';
import 'package:PiliPlus/pages/danmaku/danmaku_model.dart';
import 'package:PiliPlus/pages/fans_medal/controller.dart';
import 'package:PiliPlus/pages/live_room/send_danmaku/view.dart';
import 'package:PiliPlus/plugin/pl_player/controller.dart';
import 'package:PiliPlus/plugin/pl_player/models/data_source.dart';
import 'package:PiliPlus/plugin/pl_player/utils/danmaku_options.dart';
import 'package:PiliPlus/services/logger.dart' show logger;
import 'package:PiliPlus/services/service_locator.dart';
import 'package:PiliPlus/tcp/live.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/accounts/account.dart';
import 'package:PiliPlus/utils/android/bindings.g.dart';
import 'package:PiliPlus/utils/connectivity_utils.dart';
import 'package:PiliPlus/utils/danmaku_utils.dart';
import 'package:PiliPlus/utils/duration_utils.dart';
import 'package:PiliPlus/utils/extension/get_ext.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:PiliPlus/utils/extension/rx_ext.dart';
import 'package:PiliPlus/utils/global_data.dart';
import 'package:PiliPlus/utils/num_utils.dart';
import 'package:PiliPlus/utils/platform_utils.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:PiliPlus/utils/theme_utils.dart';
import 'package:PiliPlus/utils/utils.dart';
import 'package:PiliPlus/utils/video_utils.dart';
import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:collection/collection.dart';
import 'package:easy_debounce/easy_throttle.dart';
import 'package:flutter/foundation.dart' show kDebugMode, kReleaseMode;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

part 'package:PiliPlus/pages/live_room/controller_mixin/block.dart';
part 'package:PiliPlus/pages/live_room/controller_mixin/data.dart';
part 'package:PiliPlus/pages/live_room/controller_mixin/dm.dart';
part 'package:PiliPlus/pages/live_room/controller_mixin/dm_stream.dart';
part 'package:PiliPlus/pages/live_room/controller_mixin/dm_trim.dart';
part 'package:PiliPlus/pages/live_room/controller_mixin/like.dart';
part 'package:PiliPlus/pages/live_room/controller_mixin/medal.dart';
part 'package:PiliPlus/pages/live_room/controller_mixin/sc.dart';
part 'package:PiliPlus/pages/live_room/controller_mixin/size.dart';
part 'package:PiliPlus/pages/live_room/controller_mixin/time.dart';
part 'package:PiliPlus/pages/live_room/controller_mixin/trace.dart';

const int _kMaxChatCount = 500;
const int _kTrimCount = _kMaxChatCount + 50;
const int _kSafeTrimIndex = 200;

class LiveRoomController extends GetxController
    with
        _LiveDataMixin,
        _LiveSCMixin,
        _LiveTimeMixin,
        _LiveTraceMixin,
        _LiveMedalMixin,
        _LiveBlockMixin,
        _LiveDMMixin,
        _LiveDMTrimMixin,
        _LiveDMStreamMixin,
        _LiveSizeMixin,
        _LiveLikeMixin {
  LiveRoomController(this.heroTag);
  final String heroTag;

  @override
  int roomId = Get.arguments;
  @override
  final plPlayerController = PlPlayerController.getInstance(isLive: true);

  void startService({bool startTrace = true, bool startDM = true}) {
    _startLiveTimeTimer();
    if (startTrace) _startLiveTraceTimer();
    if (startDM) startLiveMsgStream();
  }

  void stopService({bool stopTrace = true, bool stopDM = true}) {
    _stopLiveTimeTimer();
    if (stopTrace) _stopLiveTraceTimer();
    if (stopDM) stopLiveMsgStream();
  }

  @override
  void onInit() {
    super.onInit();
    Future.wait(
      [queryLiveUrl(autoFullScreenFlag: true), queryLiveInfoH5()],
    ).whenComplete(() async {
      if (!isClosed) await _initLiveTraceIfNeeded();
    }).ignore();
    if (heartbeat.isLogin && !Pref.historyPause) {
      VideoHttp.roomEntryAction(roomId: roomId);
    }
  }

  CancelToken? _sourceRequest;
  final _roomRequest = CancelToken();
  List<String> _lineCandidates = const [];
  int _selection = 0;
  bool get _foreground =>
      !isClosed && PlPlayerController.playOwner?.tag == heroTag;

  Future<void>? playerInit({
    bool autoplay = true,
    bool autoFullScreenFlag = false,
  }) {
    if (videoUrl == null || !_foreground) {
      return null;
    }
    return plPlayerController.setDataSource(
      NetworkSource(
        videoSource: videoUrl!,
        audioSource: null,
        videoCandidates: _lineCandidates,
      ),
      isLive: true,
      autoplay: autoplay,
      isVertical: isVertical.value,
      autoFullScreenFlag: autoFullScreenFlag,
    );
  }

  Future<void> queryLiveUrl({
    bool autoFullScreenFlag = false,
    LiveQuality? quality,
  }) async {
    if (isClosed) return;
    _sourceRequest?.cancel();
    final token = _sourceRequest = CancelToken();
    final owner = Accounts.main;
    bool current() =>
        !isClosed &&
        identical(token, _sourceRequest) &&
        !token.isCancelled &&
        identical(owner, Accounts.main);
    void fail(String message) {
      if (!current() || !_foreground) return;
      if (isLoaded.value) {
        SmartDialog.showToast(message);
      } else {
        _showDialog(message);
      }
    }

    try {
      final requested =
          quality ??
          currentQn.value ??
          LiveQuality.fromCode(
            await ConnectivityUtils.isWiFi
                ? Pref.liveQuality
                : Pref.liveQualityCellular,
          );
      if (!current()) return;
      final res = await LiveHttp.liveRoomInfo(
        roomId: roomId,
        qn: requested.code,
        onlyAudio: plPlayerController.onlyPlayAudio.value,
        cancelToken: token,
      ).timeout(const Duration(seconds: 15));
      if (!current()) return;
      if (res is! Success<RoomPlayInfoData>) {
        fail(res.toString());
        return;
      }
      final response = res.response;
      if (response.liveStatus != 1) {
        fail('当前直播间未开播');
        return;
      }
      final playurl = response.playurlInfo?.playurl;
      final preferred = playurl?.preferred(Pref.liveStream);
      if (playurl == null || preferred == null) {
        fail('暂时没有可用的直播线路');
        return;
      }
      ruid = response.uid;
      roomId = response.roomId ?? roomId;
      liveTime.value = response.liveTime;
      _startLiveTimeTimer();
      isVertical.value = response.isPortrait ?? false;
      stream = playurl.stream;
      // Loading badges and block rules must not delay the first frame.
      if (!isLoaded.value && isMainLogin) _fetchBlockRules().ignore();
      await initLiveUrl(
        streamIndex: preferred.$1,
        formatIndex: preferred.$2,
        codecIndex: preferred.$3,
        autoFullScreenFlag: autoFullScreenFlag,
        fromRequest: true,
      );
    } on TimeoutException {
      fail('获取直播地址超时，请重试');
      token.cancel();
    } catch (_) {
      fail('直播加载失败，请重试');
    } finally {
      if (identical(_sourceRequest, token)) _sourceRequest = null;
    }
  }

  List<Stream> stream = [];
  int streamIndex = 0;
  int formatIndex = 0;
  int codecIndex = 0;
  int liveUrlIndex = 0;

  Future<void> initLiveUrl({
    int streamIndex = 0,
    int formatIndex = 0,
    int codecIndex = 0,
    int liveUrlIndex = 0,
    bool autoFullScreenFlag = false,
    bool fromRequest = false,
  }) async {
    if (isClosed || stream.isEmpty) return;
    if (!fromRequest) _sourceRequest?.cancel();
    final ticket = ++_selection;
    int index(int value, int length) =>
        value >= 0 && value < length ? value : 0;
    this.streamIndex = index(streamIndex, stream.length);
    final formats = stream[this.streamIndex].format;
    if (formats.isEmpty) return;
    this.formatIndex = index(formatIndex, formats.length);
    final codecs = formats[this.formatIndex].codec;
    if (codecs.isEmpty) return;
    this.codecIndex = index(codecIndex, codecs.length);
    final item = codecs[this.codecIndex];
    if (item.urlInfo.isEmpty) return;
    this.liveUrlIndex = index(liveUrlIndex, item.urlInfo.length);
    acceptQnList = item.acceptQn;
    currentQn.value = item.currentQn;
    videoUrl = VideoUtils.getLiveCdnUrl(item, index: this.liveUrlIndex);
    _lineCandidates = [
      item.address(this.liveUrlIndex),
      for (var n = 0; n < item.urlInfo.length; n++)
        if (n != this.liveUrlIndex) item.address(n),
    ];
    if (!_foreground) return;
    await playerInit(autoFullScreenFlag: autoFullScreenFlag);
    if (!_foreground || ticket != _selection) return;
    _startSizeSub();
    isLoaded.value = true;
  }

  Future<void> queryLiveInfoH5() async {
    final res = await LiveHttp.liveRoomInfoH5(
      roomId: roomId,
      cancelToken: _roomRequest,
    );
    if (isClosed || _roomRequest.isCancelled) return;
    if (res case Success(:final response)) {
      roomInfoH5.value = response;
      title.value = response.roomInfo?.title ?? '';
      watchedShow.value = response.watchedShow?.textLarge;
      if (_foreground) {
        videoPlayerServiceHandler?.onVideoDetailChange(
          response,
          roomId,
          heroTag,
        );
      }
    } else {
      res.toast();
    }
  }

  void _showDialog(String title) {
    showDialog(
      context: Get.context!,
      builder: (_) => AlertDialog(
        title: Text(title),
        actions: [
          TextButton(
            onPressed: () {
              Get.back();
              if (_foreground) queryLiveUrl();
            },
            child: const Text('重试'),
          ),
          TextButton(
            onPressed: Get.back,
            child: Text(
              '关闭',
              style: TextStyle(color: ThemeUtils.theme.colorScheme.outline),
            ),
          ),
          TextButton(
            onPressed: () {
              if (plPlayerController.isDesktopPip) {
                plPlayerController.exitDesktopPip();
              }
              Get
                ..back()
                ..back();
            },
            child: const Text('退出'),
          ),
        ],
      ),
    );
  }

  @override
  void onClose() {
    _sourceRequest?.cancel();
    _roomRequest.cancel();
    _selection++;
    stopService();
    super.onClose();
  }

  // 修改画质
  Future<void>? changeQn(LiveQuality qn) {
    if (currentQn.value == qn) {
      return null;
    }
    return queryLiveUrl(quality: qn);
  }

  void toastNotLogin() {
    SmartDialog.showToast('账号未登录');
  }

  void onSendDanmaku([bool fromEmote = false]) {
    if (kReleaseMode && !isMainLogin) {
      toastNotLogin();
      return;
    }
    getUserMedal();
    Get.key.currentState!.push(
      PublishRoute(
        barrierColor: Colors.transparent,
        pageBuilder: (context, animation, secondaryAnimation) {
          return Theme(
            data: ThemeUtils.darkTheme,
            child: LiveSendDmPanel(
              liveRoomController: this,
              items: savedDanmaku,
              autofocus: !fromEmote,
              panelType: fromEmote ? .emoji : .none,
              onSave: (msg) {
                if (msg.isEmpty) {
                  savedDanmaku?.clear();
                  savedDanmaku = null;
                } else {
                  savedDanmaku = msg.toList();
                }
              },
            ),
          );
        },
        transitionDuration: fromEmote
            ? const Duration(milliseconds: 400)
            : PlatformUtils.isDesktop
            ? const Duration(milliseconds: 350)
            : const Duration(milliseconds: 400),
      ),
    );
  }

  void onAtUser(DanmakuMsg item) {
    savedDanmaku = [
      RichTextItem.fromStart(
        '@${item.name} ',
        rawText: item.extra.mid.toString(),
        type: .at,
        id: item.extra.id.toString(),
      ),
    ];
    onSendDanmaku();
  }

  void reportSC(SuperChatItem item) {
    if (!isMainLogin) {
      toastNotLogin();
      return;
    }
    autoWrapReportDialog(
      Get.context!,
      ReportOptions.liveDanmakuReport,
      withContent: ReportOptions.liveDanmakuReportCheck,
      contentRequired: ReportOptions.liveDanmakuReportCheck,
      (reasonType, reasonDesc, banUid) {
        return LiveHttp.superChatReport(
          id: item.id,
          roomId: roomId,
          uid: item.uid,
          msg: item.message,
          reason: ReportOptions.liveDanmakuReport['']![reasonType]!,
          ts: item.ts,
          token: item.token,
        );
      },
    );
  }

  void toggleDanmaku() {
    final newVal = !plPlayerController.enableShowLiveDanmaku.rawValue;
    plPlayerController.enableShowLiveDanmaku.value = newVal;
    if (!plPlayerController.tempPlayerConf) {
      GStorage.setting.put(
        SettingBoxKey.enableShowLiveDanmaku,
        newVal,
      );
    }
  }
}
