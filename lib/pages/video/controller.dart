import 'package:PiliPlus/plugin/pl_player/utils/frame_guard.dart';
import 'package:PiliPlus/plugin/pl_player/utils/video_codecs.dart';

import 'dart:async';
import 'dart:io' show Platform, File;

import 'package:PiliPlus/common/style.dart';
import 'package:PiliPlus/common/widgets/modal_bottom_sheet_layout.dart';
import 'package:PiliPlus/common/widgets/pair.dart';
import 'package:PiliPlus/common/widgets/progress_bar/segment_progress_bar.dart';
import 'package:PiliPlus/common/widgets/scaffold/mini_scaffold.dart';
import 'package:PiliPlus/grpc/bilibili/app/listener/v1.pbenum.dart'
    show PlaylistSource;
import 'package:PiliPlus/grpc/dm.dart';
import 'package:PiliPlus/http/browser_ua.dart';
import 'package:PiliPlus/http/danmaku.dart';
import 'package:PiliPlus/http/fav.dart';
import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/http/user.dart';
import 'package:PiliPlus/http/video.dart';
import 'package:PiliPlus/models/common/account_type.dart';
import 'package:PiliPlus/models/common/sponsor_block/action_type.dart';
import 'package:PiliPlus/models/common/sponsor_block/post_segment_model.dart';
import 'package:PiliPlus/models/common/sponsor_block/segment_model.dart';
import 'package:PiliPlus/models/common/sponsor_block/segment_type.dart';
import 'package:PiliPlus/models/common/video/base_quality.dart';
import 'package:PiliPlus/models/common/video/source_type.dart';
import 'package:PiliPlus/models/common/video/video_decode_type.dart';
import 'package:PiliPlus/models/common/video/video_type.dart';
import 'package:PiliPlus/models/video/play/url.dart';
import 'package:PiliPlus/models_new/download/bili_download_entry_info.dart';
import 'package:PiliPlus/models_new/media_list/media_list.dart';
import 'package:PiliPlus/models_new/pgc/pgc_info_model/result.dart';
import 'package:PiliPlus/models_new/video/video_detail/data.dart';
import 'package:PiliPlus/models_new/video/video_detail/dimension.dart';
import 'package:PiliPlus/models_new/video/video_detail/episode.dart' as ugc;
import 'package:PiliPlus/models_new/video/video_pbp/data.dart';
import 'package:PiliPlus/models_new/video/video_play_info/subtitle.dart';
import 'package:PiliPlus/models_new/video/video_stein_edgeinfo/data.dart';
import 'package:PiliPlus/pages/audio/view.dart';
import 'package:PiliPlus/pages/common/publish/publish_route.dart';
import 'package:PiliPlus/pages/download/download/view.dart';
import 'package:PiliPlus/pages/search/widgets/search_text.dart';
import 'package:PiliPlus/pages/sponsor_block/block_mixin.dart';
import 'package:PiliPlus/pages/video/download_panel/view.dart';
import 'package:PiliPlus/pages/video/introduction/local/controller.dart';
import 'package:PiliPlus/pages/video/introduction/pgc/controller.dart';
import 'package:PiliPlus/pages/video/introduction/ugc/controller.dart';
import 'package:PiliPlus/pages/video/medialist/view.dart';
import 'package:PiliPlus/pages/video/note/view.dart';
import 'package:PiliPlus/pages/video/post_panel/view.dart';
import 'package:PiliPlus/pages/video/send_danmaku/send_format.dart';
import 'package:PiliPlus/pages/video/send_danmaku/view.dart';
import 'package:PiliPlus/plugin/pl_player/controller.dart';
import 'package:PiliPlus/plugin/pl_player/models/data_source.dart';
import 'package:PiliPlus/plugin/pl_player/models/data_status.dart';
import 'package:PiliPlus/plugin/pl_player/models/heart_beat_type.dart';
import 'package:PiliPlus/plugin/pl_player/models/play_status.dart';
import 'package:PiliPlus/services/download/download_service.dart';
import 'package:PiliPlus/pages/video/play_info_request.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/connectivity_utils.dart';
import 'package:PiliPlus/utils/extension/nested_scroll_ext.dart';
import 'package:PiliPlus/utils/page_utils.dart';
import 'package:PiliPlus/utils/path_utils.dart';
import 'package:PiliPlus/utils/platform_utils.dart';
import 'package:PiliPlus/utils/reply_scheme_helper.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:PiliPlus/utils/subtitle_utils.dart';
import 'package:PiliPlus/utils/theme_utils.dart';
import 'package:PiliPlus/utils/utils.dart';
import 'package:PiliPlus/utils/video_utils.dart';
import 'package:collection/collection.dart';
import 'package:dio/dio.dart' show CancelToken, Options;
import 'package:extended_nested_scroll_view/extended_nested_scroll_view.dart'
    show ExtendedNestedScrollViewState, NestedScrollPosition;
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:flutter_volume_controller/flutter_volume_controller.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart' hide Subtitle;

typedef SubtitleData = ({bool isData, String id});

