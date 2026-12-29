import 'package:PiliPlus/pages/danmaku/danmaku_layer.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:get/get.dart' show Obx;

import 'dart:convert';

import 'package:PiliPlus/grpc/bilibili/community/service/dm/v1.pb.dart';
import 'package:PiliPlus/pages/danmaku/controller.dart';
import 'package:PiliPlus/pages/danmaku/danmaku_model.dart';
import 'package:PiliPlus/pages/danmaku/segment_cache.dart';
import 'package:PiliPlus/plugin/pl_player/controller.dart';
import 'package:PiliPlus/plugin/pl_player/models/play_status.dart';
import 'package:PiliPlus/plugin/pl_player/utils/danmaku_options.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/danmaku_utils.dart';
import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:material_ui/material_ui.dart';

/// 传入播放器控制器，监听播放进度，加载对应弹幕
class PlDanmaku extends StatefulWidget {
  final int cid;
  final PlPlayerController playerController;
  final bool isPipMode;
  final bool isFullScreen;
  final bool isFileSource;

  const PlDanmaku({
    super.key,
    required this.cid,
    required this.playerController,
    this.isPipMode = false,
    required this.isFullScreen,
    required this.isFileSource,
  });

  @override
  State<PlDanmaku> createState() => _PlDanmakuState();

  bool get notFullscreen => !isFullScreen || isPipMode;
}

class _PlDanmakuState extends State<PlDanmaku> {
  PlPlayerController get playerController => widget.playerController;

  late PlDanmakuController _plDanmakuController;
  DanmakuController<DanmakuExtra>? _controller;
  final _clock = DanmakuClock();
  late int _filterRevision;

  @override
  void initState() {
    super.initState();
    _bind();
  }

  void _bind() {
    _filterRevision = playerController.filterRevision;
    _plDanmakuController = PlDanmakuController(
      widget.cid,
      playerController,
      widget.isFileSource,
    );
    if (playerController.enableShowDanmaku.value &&
        playerController.cid == widget.cid) {
      _plDanmakuController.segments.prime(
        playerController.positionInMilliseconds,
      );
    }
    playerController
      ..addStatusLister(playerListener)
      ..addPositionListener(videoPositionListen);
    if (_controller != null) {
      playerController.danmakuController = _controller;
      playerListener(playerController.playerStatus);
    }
  }

  void _unbind(PlPlayerController player) {
    player
      ..removePositionListener(videoPositionListen)
      ..removeStatusLister(playerListener);
    if (identical(player.danmakuController, _controller)) {
      player.danmakuController = null;
    }
    _plDanmakuController.dispose();
    _clock.reset();
  }

  @override
  void didUpdateWidget(PlDanmaku oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.notFullscreen != widget.notFullscreen &&
        !DanmakuOptions.sameFontScale) {
      _controller?.updateOption(
        DanmakuOptions.get(
          notFullscreen: widget.notFullscreen,
          speed: playerController.playbackSpeed,
        ),
      );
    }
    if (widget.cid != oldWidget.cid ||
        widget.isFileSource != oldWidget.isFileSource ||
        !identical(widget.playerController, oldWidget.playerController)) {
      _unbind(oldWidget.playerController);
      _controller?.clear();
      _bind();
    }
  }

  // 播放器状态监听
  void playerListener(PlayerStatus status) {
    if (_controller case final controller?) {
      if (status.isPlaying) {
        controller.resume();
      } else {
        controller.pause();
      }
    }
  }

  @pragma('vm:notify-debugger-on-exception')
  void videoPositionListen(Duration position) {
    if (_controller == null ||
        widget.cid != playerController.cid ||
        !playerController.enableShowDanmaku.value ||
        (!playerController.showDanmaku && !widget.isPipMode)) {
      _clock.reset();
      return;
    }

    if (!playerController.playerStatus.isPlaying ||
        playerController.isBuffering.value) {
      return;
    }

    if (!_plDanmakuController.sameOwner ||
        _filterRevision != playerController.filterRevision) {
      _filterRevision = playerController.filterRevision;
      _plDanmakuController.dispose();
      _plDanmakuController = PlDanmakuController(
        widget.cid,
        playerController,
        widget.isFileSource,
      );
      _clock.reset();
      _controller?.clear();
    }

    final revision = playerController.seekRevision;
    final window = _clock.advance(position.inMilliseconds, revision);
    if (window == null) return;
    final account = Accounts.main;
    final owner = account.isLogin ? account.mid : 0;
    final blockColorful = DanmakuOptions.blockColorful;
    final danmakuWeight = DanmakuOptions.danmakuWeight;
    for (var t = window.start; t <= window.end; t += 100) {
      final currentDanmakuList = playerController.sentEchoes.at(
        cid: widget.cid,
        owner: owner,
        progress: t,
        revision: revision,
        remote: _plDanmakuController.getCurrentDanmaku(t),
      );
      for (DanmakuElem e in currentDanmakuList) {
        if (!e.isSelf && e.weight < danmakuWeight) continue;
        if (e.mode == 7) {
          if (_controller!.option.hideSpecial) continue;
          try {
            _controller!.addDanmaku(
              SpecialDanmakuContentItem.fromList(
                DmUtils.decimalToColor(e.color),
                e.fontsize.toDouble(),
                jsonDecode(e.content.replaceAll('\n', '\\n')),
                extra: VideoDanmaku(
                  id: e.id.toInt(),
                  mid: e.midHash,
                  like: e.likeCount.toInt(),
                ),
              ),
            );
          } catch (_) {}
        } else {
          _controller!.addDanmaku(
            DanmakuContentItem(
              e.content,
              color: !e.isSelf && blockColorful
                  ? Colors.white
                  : DmUtils.decimalToColor(e.color),
              type: DmUtils.getPosition(e.mode),
              isColorful:
                  (e.isSelf || playerController.showVipDanmaku) &&
                  e.colorful == DmColorfulType.VipGradualColor,
              count: e.count > 1 ? e.count : null,
              selfSend: e.isSelf,
              extra: VideoDanmaku(
                id: e.id.toInt(),
                mid: e.midHash,
                like: e.likeCount.toInt(),
              ),
            ),
          );
        }
      }
    }
  }

  @override
  void dispose() {
    _unbind(playerController);
    _controller = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final option = DanmakuOptions.get(
      notFullscreen: widget.notFullscreen,
      speed: playerController.playbackSpeed,
    );
    return Obx(
      () => PowerDmViewport(
        controls: playerController.showControls.value,
        fullscreen: !widget.notFullscreen,
        child: TvDanmakuLayer<DanmakuExtra>(
          useNative: defaultTargetPlatform == TargetPlatform.android,
          visible: playerController.enableShowDanmaku.value,
          buffering: playerController.isBuffering.value,
          opacity: playerController.danmakuOpacity.value,
          createdController: (e) {
            playerController.danmakuController = _controller = e;
            playerListener(playerController.playerStatus);
          },
          option: option,
        ),
      ),
    );
  }
}