class VideoDetailController extends GetxController
    with GetTickerProviderStateMixin, BlockMixin {
  /// 路由传参
  late final Map args;
  late String bvid;
  late int aid;
  late final RxInt cid;
  int? epId;
  int? seasonId;
  int? pgcType;
  late final String heroTag;
  late final RxString cover;

  // 视频类型 默认投稿视频
  late final VideoType videoType;
  @override
  late final isUgc = videoType == VideoType.ugc;
  VideoType? _actualVideoType;
  late final localIntroCtr = Get.find<LocalIntroController>(tag: heroTag);
  late final ugcIntroCtr = Get.find<UgcIntroController>(tag: heroTag);
  late final pgcIntroCtr = Get.find<PgcIntroController>(tag: heroTag);

  // 页面来源 稍后再看 收藏夹
  late bool isPlayAll;
  late SourceType sourceType;
  late BiliDownloadEntryInfo entry;
  @override
  late bool isFileSource;
  late bool _mediaDesc = false;
  late final RxList<MediaListItemModel> mediaList = <MediaListItemModel>[].obs;
  late String watchLaterTitle;

  /// tabs相关配置
  late TabController tabCtr;

  // 请求返回的视频信息
  PlayUrlModel data = PlayUrlModel();
  final RxBool videoState = false.obs;

  /// 播放器配置 画质 音质 解码格式
  final Rxn<VideoQuality> currentVideoQa = Rxn<VideoQuality>();
  AudioQuality? currentAudioQa;
  VideoDecodeFormatType? currentDecodeFormats;

  // 是否开始自动播放 存在多p的情况下，第二p需要为true
  final RxBool _autoPlay = Pref.autoPlayEnable.obs;

  final videoPlayerKey = GlobalKey();
  final childKey = GlobalKey<MiniScaffoldState>();

  final plPlayerController = PlPlayerController.getInstance()
    ..brightness.value = -1;
  bool get setSystemBrightness => plPlayerController.setSystemBrightness;
  bool get removeSafeArea => plPlayerController.removeSafeArea;
  double get uiScale => plPlayerController.uiScale;

  late VideoItem firstVideo;
  String? videoUrl;
  String? audioUrl;
  Duration? defaultST;
  Duration? playedTime;
  String playedTimePos(bool hasParams) {
    final pos = playedTime?.inMilliseconds;
    if (pos != null && pos > 0) {
      return '${hasParams ? '&' : '?'}t=${pos / 1000}';
    }
    return '';
  }

  // 亮度
  double? brightness;

  int? _rotate = PlatformUtils.isDesktop ? 0 : null;
  int calcRotate(int value) => (_rotate! + value) % 360;
  set rotate(int value) {
    if (_rotate == value) return;
    final player = plPlayerController.videoPlayerController;
    if (player == null) return;
    _rotate = value;
    player.setProperty('video-rotate', _rotate.toString());
  }

  VoidCallback? onShowSettingSheet;
  AnimationController? _toolbarAnimCtr;
  AnimationController get toolbarAnimCtr =>
      _toolbarAnimCtr ??= AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 100),
      );

  Box setting = GStorage.setting;

  // 预设的解码格式
  late List<VideoDecodeFormatType> preferCodecs = Pref.preferCodecs;

  bool get showReply => isFileSource
      ? false
      : isUgc
      ? plPlayerController.showVideoReply
      : plPlayerController.showBangumiReply;

  bool get showRelatedVideo =>
      isFileSource ? false : plPlayerController.showRelatedVideo;

  ScrollController? introScrollCtr;
  ScrollController get effectiveIntroScrollCtr =>
      introScrollCtr ??= ScrollController();

  PlayerStatus? playerStatus;

  late final nestedKey = GlobalKey<ExtendedNestedScrollViewState>();
  ScrollController? _nestedScrollController;
  ScrollController get nestedScrollController =>
      _nestedScrollController ??= ScrollController();

  late double ratio;
  late bool verticalLayout;
  late final RxBool isVertical;
  late final RxDouble scrollRatio = 0.0.obs;

  late double minVideoHeight;
  late double maxVideoHeight;
  late double lastPinnedHeight = maxVideoHeight;

  void onSetVideoConstraints(
    double minVideoHeight,
    double maxVideoHeight,
  ) {
    this.minVideoHeight = minVideoHeight;
    this.maxVideoHeight = maxVideoHeight;
  }

  void _refreshPage() {
    final positions = _nestedScrollController?.positions;
    if (positions == null || positions.isEmpty) return;
    (positions.single as NestedScrollPosition).localJumpTo(0);
    nestedKey.currentState?.refresh();
  }

  void animToTop([_]) {
    nestedKey.currentState?.animToTop();
  }

  bool _needRefreshOnDimensionChanged(bool isVertical) {
    if (isFullScreen) {
      if (PlatformUtils.isMobile) {
        plPlayerController.changeOrientation(isVertical: isVertical);
      }
      return false;
    }
    return true;
  }

  @pragma('vm:notify-debugger-on-exception')
  void _setVideoHeight() {
    try {
      var width = firstVideo.width;
      var height = firstVideo.height;
      if (width == null || height == null) {
        if (isUgc && !isFileSource) {
          final cid = this.cid.value;
          final part = ugcIntroCtr.videoDetail.value.pages?.firstWhereOrNull(
            (e) => e.cid == cid,
          );
          if (part != null && part.dimension != null) {
            final dimension = part.dimension!;
            width = dimension.width;
            height = dimension.height;
          } else {
            return;
          }
        } else {
          return;
        }
      }

      final layoutInfo = Dimension.calcLayoutInfo(width, height);
      final newRatio = layoutInfo.ratio;
      final newIsVertical = layoutInfo.isVertical;
      verticalLayout = layoutInfo.verticalLayout;
      final needsRefresh = ratio != newRatio;
      ratio = newRatio;

      if (_nestedScrollController?.hasClients != true) {
        if (isVertical.rawValue != newIsVertical) {
          isVertical.value = newIsVertical;
          _needRefreshOnDimensionChanged(newIsVertical);
        }
        return;
      }
      if (isVertical.rawValue != newIsVertical) {
        isVertical.value = newIsVertical;
        if (_needRefreshOnDimensionChanged(newIsVertical) || needsRefresh) {
          _refreshPage();
        }
      } else if (needsRefresh) {
        _refreshPage();
      }
    } catch (_) {}
  }

  final isLoginVideo = Accounts.get(AccountType.video).isLogin;

  late final watchProgress = GStorage.watchProgress;
  void cacheLocalProgress() {
    if (plPlayerController.playerStatus.isCompleted) {
      watchProgress.put(cid.value.toString(), entry.totalTimeMilli);
    } else if (playedTime case final playedTime?) {
      watchProgress.put(cid.value.toString(), playedTime.inMilliseconds);
    }
  }

  void _initLocalSkipIfNeeded() {
    if (plPlayerController.enableBlock) {
      resetBlock();
      if (entry.segments case final list? when list.isNotEmpty) {
        handleSBData(list);
      }
    }
  }

  void initFileSource(BiliDownloadEntryInfo entry) {
    this.entry = entry;
    // block
    _initLocalSkipIfNeeded();
    // viewPoint
    if (plPlayerController.showViewPoints) {
      final viewPoints = entry.viewPoints;
      if (viewPoints != null && viewPoints.isNotEmpty) {
        try {
          final duration = (entry.totalTimeMilli / 1000);
          viewPointList.value = viewPoints
              .map((e) => e.toSegment(duration))
              .toList();
        } catch (_) {
          if (kDebugMode) rethrow;
        }
      }
    }
    // subtitle
    final subtitles = entry.subtitles;
    if (subtitles != null && subtitles.isNotEmpty) {
      this.subtitles.assignAll(subtitles);
      vttSubtitlesIndex.value = 0;
    }
    // volume
    volume = entry.volume;
    firstVideo = VideoItem(
      id: entry.preferedVideoQuality,
      quality: VideoQuality.fromCode(entry.preferedVideoQuality),
      width: entry.ep?.width ?? entry.pageData?.width ?? 1,
      height: entry.ep?.height ?? entry.pageData?.height ?? 1,
    );
    if (watchProgress.get(cid.value.toString()) case final int progress?) {
      if (progress >= entry.totalTimeMilli - 400) {
        defaultST = Duration.zero;
      } else {
        defaultST = Duration(milliseconds: progress);
      }
    } else {
      defaultST = Duration.zero;
    }
    data = PlayUrlModel(timeLength: entry.totalTimeMilli);
    _setVideoHeight();
  }

  @override
  void onInit() {
    super.onInit();
    args = Get.arguments;
    videoType = args['videoType'];
    if (videoType == VideoType.pgc) {
      if (!isLoginVideo) {
        _actualVideoType = VideoType.ugc;
      }
    }

    bvid = args['bvid'];
    aid = args['aid'];
    cid = RxInt(args['cid']);
    epId = args['epId'];
    seasonId = args['seasonId'];
    pgcType = args['pgcType'];
    heroTag = args['heroTag'];
    cover = RxString(args['cover'] ?? '');

    final Dimension? dimension = args['dimension'];
    final layoutInfo = dimension?.layoutInfo ?? Dimension.kVideoLayoutInfo;
    ratio = layoutInfo.ratio;
    isVertical = RxBool(layoutInfo.isVertical);
    verticalLayout = layoutInfo.verticalLayout;

    sourceType = args['sourceType'] ?? SourceType.normal;
    isFileSource = sourceType == SourceType.file;
    isPlayAll = sourceType != SourceType.normal && !isFileSource;
    if (isFileSource) {
      initFileSource(args['entry']);
    } else if (isPlayAll) {
      watchLaterTitle = args['favTitle'];
      _mediaDesc = args['desc'];
      getMediaList();
    }

    tabCtr = TabController(
      length: 2,
      vsync: this,
      initialIndex: Pref.defaultShowComment || args.containsKey(rootRpIdKey)
          ? 1
          : 0,
    );
  }

  Future<void> getMediaList({
    bool isReverse = false,
    bool isLoadPrevious = false,
  }) async {
    final count = args['count'];
    if (!isReverse && count != null && mediaList.length >= count) {
      return;
    }
    final res = await UserHttp.getMediaList(
      type: args['mediaType'] ?? sourceType.mediaType,
      bizId: args['mediaId'] ?? -1,
      ps: 20,
      direction: isLoadPrevious ? true : false,
      oid: isReverse
          ? null
          : mediaList.isEmpty
          ? args['isContinuePlaying'] == true
                ? args['oid']
                : null
          : isLoadPrevious
          ? mediaList.first.aid
          : mediaList.last.aid,
      otype: isReverse
          ? null
          : mediaList.isEmpty
          ? null
          : isLoadPrevious
          ? mediaList.first.type
          : mediaList.last.type,
      desc: _mediaDesc,
      sortField: args['sortField'] ?? 1,
      withCurrent: mediaList.isEmpty && args['isContinuePlaying'] == true
          ? true
          : false,
    );
    if (res case Success(:final response)) {
      if (response.mediaList.isNotEmpty) {
        if (isReverse) {
          mediaList.value = response.mediaList;
          for (final item in mediaList) {
            if (item.cid != null) {
              try {
                ugcIntroCtr.onChangeEpisode(item);
              } catch (_) {}
              break;
            }
          }
        } else if (isLoadPrevious) {
          mediaList.insertAll(0, response.mediaList);
        } else {
          mediaList.addAll(response.mediaList);
        }
      }
    } else {
      res.toast();
    }
  }

  void showMediaListPanel(BuildContext context) {
    if (mediaList.isNotEmpty) {
      Widget panel() => MediaListPanel(
        mediaList: mediaList,
        onChangeEpisode: (episode) {
          try {
            ugcIntroCtr.onChangeEpisode(episode);
          } catch (_) {}
        },
        panelTitle: watchLaterTitle,
        bvid: bvid,
        count: args['count'],
        loadMoreMedia: getMediaList,
        desc: _mediaDesc,
        onReverse: () {
          _mediaDesc = !_mediaDesc;
          getMediaList(isReverse: true);
        },
        loadPrevious: args['isContinuePlaying'] == true
            ? () => getMediaList(isLoadPrevious: true)
            : null,
        onDelete:
            sourceType == SourceType.watchLater ||
                (sourceType == SourceType.fav && args['isOwner'] == true)
            ? (item, index) async {
                if (sourceType == SourceType.watchLater) {
                  final res = await UserHttp.toViewDel(aids: item.aid!);
                  if (res.isSuccess) {
                    mediaList.removeAt(index);
                  }
                } else {
                  final res = await FavHttp.favVideo(
                    resources: '${item.aid}:${item.type}',
                    delIds: '${args['mediaId']}',
                  );
                  if (res.isSuccess) {
                    mediaList.removeAt(index);
                    SmartDialog.showToast('取消收藏');
                  } else {
                    res.toast();
                  }
                }
              }
            : null,
      );
      if (plPlayerController.isFullScreen.value || showVideoSheet) {
        PageUtils.showVideoBottomSheet(
          context,
          child: plPlayerController.darkVideoPage
              ? Theme(data: ThemeUtils.darkTheme, child: panel())
              : panel(),
        );
      } else {
        childKey.currentState?.showBottomSheet(
          constraints: const BoxConstraints(),
          (context) => panel(),
        );
      }
    } else {
      getMediaList();
    }
  }

  bool isPortrait = true;

  bool get horizontalScreen => plPlayerController.horizontalScreen;

  bool get showVideoSheet =>
      (!horizontalScreen && !isPortrait) || plPlayerController.isDesktopPip;

  @override
  late final RxString videoLabel = ''.obs;
  @override
  int? get timeLength => data.timeLength;

  bool _covered = false;
  bool get _active =>
      !_covered && !isClosed && PlPlayerController.playOwner?.tag == heroTag;

  @override
  bool get ownsPlayer =>
      _active && videoState.value && plPlayerController.cid == cid.value;

  void coverPlayer() {
    _covered = true;
    _cancelVideoUrl();
    _playInfoRequest.interrupt();
    _subtitleRequest++;
    _subtitleToken?.cancel();
    _trendToken?.cancel();
    videoState.value = false;
    cancelBlockListener();
  }

  void restorePlayer() {
    _covered = false;
    if (!isFileSource && videoUrl == null) {
      unawaited(queryVideoUrl());
    } else if (autoPlay || plPlayerController.preInitPlayer) {
      unawaited(
        playerInit(autoplay: autoPlay && (playerStatus?.isPlaying ?? true)),
      );
    }
  }

  @override
  BlockConfigMixin get blockConfig => plPlayerController;
  @override
  Player? get player => plPlayerController.videoPlayerController;
  @override
  bool get isFullScreen => plPlayerController.isFullScreen.value;
  @override
  bool get autoPlay => _autoPlay.value;
  set autoPlay(bool value) => _autoPlay.value = value;
  @override
  bool get preInitPlayer => plPlayerController.preInitPlayer;
  @override
  int get currPosInMilliseconds =>
      defaultST?.inMilliseconds ?? plPlayerController.positionInMilliseconds;
  @override
  Future<void> onSeek(Duration duration) => plPlayerController.seekTo(duration);

  @override
  Widget buildItem(Object item, Animation<double> animation) {
    final theme = ThemeUtils.theme;
    return Align(
      alignment: Alignment.centerLeft,
      child: SlideTransition(
        position: animation.drive(
          Tween<Offset>(
            begin: const Offset(-1.0, 0.0),
            end: Offset.zero,
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.only(top: 5),
          child: GestureDetector(
            onHorizontalDragUpdate: (DragUpdateDetails details) {
              if (details.delta.dx < 0) {
                onRemoveItem(listData.indexOf(item), item);
              }
            },
            child: SearchText(
              bgColor: theme.colorScheme.secondaryContainer.withValues(
                alpha: 0.8,
              ),
              textColor: theme.colorScheme.onSecondaryContainer,
              padding: const .symmetric(horizontal: 8, vertical: 4),
              fontSize: 14,
              text: item is SegmentModel
                  ? '跳过: ${item.segmentType.shortTitle}'
                  : '上次看到第${(item as int) + 1}P，点击跳转',
              onTap: (_) {
                if (item is int) {
                  try {
                    final part = ugcIntroCtr.videoDetail.value.pages![item];
                    ugcIntroCtr.onChangeEpisode(part);
                    SmartDialog.showToast('已跳至第${item + 1}P');
                  } catch (e) {
                    if (kDebugMode) debugPrint('$e');
                    SmartDialog.showToast('跳转失败');
                  }
                  onRemoveItem(listData.indexOf(item), item);
                } else if (item is SegmentModel) {
                  onSkip(item);
                  onRemoveItem(listData.indexOf(item), item);
                }
              },
            ),
          ),
        ),
      ),
    );
  }

  DanmakuSendFormat? _dmConfig;
  String? _savedDanmaku;
  (int, int)? _draftKey;
  bool _sendingDanmaku = false;

  /// A confirmed post belongs to the original episode and account. Waiting for
  /// the route to finish also allows the keyboard and texture to settle.
  Future<void> showShootDanmakuSheet() async {
    if (_sendingDanmaku || isClosed) return;
    final player = plPlayerController;
    final oid = cid.value;
    if (player.dmState.contains(oid)) {
      SmartDialog.showToast('UP主已关闭弹幕');
      return;
    }
    final account = Accounts.main;
    final owner = account.mid;
    final video = bvid;
    final episode = _episodeRevision;
    bool sameEpisode() =>
        !isClosed &&
        episode == _episodeRevision &&
        oid == cid.value &&
        video == bvid;
    bool sameAccount() =>
        identical(account, Accounts.main) && owner == account.mid;
    if (_draftKey != (oid, owner)) {
      _savedDanmaku = null;
      _dmConfig = null;
      _draftKey = (oid, owner);
    }
    final wasPlaying =
        ownsPlayer && _autoPlay.value && player.playerStatus.isPlaying;
    _sendingDanmaku = true;
    try {
      if (wasPlaying) await player.pause();
      if (!sameEpisode() || !sameAccount() || _covered) return;
      final progress = player.cid == oid
          ? player.positionInMilliseconds.clamp(0, 0x7fffffff)
          : 0;
      final revision = player.seekRevision;
      final initial =
          (_savedDanmaku?.isNotEmpty == true ? _dmConfig : null) ??
          DanmakuSendFormat.preset ??
          _dmConfig ??
          DanmakuSendFormat.standard;
      final route = PublishRoute<SentDanmaku>(
        pageBuilder: (context, animation, secondaryAnimation) {
          final child = SendDanmakuPanel(
            initialValue: _savedDanmaku,
            initialFormat: initial,
            vip: Accounts.isMainVip,
            onSave: (text) => _savedDanmaku = text,
            onSaveFormat: (format) => _dmConfig = format,
            post: (submission) async {
              if (!sameEpisode() || !sameAccount()) {
                return const Error('当前视频或账号已切换，请重新打开弹幕面板');
              }
              if (!account.isLogin) return const Error('请先登录后再发送弹幕');
              final format = submission.format;
              if (format.colorful && !Accounts.isMainVip) {
                return const Error('当前账号无法发送会员渐变色，请选择普通颜色');
              }
              return DanmakuHttp.shootDanmaku(
                oid: oid,
                bvid: video,
                progress: progress,
                msg: submission.text,
                mode: format.mode,
                fontSize: format.fontSize,
                color: format.colorful ? null : format.rgb,
                colorful: format.colorful,
              );
            },
          );
          return player.darkVideoPage
              ? Theme(data: ThemeUtils.darkTheme, child: child)
              : child;
        },
      );
      final sent = await Get.key.currentState!.push(route);
      await route.completed;
      if (!sameEpisode() || !sameAccount() || _covered) return;
      if (wasPlaying && ownsPlayer && player.visible) unawaited(player.play());
      if (sent == null) return;
      _savedDanmaku = null;
      if (!ownsPlayer || !player.visible) {
        SmartDialog.showToast('发送成功，当前播放器不可见');
        return;
      }
      final item = sent.submission.confirmed(
        id: sent.id,
        midHash: player.midHash,
      );
      player.sentEchoes.record(
        cid: oid,
        owner: owner,
        progress: progress,
        revision: revision,
        item: item,
      );
      bool enabled() =>
          player.enableShowDanmaku.value && player.danmakuOpacity.value > 0;
      final inserted = await deliverSentDanmaku(
        current: () =>
            sameEpisode() &&
            sameAccount() &&
            ownsPlayer &&
            enabled() &&
            player.visible &&
            revision == player.seekRevision,
        insert: () => player.danmakuController?.addDanmaku(item) ?? false,
      );
      if (!sameEpisode() || !sameAccount() || !ownsPlayer) return;
      SmartDialog.showToast(
        inserted
            ? '发送成功'
            : !enabled()
            ? '发送成功，本机已关闭弹幕或透明度为零'
            : '发送成功，当前画面未显示这条弹幕',
      );
    } finally {
      _sendingDanmaku = false;
    }
  }

  VideoItem findVideoByQa(int qa, {bool setCodecs = false}) {
    final tracks = data.dash?.video;
    if (tracks == null || !tracks.any((v) => v.id == qa)) return firstVideo;
    // A fallback on a restricted tier must not become a manual preference.
    final (format, track) = VideoUtils.selectTrack(
      tracks,
      qa,
      tvCodecOrder(preferCodecs, _capabilities),
      manual: _manualCodec,
    );
    if (setCodecs) currentDecodeFormats = format;
    return track;
  }

  /// 更新画质、音质
  Map<VideoDecodeFormatType, bool> _capabilities = const {};
  var _frameBudget = FrameRecoveryBudget();
  final _failedCodecs = <VideoDecodeFormatType>{};
  VideoDecodeFormatType? _manualCodec;
  VoidCallback? _remember;
  int get _decoderKey => plPlayerController.hwdec?.hashCode ?? 0;

  void selectCodec(VideoDecodeFormatType format) {
    if (isClosed || isQuerying || isFileSource || !ownsPlayer) return;
    _manualCodec = format;
    updatePlayer();
  }

  bool _switchCodec(Duration confirmed) {
    if (!ownsPlayer ||
        isQuerying ||
        (_manualCodec != null && currentDecodeFormats == _manualCodec) ||
        isFileSource) {
      return false;
    }
    final videos = data.dash?.video;
    final quality = firstVideo.id;
    if (videos == null) return false;
    final current = currentDecodeFormats;
    if (current == null) return false;
    _failedCodecs.add(current);
    for (final codec in tvCodecOrder(
      preferCodecs,
      _capabilities,
      current: currentDecodeFormats,
      switchCodec: true,
    )) {
      if (_failedCodecs.contains(codec) || _capabilities[codec] == false) {
        continue;
      }
      final next = videos
          .where(
            (v) =>
                v.id == quality &&
                codec.codes.any((v.codecs ?? '').startsWith) &&
                v.playUrls.isNotEmpty,
          )
          .firstOrNull;
      if (next == null) continue;
      _remember = tvCodecHints.afterRecovery(
        cid: cid.value,
        quality: quality,
        decoder: _decoderKey,
        original: _failedCodecs.first,
        working: codec,
        reason: 'FRAME_STALL',
      );
      firstVideo = next;
      currentDecodeFormats = codec;
      videoUrl = VideoUtils.getCdnUrl(next.playUrls);
      defaultST = confirmed;
      unawaited(playerInit(autoplay: true));
      return true;
    }
    return false;
  }

  void updatePlayer() {
    final currentVideoQa = this.currentVideoQa.value;
    if (currentVideoQa == null || isFileSource || isClosed || isQuerying) {
      return;
    }
    if (data.dash?.video?.any((v) => v.id == currentVideoQa.code) != true) {
      this.currentVideoQa.value = firstVideo.quality;
      SmartDialog.showToast('当前片源没有这档画质');
      return;
    }
    _autoPlay.value = true;
    _frameBudget = FrameRecoveryBudget();
    _failedCodecs.clear();
    _remember = null;
    playedTime = plPlayerController.videoPlayerController?.state.position;
    plPlayerController
      ..isBuffering.value = false
      ..buffered.value = 0;

    if (currentVideoQa.code != firstVideo.id ||
        (_manualCodec != null && _manualCodec != currentDecodeFormats)) {
      firstVideo = findVideoByQa(currentVideoQa.code, setCodecs: true);
    }
    videoUrl = VideoUtils.getCdnUrl(firstVideo.playUrls);

    /// 根据currentAudioQa 重新设置audioUrl
    if (currentAudioQa != null && data.dash?.audio?.isNotEmpty == true) {
      final firstAudio = data.dash!.audio!.firstWhere(
        (i) => i.id == currentAudioQa!.code,
        orElse: () => data.dash!.audio!.first,
      );
      audioUrl = VideoUtils.getCdnUrl(firstAudio.playUrls, isAudio: true);
    }

    playerInit();
  }

  Future<void>? initPlayerIfNeeded(bool autoFullScreenFlag) {
    if (_autoPlay.value ||
        (plPlayerController.preInitPlayer && !plPlayerController.processing) &&
            (isFileSource
                ? true
                : videoPlayerKey.currentState?.mounted == true)) {
      return playerInit(
        autoFullScreenFlag: autoFullScreenFlag && _autoPlay.value,
      );
    }
    return null;
  }

  NetworkSource _mediaSource({bool allowRefresh = true}) => _makeNetworkSource(
    data: data,
    firstVideo: firstVideo,
    videoUrl: videoUrl!,
    audioUrl: audioUrl,
    audioCode: currentAudioQa?.code,
    allowRefresh: allowRefresh,
  );

  NetworkSource _makeNetworkSource({
    required PlayUrlModel data,
    required VideoItem firstVideo,
    required String videoUrl,
    required String? audioUrl,
    required int? audioCode,
    bool allowRefresh = true,
  }) {
    final account = Accounts.video;
    final dash = data.dash;
    final files = data.durl;
    Iterable<String> videoCandidates = VideoUtils.recoveryUrls(
      firstVideo.playUrls,
    );
    if (dash?.video?.isNotEmpty != true && files != null && files.isNotEmpty) {
      if (files.length == 1) {
        videoCandidates = VideoUtils.recoveryUrls(files.single.playUrls);
      } else {
        // Keep the full timeline on retry even if only one part has a backup.
        final alternatives = <String>[];
        for (var i = 0; i < 2; i++) {
          alternatives.add(
            progressivePlaylist([
              for (final part in files)
                (
                  url: part.playUrls.elementAtOrNull(i) ?? part.playUrls.first,
                  durationMs: part.length ?? 0,
                ),
            ]),
          );
        }
        videoCandidates = alternatives;
      }
    }
    final audio = dash?.audio
        ?.where(
          (track) =>
              track.id == audioCode ||
              (audioUrl != null && track.playUrls.contains(audioUrl)),
        )
        .firstOrNull;
    return NetworkSource(
      videoSource: videoUrl,
      audioSource: audioUrl,
      codec: firstVideo.codecs,
      quality: firstVideo.id,
      audioId: audio?.id,
      refresh: allowRefresh
          ? (token, current) => _renewPlaySource(
              token,
              () => current() && identical(account, Accounts.video),
              () => identical(account, Accounts.video),
            )
          : null,
      videoCandidates: videoCandidates,
      audioCandidates: audio == null
          ? const []
          : VideoUtils.recoveryUrls(audio.playUrls),
    );
  }

  /// Keep the existing player, settings and progress while fetching a new
  /// lease. Never publish an update prepared for a previous page/account.
  Future<RenewedSource?> _renewPlaySource(
    CancelToken token,
    bool Function() current,
    bool Function() sameAccount,
  ) async {
    if (!ownsPlayer || isQuerying || isFileSource || !current()) return null;
    final episode = (bvid, cid.value, epId, _episodeRevision);
    final before = data;
    final request = _qualityRequest;
    final language = currLang.value;
    final quality = currentVideoQa.value?.code ?? firstVideo.id;
    final codec = currentDecodeFormats;
    final audio = currentAudioQa?.code;
    final chosen = _manualCodec;
    bool pageCurrent() =>
        ownsPlayer &&
        !isQuerying &&
        sameAccount() &&
        identical(before, data) &&
        identical(request, _qualityRequest) &&
        episode == (bvid, cid.value, epId, _episodeRevision) &&
        currLang.value == language &&
        currentDecodeFormats == codec &&
        chosen == _manualCodec &&
        (currentVideoQa.value?.code ?? firstVideo.id) == quality &&
        currentAudioQa?.code == audio;
    bool valid() => !token.isCancelled && current() && pageCurrent();

    final result = await _getVideoUrl(quality, token, language);
    if (!valid() || result is! Success<PlayUrlModel>) return null;
    final response = result.response;
    if (response.dash?.video?.isNotEmpty == true) {
      await VideoUtils.supplementQualities(
        response,
        quality,
        (q) async =>
            (await _getVideoUrl(q, token, language)).dataOrNull?.dash?.video,
        current: valid,
      );
    }
    if (!valid()) return null;
    final stream = VideoUtils.resolveStreams(
      response,
      quality: quality,
      audioQuality: audio ?? plPlayerController.cacheAudioQa,
      codecs: [
        ?codec,
        ...tvCodecOrder(preferCodecs, _capabilities).where((c) => c != codec),
      ],
    );
    // A refresh must not silently discard a manually selected stream.
    if (stream.video.id != quality ||
        (chosen != null && codec == chosen && stream.codec != chosen) ||
        (audio != null && stream.audio?.code != audio) ||
        (language != null &&
            response.curLanguage != null &&
            language != response.curLanguage)) {
      return null;
    }
    final fresh = _makeNetworkSource(
      data: response,
      firstVideo: stream.video,
      videoUrl: stream.videoUrl,
      audioUrl: stream.audioUrl,
      audioCode: stream.audio?.code,
    );
    return (
      source: fresh,
      current: pageCurrent,
      commit: () {
        if (!pageCurrent()) return false;
        _commitStream(response, stream, language);
        return true;
      },
    );
  }

  void _commitStream(
    PlayUrlModel response,
    SelectedStreams stream,
    String? language,
  ) {
    _remember = null;
    data = response;
    firstVideo = stream.video;
    currentDecodeFormats = stream.codec;
    currentVideoQa.value = firstVideo.quality;
    currentAudioQa = stream.audio;
    videoUrl = stream.videoUrl;
    audioUrl = stream.audioUrl;
    languages.value = data.language?.items;
    currLang.value = data.curLanguage ?? language;
    volume = data.volume;
    _setVideoHeight();
  }

  Future<void> retryPlayback() async {
    if (!_active || isQuerying || plPlayerController.processing) return;
    _autoPlay.value = true;
    _frameBudget = FrameRecoveryBudget();
    _failedCodecs.clear();
    defaultST = plPlayerController.resumePosition;
    if (isFileSource) {
      await playerInit(autoplay: true);
    } else {
      await queryVideoUrl(fromReset: true);
    }
  }

  Future<void> playerInit({
    bool? autoplay,
    bool allowRefresh = true,
    bool autoFullScreenFlag = false,
  }) async {
    if (!_active || !isFileSource && videoUrl == null) return;
    final request = _qualityRequest;
    final episode = (bvid, cid.value);
    bool current() =>
        _active &&
        identical(request, _qualityRequest) &&
        episode == (bvid, cid.value);
    Duration? seek = defaultST ?? playedTime;
    if (seek == .zero) seek = null;
    seek ??= getFirstSegment();
    await plPlayerController.setDataSource(
      isFileSource
          ? FileSource.fromEntry(entry)
          : _mediaSource(allowRefresh: allowRefresh),
      frameBudget: isFileSource ? null : _frameBudget,
      changeCodec: _switchCodec,
      rememberCodec: _remember,
      seekTo: seek,
      duration: data.timeLength == null
          ? null
          : Duration(milliseconds: data.timeLength!),
      isVertical: isVertical.value,
      aid: aid,
      bvid: bvid,
      cid: cid.value,
      autoplay: autoplay ?? _autoPlay.value,
      epid: isUgc ? null : epId,
      seasonId: isUgc ? null : seasonId,
      pgcType: isUgc ? null : pgcType,
      videoType: videoType,
      onInit: () {
        if (!current()) return;
        videoState.value = true;
        final subtitle = vttSubtitlesIndex.value;
        if (subtitle >= 0) unawaited(setSubtitle(subtitle));
      },
      width: firstVideo.width,
      height: firstVideo.height,
      volume: volume,
      autoFullScreenFlag: autoFullScreenFlag,
      rotate: _rotate,
    );

    if (!current()) return;
    if (plPlayerController.dataStatus.error) {
      videoState.value = false;
      _autoPlay.value = false;
      return;
    }

    if (plPlayerController.enableBlock) {
      initSkip();
    }

    if (!isFileSource) {
      if (vttSubtitlesIndex.value == -1) {
        unawaited(ensurePlayInfo());
      }

      if (plPlayerController.showDmChart && dmTrend.value == null) {
        _getDmTrend();
      }
    }

    defaultST = null;
  }

  bool isQuerying = false;

  final languages = Rxn<List<LanguageItem>>();
  final currLang = Rxn<String>();
  void setLanguage(String language) {
    if (currLang.value == language) return;
    if (!isLoginVideo) {
      SmartDialog.showToast('账号未登录');
      return;
    }
    currLang.value = language;
    queryVideoUrl(fromReset: true);
  }

  CancelToken? _qualityRequest;
  void _cancelVideoUrl() {
    _qualityRequest?.cancel();
    _qualityRequest = null;
    isQuerying = false;
  }

  Future<LoadingState<PlayUrlModel>> _getVideoUrl(
    int quality,
    CancelToken token,
    String? language,
  ) => VideoHttp.videoUrl(
    cid: cid.value,
    bvid: bvid,
    qn: quality,
    epid: epId,
    seasonId: seasonId,
    tryLook: plPlayerController.tryLook,
    videoType: _actualVideoType ?? videoType,
    language: language,
    voiceBalance: plPlayerController.enableAudioNormalization,
    cancelToken: token,
  );

  Volume? volume;

  /// The active source owns its requests, including optional format lookups.
  Future<void> queryVideoUrl({
    bool fromReset = false,
    bool autoFullScreenFlag = false,
  }) async {
    if (!_active) return;
    if (isFileSource) return initPlayerIfNeeded(autoFullScreenFlag);
    if (isQuerying && !fromReset) return;
    _cancelVideoUrl();
    final token = _qualityRequest = CancelToken();
    final episode = (bvid, cid.value);
    final account = Accounts.video;
    final language = currLang.value;
    final preserve = fromReset && videoUrl != null && videoState.value;
    bool current() =>
        _active &&
        !token.isCancelled &&
        identical(token, _qualityRequest) &&
        episode == (bvid, cid.value);

    void fail(String message) {
      if (!current()) return;
      if (preserve) {
        currLang.value = data.curLanguage;
      } else {
        _autoPlay.value = false;
        videoState.value = false;
        if (plPlayerController.isFullScreen.value) {
          plPlayerController.triggerFullScreen(status: false);
        }
      }
      SmartDialog.showToast(message);
    }

    bool valid() {
      if (!current()) return false;
      if (identical(account, Accounts.video)) return true;
      fail('播放账号已变更，请重新加载');
      token.cancel();
      return false;
    }

    isQuerying = true;
    try {
      if (plPlayerController.enableSponsorBlock && isBlock && !fromReset) {
        querySponsorBlock(bvid: bvid, cid: cid.value);
      }
      if (PlatformUtils.isMobile || Platform.isLinux) {
        final isWiFi = await ConnectivityUtils.isWiFi;
        if (!valid()) return;
        if (plPlayerController.cacheVideoQa == null) {
          plPlayerController
            ..cacheVideoQa = isWiFi
                ? Pref.defaultVideoQa
                : Pref.defaultVideoQaCellular
            ..cacheAudioQa = isWiFi
                ? Pref.defaultAudioQa
                : Pref.defaultAudioQaCellular;
        }
        preferCodecs = isWiFi ? Pref.preferCodecs : Pref.preferCodecsCellular;
      }
      final result = await _getVideoUrl(
        VideoQuality.hdrVivid.code,
        token,
        language,
      ).timeout(const Duration(seconds: 15));
      if (!valid()) return;
      if (result is! Success<PlayUrlModel>) {
        fail(result.toString());
        return;
      }
      final response = result.response;
      final quality = plPlayerController.cacheVideoQa ?? Pref.defaultVideoQa;
      if (response.dash?.video?.isNotEmpty == true) {
        await VideoUtils.supplementQualities(
          response,
          quality,
          (q) async =>
              (await _getVideoUrl(q, token, language)).dataOrNull?.dash?.video,
          current: () => current() && identical(account, Accounts.video),
        );
        if (!valid()) return;
      }
      if (Platform.isAndroid && plPlayerController.hwdec != null) {
        _capabilities = await tvVideoCodecs.probe();
        if (!valid()) return;
      }
      final order = tvCodecOrder(preferCodecs, _capabilities);
      var stream = VideoUtils.resolveStreams(
        response,
        quality: quality,
        audioQuality: plPlayerController.cacheAudioQa,
        codecs: order,
      );
      final currentFormat = stream.codec;
      final hint =
          _manualCodec ??
          (currentFormat == null
              ? null
              : tvCodecHints.lookup(
                  cid: cid.value,
                  quality: stream.video.id,
                  decoder: _decoderKey,
                  original: currentFormat,
                ));
      if (hint != null && hint != stream.codec) {
        stream = VideoUtils.resolveStreams(
          response,
          quality: quality,
          audioQuality: plPlayerController.cacheAudioQa,
          codecs: [hint, ...order],
        );
      }
      _commitStream(response, stream, language);

      if (!fromReset) {
        final progress = args.remove('progress');
        final offset = progress is int && progress >= 0
            ? progress
            : data.lastPlayTime;
        defaultST = Duration(milliseconds: offset);
      }
      if (!isUgc && !fromReset && plPlayerController.enablePgcSkip) {
        if (data.clipInfoList case final clipInfoList?) {
          resetBlock();
          handleSBData(clipInfoList);
        }
      }
      if (data.acceptDesc?.contains('试看') == true) {
        SmartDialog.showToast(
          '该视频为专属视频，仅提供试看',
          displayTime: const Duration(seconds: 3),
        );
      }
      await initPlayerIfNeeded(autoFullScreenFlag);
    } on TimeoutException {
      fail('获取播放地址超时，请重试');
      token.cancel();
    } on FormatException catch (e) {
      fail('视频片段地址缺失' == e.message ? '视频片段地址缺失，请重试' : '当前视频暂无可用播放地址');
    } catch (e, stack) {
      if (current()) {
        if (kDebugMode) debugPrint('video source: ${e.runtimeType}\n$stack');
        fail('加载视频失败，请重试');
      }
    } finally {
      if (identical(token, _qualityRequest)) isQuerying = false;
    }
  }

  final _drafts = <(String, int), List<PostSegmentModel>>{};
  List<PostSegmentModel> get postList =>
      _drafts.putIfAbsent((bvid, cid.value), () => <PostSegmentModel>[]);
  void onBlock(BuildContext context) {
    if (postList.isEmpty) {
      postList.add(
        PostSegmentModel(
          segment: Pair(
            first: 0,
            second: plPlayerController.positionInMilliseconds / 1000,
          ),
          category: SegmentType.sponsor,
          actionType: ActionType.skip,
        ),
      );
    }
    if (plPlayerController.isFullScreen.value || showVideoSheet) {
      final child = PostPanel(
        enableSlide: false,
        videoDetailController: this,
        plPlayerController: plPlayerController,
      );
      PageUtils.showVideoBottomSheet(
        context,
        child: plPlayerController.darkVideoPage
            ? Theme(data: ThemeUtils.darkTheme, child: child)
            : child,
      );
    } else {
      childKey.currentState?.showBottomSheet(
        constraints: const BoxConstraints(),
        (context) => PostPanel(
          videoDetailController: this,
          plPlayerController: plPlayerController,
        ),
      );
    }
  }

  late final showVP = true.obs;
  late final viewPointList = <ViewPointSegment>[].obs;

  final RxList<Subtitle> subtitles = RxList<Subtitle>();
  final Map<int, SubtitleData> vttSubtitles = {};
  late final vttSubtitlesIndex = (-1).obs;
  int _episodeRevision = 0;
  int _subtitleRequest = 0;
  CancelToken? _subtitleToken;
  CancelToken? _trendToken;

  void _cancelEpisode() {
    _cancelVideoUrl();
    _episodeRevision++;
    _edgeRequest++;
    _playInfoRequest.reset();
    _subtitleRequest++;
    _subtitleToken?.cancel();
    _trendToken?.cancel();
  }

  Future<SubtitleData?> loadFileSubtitle({
    required String path,
    required String fileName,
    int? index,
  }) async {
    SubtitleData? data;
    final source = _episodeRevision;
    final length = index ?? subtitles.length;
    if (SubtitleUtils.isJson(fileName)) {
      final request = _subtitleRequest;
      final bytes = await File(path).readAsBytes();
      bool stale() =>
          !_active || source != _episodeRevision || request != _subtitleRequest;
      if (stale()) return null;
      final sub = await SubtitleUtils.decode(bytes);
      if (stale()) return null;
      data = (isData: true, id: sub);
      vttSubtitles[length] = data;
    } else {
      data = (isData: false, id: path);
      vttSubtitles[length] = data;
    }
    return data;
  }

  // 设定字幕轨道
  Future<void> setSubtitle(int index) async {
    if (!_active || index > subtitles.length) return;
    if (!ownsPlayer) {
      // Metadata can arrive before the native player opens. Retain the
      // selection locally and apply it in onInit for this episode only.
      vttSubtitlesIndex.value = index;
      return;
    }
    _subtitleToken?.cancel();
    _subtitleToken = null;
    final request = ++_subtitleRequest;
    final source = _episodeRevision;
    final player = plPlayerController.videoPlayerController;
    bool stale() =>
        !ownsPlayer ||
        request != _subtitleRequest ||
        source != _episodeRevision ||
        !identical(player, plPlayerController.videoPlayerController);
    try {
      if (index <= 0) {
        await player?.setSubtitleTrack(.no());
        if (!stale()) vttSubtitlesIndex.value = index;
        return;
      }

      final sub = subtitles[index - 1];
      var track = vttSubtitles[index - 1];
      if (track == null) {
        if (sub is LocalSubtitle) {
          track = await loadFileSubtitle(
            path: sub.path,
            fileName: PathUtils.subtitleExt,
            index: index - 1,
          );
        } else if (sub.subtitleUrl?.isNotEmpty == true) {
          final token = _subtitleToken = CancelToken();
          final result = await VideoHttp.getSubtitles(
            sub.subtitleUrl!,
            cancelToken: token,
          );
          if (result != null) track = (isData: true, id: result);
        }
      }
      if (stale() || subtitles.elementAtOrNull(index - 1) != sub) return;
      if (track == null) throw const FormatException('没有字幕内容');
      vttSubtitles[index - 1] = track;
      final uri = track.isData ? 'memory://${track.id}' : track.id;
      await player?.setSubtitleTrack(
        SubtitleTrack(uri, sub.lanDoc, sub.lan, uri: true),
      );
      if (!stale()) vttSubtitlesIndex.value = index;
    } catch (_) {
      if (!stale()) {
        if (index > 0) vttSubtitles.remove(index - 1);
        SmartDialog.showToast('字幕加载失败，可重新选择字幕');
      }
    } finally {
      if (request == _subtitleRequest) _subtitleToken = null;
    }
  }

  // interactive video
  int? graphVersion;
  EdgeInfoData? steinEdgeInfo;
  late final RxBool showSteinEdgeInfo = false.obs;

  int _edgeRequest = 0;

  Future<void> getSteinEdgeInfo([int? edgeId]) {
    return _loadSteinEdge(edgeId, ++_edgeRequest);
  }

  Future<void> _loadSteinEdge(int? edgeId, int request) async {
    steinEdgeInfo = null;
    try {
      final res = await Request().get(
        '/x/stein/edgeinfo_v2',
        queryParameters: {
          'bvid': bvid,
          'graph_version': graphVersion,
          'edge_id': ?edgeId,
        },
      );
      if (isClosed || request != _edgeRequest) return;
      if (res.data['code'] == 0) {
        steinEdgeInfo = EdgeInfoData.fromJson(res.data['data']);
      } else {
        if (kDebugMode) {
          debugPrint('getSteinEdgeInfo error: ${res.data['message']}');
        }
      }
    } catch (e) {
      if (kDebugMode) debugPrint('getSteinEdgeInfo: $e');
    }
  }

  late bool continuePlayingPart = Pref.continuePlayingPart;

  final _playInfoRequest = PlayInfoRequest();

  Future<bool> ensurePlayInfo() {
    if (!_active || isFileSource) return Future.value(false);
    return _playInfoRequest.ensure(_queryPlayInfo);
  }

  Future<bool> _queryPlayInfo(CancelToken token) async {
    final current = (bvid, cid.value);
    final selection = _subtitleRequest;
    final account = Accounts.video;
    bool stale() =>
        token.isCancelled ||
        !_active ||
        current != (bvid, cid.value) ||
        !identical(account, Accounts.video);
    final res = await VideoHttp.playInfo(
      bvid: bvid,
      cid: cid.value,
      seasonId: seasonId,
      epId: epId,
      cancelToken: token,
    );
    if (stale()) return false;
    if (res case Success(:final response)) {
      // interactive video
      if (isUgc && graphVersion == null) {
        try {
          if ((response.interaction?.graphVersion ?? 0) > 0 ||
              ugcIntroCtr.videoDetail.value.rights?.isSteinGate == 1) {
            graphVersion = response.interaction?.graphVersion;
            getSteinEdgeInfo();
          }
        } catch (e) {
          if (kDebugMode) debugPrint('handle stein: $e');
        }
      }

      if (isUgc && continuePlayingPart) {
        continuePlayingPart = false;
        final lastCid = response.lastPlayCid;
        if (lastCid != null && lastCid != 0 && lastCid != cid.value) {
          try {
            final pages = ugcIntroCtr.videoDetail.value.pages;
            if (pages != null && pages.length > 1) {
              final index = pages.indexWhere((item) => item.cid == lastCid);
              if (index != -1) {
                onAddItem(index);
              }
            }
          } catch (_) {}
        }
      }

      if (stale()) return false;
      if (response.viewPoints case final points?
          when points.isNotEmpty &&
              (points.last.to ?? 0) > 0 &&
              plPlayerController.showViewPoints) {
        final total = data.timeLength ?? 0;
        final duration = total > 0
            ? total / 1000
            : (points.last.to ?? 0).toDouble();
        viewPointList.value = points
            .where((e) => (e.from ?? 0) < duration)
            .map((e) => e.toSegment(duration))
            .toList();
      }
      var tracks = response.subtitle?.subtitles;
      if ((tracks == null || tracks.isEmpty) && !Accounts.main.isLogin) {
        final dm = await DmGrpc.dmView(aid, cid.value, cancelToken: token);
        if (stale()) return false;
        if (dm case Success(:final response)) {
          tracks = DmGrpc.dmViewToSubtitle(response);
        } else {
          return false;
        }
      }
      if (selection != _subtitleRequest) return true;
      if (tracks != null && tracks.isNotEmpty) {
        await _setSubtitle(tracks);
      } else if (response.subtitle?.incomplete == true) {
        return false;
      } else {
        vttSubtitlesIndex.value = 0;
      }
      return !stale();
    }
    return false;
  }

  Future<void> _setSubtitle(List<Subtitle> sub) async {
    final selection = _subtitleRequest;
    subtitles.value = sub;
    final human = sub.indexWhere((item) => !item.isAi) + 1;
    Future<bool> muted() async {
      if (!PlatformUtils.isMobile) return false;
      try {
        final volume = await FlutterVolumeController.getVolume();
        return volume != null && volume <= 0;
      } catch (_) {
        return false;
      }
    }

    final idx = switch (Pref.subtitlePreferenceV2) {
      .off => 0,
      .on => 1,
      .withoutAi => human,
      .auto => !sub.first.isAi || await muted() ? 1 : 0,
    };
    if (isClosed || selection != _subtitleRequest) return;
    await setSubtitle(idx);
  }

  void updateMediaListHistory(int aid) {
    if (args['sortField'] != null) {
      VideoHttp.medialistHistory(
        desc: _mediaDesc ? 1 : 0,
        oid: aid,
        upperMid: args['mediaId'],
      );
    }
  }

  void makeHeartBeat() {
    if (plPlayerController.enableHeart &&
        !plPlayerController.playerStatus.isCompleted &&
        playedTime != null) {
      try {
        plPlayerController.makeHeartBeat(
          data.timeLength != null
              ? (data.timeLength! - playedTime!.inMilliseconds).abs() <= 1000
                    ? -1
                    : playedTime!.inSeconds
              : playedTime!.inSeconds,
          type: HeartBeatType.completed,
          isManual: true,
          aid: aid,
          bvid: bvid,
          cid: cid.value,
          epid: isUgc ? null : epId,
          seasonId: isUgc ? null : seasonId,
          pgcType: isUgc ? null : pgcType,
          videoType: videoType,
        );
      } catch (_) {}
    }
  }

  @override
  void onClose() {
    _cancelEpisode();
    cid.close();
    if (isFileSource) {
      cacheLocalProgress();
    }
    introScrollCtr?.dispose();
    introScrollCtr = null;
    tabCtr.dispose();
    _nestedScrollController?.dispose();
    subtitles.clear();
    vttSubtitles.clear();
    _toolbarAnimCtr?.dispose();
    _toolbarAnimCtr = null;
    onShowSettingSheet = null;
    super.onClose();
  }

  void onReset({bool isStein = false}) {
    _cancelEpisode();
    if (isFileSource) {
      cacheLocalProgress();
    }

    _failedCodecs.clear();
    _frameBudget = FrameRecoveryBudget();
    _manualCodec = null;
    _remember = null;
    playedTime = null;
    defaultST = null;
    videoUrl = null;
    audioUrl = null;
    data = PlayUrlModel();
    videoState.value = false;

    // danmaku
    _savedDanmaku = null;

    // subtitle
    subtitles.clear();
    vttSubtitlesIndex.value = -1;
    vttSubtitles.clear();

    // sponsor block
    if (blockConfig.enableBlock) {
      resetBlock();
    }

    // view point
    if (plPlayerController.showViewPoints) {
      viewPointList.clear();
    }

    // volume
    volume = null;

    if (!isFileSource) {
      // language
      languages.value = null;
      currLang.value = null;

      // dm trend
      if (plPlayerController.showDmChart) {
        dmTrend.value = null;
      }

      // interactive video
      if (!isStein) {
        graphVersion = null;
      }
      steinEdgeInfo = null;
      showSteinEdgeInfo.value = false;
    }
  }

  late final Rx<LoadingState<List<double>>?> dmTrend =
      Rx<LoadingState<List<double>>?>(null);
  late final RxBool showDmTrendChart = true.obs;

  Future<void> _getDmTrend() async {
    _trendToken?.cancel();
    final token = _trendToken = CancelToken();
    dmTrend.value = LoadingState<List<double>>.loading();
    try {
      final res = await Request().get(
        'https://bvc.bilivideo.com/pbp/data',
        cancelToken: token,
        queryParameters: {
          'aid': aid,
          'bvid': bvid,
          'cid': cid.value,
          'r': 'loader',
        },
        options: Options(
          headers: {
            'user-agent': BrowserUa.pc,
            'origin': 'https://www.bilibili.com',
            'referer': 'https://www.bilibili.com/video/$bvid',
          },
        ),
      );
      if (isClosed || token.isCancelled) return;
      dynamic json;
      try {
        json = (res.data['modules'] as List).first['params']['data'];
      } catch (_) {
        json = res.data;
      }
      final data = PbpData.fromJson(json);
      final stepSec = data.stepSec ?? 0;
      if (stepSec != 0 && data.events?.eDefault?.isNotEmpty == true) {
        dmTrend.value = Success(data.events!.eDefault!);
        return;
      }
      dmTrend.value = const Error(null);
    } catch (e) {
      if (isClosed || token.isCancelled) return;
      dmTrend.value = const Error(null);
      if (kDebugMode) debugPrint('_getDmTrend: $e');
    }
  }

  void showNoteList(BuildContext context) {
    String? title;
    try {
      title = ugcIntroCtr.videoDetail.value.title;
    } catch (_) {}
    if (plPlayerController.isFullScreen.value || showVideoSheet) {
      final child = NoteListPage(
        oid: aid,
        enableSlide: false,
        heroTag: heroTag,
        isStein: graphVersion != null,
        title: title,
      );
      PageUtils.showVideoBottomSheet(
        context,
        child: plPlayerController.darkVideoPage
            ? Theme(data: ThemeUtils.darkTheme, child: child)
            : child,
      );
    } else {
      childKey.currentState?.showBottomSheet(
        constraints: const BoxConstraints(),
        (context) => NoteListPage(
          oid: aid,
          heroTag: heroTag,
          isStein: graphVersion != null,
          title: title,
        ),
      );
    }
  }

  @pragma('vm:notify-debugger-on-exception')
  bool onSkipSegment() {
    try {
      if (plPlayerController.enableBlock) {
        if (listData.lastOrNull case final SegmentModel item) {
          onSkip(item);
          onRemoveItem(listData.indexOf(item), item);
          return true;
        }
      }
    } catch (e, s) {
      Utils.reportError(e, s);
    }
    return false;
  }

  void toAudioPage() {
    int? id;
    int? extraId;
    PlaylistSource from = .UP_ARCHIVE;
    if (isPlayAll) {
      id = args['mediaId'];
      extraId = sourceType.extraId;
      from = sourceType.playlistSource!;
    } else if (isUgc) {
      try {
        id = ugcIntroCtr.videoDetail.value.ugcSeason?.id;
        if (id != null) {
          extraId = 8;
          from = .MEDIA_LIST;
        }
      } catch (_) {}
    }
    AudioPage.toAudioPage(
      itemType: 1,
      id: id,
      oid: aid,
      subId: [cid.value],
      from: from,
      heroTag: _autoPlay.value ? heroTag : null,
      start: playedTime,
      audioUrl: audioUrl,
      grpc: false,
      extraId: extraId,
      offline: isFileSource,
      playlist: isFileSource
          ? List<BiliDownloadEntryInfo>.from(localIntroCtr.list)
          : null,
      index: isFileSource ? localIntroCtr.index.rawValue : null,
    );
  }

  Future<void> onDownload(BuildContext context) async {
    VideoDetailData? videoDetail;
    List<ugc.BaseEpisodeItem>? episodes;
    PgcInfoModel? pgcItem;
    if (isUgc) {
      try {
        videoDetail = ugcIntroCtr.videoDetail.value;
        if (videoDetail.ugcSeason?.sections case final sections?) {
          episodes = <ugc.BaseEpisodeItem>[];
          for (final i in sections) {
            if (i.episodes case final e?) {
              episodes.addAll(e);
            }
          }
        } else {
          episodes = videoDetail.pages;
        }
      } catch (e, s) {
        if (kDebugMode) {
          debugPrint('download ugc: $e\n\n$s');
        }
      }
    } else {
      try {
        pgcItem = pgcIntroCtr.pgcItem;
        episodes = pgcItem.episodes;
      } catch (e, s) {
        if (kDebugMode) {
          debugPrint('download pgc: $e\n\n$s');
        }
      }
    }
    if (episodes != null && episodes.isNotEmpty) {
      final downloadService = Get.find<DownloadService>();
      await downloadService.waitForInitialization;
      if (!context.mounted) {
        return;
      }
      final Set<int> cidSet = downloadService.downloadList
          .followedBy(downloadService.waitDownloadQueue)
          .map((e) => e.cid)
          .toSet();
      final targetCid = isUgc && videoDetail?.hasSeason == true
          ? ugcIntroCtr.seasonCid ?? cid.value
          : cid.value;
      final index = episodes.indexWhere((e) => e.cid == targetCid);

      final openCache = await showModalBottomSheet<bool>(
        context: context,
        useSafeArea: true,
        isScrollControlled: true,
        constraints: const BoxConstraints(),
        builder: (context) {
          final maxChildSize =
              PlatformUtils.isMobile && !MediaQuery.isPortraitOf(context)
              ? 1.0
              : 0.7;
          final child = DraggableScrollableSheet(
            snap: true,
            expand: false,
            minChildSize: 0,
            snapSizes: [maxChildSize],
            maxChildSize: maxChildSize,
            initialChildSize: maxChildSize,
            builder: (context, scrollController) => DownloadPanel(
              index: index,
              videoDetail: videoDetail,
              pgcItem: pgcItem,
              episodes: episodes!,
              scrollController: scrollController,
              videoDetailController: this,
              heroTag: heroTag,
              ugcIntroController: isUgc ? ugcIntroCtr : null,
              cidSet: cidSet,
            ),
          );
          return ModalBottomSheetLayout.width(child: child);
        },
      );
      // A popup between two page routes hides didPushNext/didPopNext from
      // the video route. Dismiss it before opening the offline library.
      if (openCache == true && context.mounted && _active) {
        await Navigator.of(context)
            .push(GetPageRoute(page: () => const DownloadPage()));
      }
    }
  }

  void editPlayUrl() {
    String videoUrl = this.videoUrl ?? '';
    String audioUrl = this.audioUrl ?? '';
    Widget textField({
      required String label,
      required String initialValue,
      required ValueChanged<String> onChanged,
    }) => TextFormField(
      minLines: 1,
      maxLines: 3,
      onChanged: onChanged,
      initialValue: initialValue,
      decoration: InputDecoration(
        label: Text(label),
        border: const OutlineInputBorder(),
      ),
    );
    showDialog(
      context: Get.context!,
      builder: (context) => AlertDialog(
        constraints: Style.dialogFixedConstraints,
        title: const Text('播放地址'),
        content: Column(
          spacing: 20,
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            textField(
              label: 'Video Url',
              initialValue: videoUrl,
              onChanged: (value) => videoUrl = value,
            ),
            textField(
              label: 'Audio Url',
              initialValue: audioUrl,
              onChanged: (value) => audioUrl = value,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              Get.back();
              this.videoUrl = videoUrl;
              this.audioUrl = audioUrl;
              playerInit(allowRefresh: false);
            },
            child: const Text('确定'),
          ),
        ],
      ),
    );
  }

  @pragma('vm:notify-debugger-on-exception')
  Future<void> onCast() async {
    SmartDialog.showLoading();
    final res = await VideoHttp.tvPlayUrl(
      cid: cid.value,
      objectId: epId ?? aid,
      playurlType: epId != null ? 2 : 1,
      qn: currentVideoQa.value?.code,
    );
    SmartDialog.dismiss();
    if (res case Success(:final response)) {
      final first = response.durl?.firstOrNull;
      if (first == null || first.playUrls.isEmpty) {
        SmartDialog.showToast('不支持投屏');
        return;
      }
      final url = VideoUtils.getCdnUrl(first.playUrls);

      String? title;
      try {
        if (isUgc) {
          title = Get.find<UgcIntroController>(
            tag: heroTag,
          ).videoDetail.value.title;
        } else {
          title = Get.find<PgcIntroController>(
            tag: heroTag,
          ).videoDetail.value.title;
        }
      } catch (_) {}
      if (kDebugMode) {
        debugPrint(title);
      }
      Get.toNamed(
        '/dlna',
        parameters: {
          'url': url,
          'title': ?title,
        },
      );
    } else {
      res.toast();
    }
  }
}
