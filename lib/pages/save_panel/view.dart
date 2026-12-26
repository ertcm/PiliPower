import 'dart:io' show Platform;

import 'package:PiliPlus/common/assets.dart';
import 'package:PiliPlus/common/constants.dart';
import 'package:PiliPlus/common/style.dart';
import 'package:PiliPlus/common/widgets/animated_height.dart';
import 'package:PiliPlus/common/widgets/button/icon_button.dart';
import 'package:PiliPlus/common/widgets/image/network_img_layer.dart';
import 'package:PiliPlus/grpc/bilibili/main/community/reply/v1.pb.dart'
    show ReplyInfo;
import 'package:PiliPlus/models/common/video/video_type.dart';
import 'package:PiliPlus/models/dynamics/result.dart';
import 'package:PiliPlus/pages/common/publish/publish_route.dart';
import 'package:PiliPlus/pages/dynamics/widgets/dynamic_panel.dart';
import 'package:PiliPlus/pages/music/controller.dart';
import 'package:PiliPlus/pages/save_panel/card_image.dart';
import 'package:PiliPlus/pages/video/introduction/pgc/controller.dart';
import 'package:PiliPlus/pages/video/introduction/ugc/controller.dart';
import 'package:PiliPlus/pages/video/reply/widgets/reply_item_grpc.dart';
import 'package:PiliPlus/utils/date_utils.dart';
import 'package:PiliPlus/utils/device_utils.dart';
import 'package:PiliPlus/utils/extension/num_ext.dart';
import 'package:PiliPlus/utils/extension/theme_ext.dart';
import 'package:PiliPlus/utils/image_utils.dart';
import 'package:PiliPlus/utils/platform_utils.dart';
import 'package:PiliPlus/utils/share_utils.dart';
import 'package:PiliPlus/utils/utils.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/rendering.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:material_ui/material_ui.dart';
import 'package:pretty_qr_code/pretty_qr_code.dart';
import 'package:share_plus/share_plus.dart';

class SavePanel extends StatefulWidget {
  const SavePanel({
    required this.item,
    // reply
    this.upMid,
    super.key,
  });

  final dynamic upMid;
  final dynamic item;

  @override
  State<SavePanel> createState() => _SavePanelState();

  static void toSavePanel({dynamic upMid, dynamic item}) {
    Get.key.currentState!.push(
      PublishRoute(
        pageBuilder: (context, animation, secondaryAnimation) {
          return SavePanel(upMid: upMid, item: item);
        },
        transitionDuration: const Duration(milliseconds: 255),
        transitionBuilder: (context, animation, secondaryAnimation, child) {
          return FadeTransition(
            opacity: animation.drive(CurveTween(curve: Curves.easeInOut)),
            child: child,
          );
        },
        settings: RouteSettings(arguments: Get.arguments),
      ),
    );
  }
}

class _SavePanelState extends State<SavePanel>
    with SingleTickerProviderStateMixin {
  final boundaryKey = GlobalKey();

  bool showBottom = true;

  // item
  Object get _item => widget.item;
  late String viewType = '查看';
  late String itemType = '内容';

  //reply
  String? cover;
  _CoverType coverType = _CoverType.def16_9;
  String? title;
  int? pubdate;
  DateFormat dateFormat = DateFormatUtils.longFormatDs;
  String? uname;

  String uri = '';

  late EdgeInsets padding;
  late ColorScheme colorScheme;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    colorScheme = ColorScheme.of(context);
    padding = MediaQuery.viewPaddingOf(context);
  }

  @override
  void initState() {
    super.initState();
    if (_item case final ReplyInfo i) {
      _parseReply(i);
    } else if (_item case final DynamicItemModel i) {
      uri = _parseDyn(i);
      if (kDebugMode) debugPrint(uri);
    } else if (_item case final Iterable<ReplyInfo> i) {
      _parseReply(i.first);
    }
  }

  static String _reply2Uri(
    ReplyInfo reply,
    bool hasRoot, [
    String? enterUri,
  ]) {
    var uri =
        'bilibili://comment/detail/${reply.type}/${reply.oid}/${hasRoot ? reply.root : reply.id}/';
    final parameters = [
      if (hasRoot) 'anchor=${reply.id}',
      if (enterUri != null) 'enterUri=$enterUri',
    ];
    if (parameters.isNotEmpty) uri += '?${parameters.join("&")}';
    return uri;
  }

  void _parseReply(ReplyInfo reply) {
    itemType = '评论';
    final currentRoute = Get.currentRoute;
    late final hasRoot = reply.hasRoot();

    if (currentRoute == '/videoV') {
      final rootId = hasRoot ? reply.root : reply.id;

      uri =
          'https://www.bilibili.com/video/av${reply.oid}?comment_on=1&comment_root_id=$rootId${hasRoot ? '&comment_secondary_id=${reply.id}' : ''}';
      try {
        final heroTag = Get.arguments['heroTag'];
        final videoType = Get.arguments['videoType'];
        if (videoType == VideoType.pgc || videoType == VideoType.pugv) {
          final ctr = Get.find<PgcIntroController>(tag: heroTag);
          final pgcItem = ctr.pgcItem;
          final cid = ctr.cid.value;
          final episode = ctr.findEpisode(cid);
          cover = episode.cover;
          title =
              episode.shareCopy ??
              '${pgcItem.title} ${episode.showTitle ?? episode.longTitle ?? ''}';
          pubdate = episode.pubTime;
          uname = pgcItem.upInfo?.uname;

          uri = _reply2Uri(
            reply,
            hasRoot,
            'bilibili://pgc/season/ep/${ctr.epId}',
          );
        } else {
          final ctr = Get.find<UgcIntroController>(tag: heroTag);
          final videoDetail = ctr.videoDetail.value;
          cover = videoDetail.pic;
          title = videoDetail.title;
          pubdate = videoDetail.pubdate;
          uname = videoDetail.owner?.name;

          final cid = ctr.cid.value;
          final part =
              ctr.videoDetail.value.pages?.indexWhere((i) => i.cid == cid) ??
              -1;
          if (part > 0) uri += '&p=${part + 1}';
        }
      } catch (_) {}
    } else if (currentRoute.startsWith('/dynamicDetail')) {
      DynamicItemModel? dynItem;
      try {
        dynItem = Get.arguments['item'] as DynamicItemModel;
        uname = dynItem.modules.moduleAuthor?.name;
      } catch (_) {}
      final type = reply.type;
      if (type == .ONE) {
        uri =
            'https://www.bilibili.com/video/av${reply.oid}?comment_on=1&comment_root_id=${hasRoot ? reply.root : reply.id}${hasRoot ? '&comment_secondary_id=${reply.id}' : ''}';
      } else {
        uri = _reply2Uri(
          reply,
          hasRoot,
          dynItem == null ? null : _parseDyn(dynItem),
        );
      }
    } else if (currentRoute.startsWith('/Scaffold')) {
      try {
        final type = reply.type.toInt();
        final oid = Get.arguments['oid'] ?? reply.oid;
        final rootId = hasRoot ? reply.root : reply.id;
        if (type == 1) {
          uri =
              'https://www.bilibili.com/video/av$oid?comment_on=1&comment_root_id=$rootId${hasRoot ? '&comment_secondary_id=${reply.id}' : ''}';
        } else {
          String enterUri = Get.arguments['enterUri'] ?? '';
          if (enterUri.isNotEmpty) {
            enterUri = 'enterUri=${Uri.encodeComponent(enterUri)}';
          } else if (const [11, 12, 17].contains(type)) {
            enterUri = 'enterUri=bilibili://following/detail/$oid';
          }
          uri =
              'bilibili://comment/detail/$type/$oid/$rootId/?${hasRoot ? 'anchor=${reply.id}&' : ''}$enterUri';
        }
      } catch (_) {}
    } else if (currentRoute.startsWith('/articlePage')) {
      try {
        final enterUri =
            'bilibili://following/detail/${Get.parameters['id'] ?? Get.arguments?['id']}';
        uri = _reply2Uri(reply, hasRoot, enterUri);
      } catch (_) {}
    } else if (currentRoute.startsWith('/musicDetail')) {
      String enterUri = '';
      try {
        final ctr = Get.find<MusicDetailController>(
          tag: Get.parameters['musicId'],
        );
        enterUri = 'enterUri=${Uri.encodeComponent(ctr.shareUrl)}'; // official client cannot parse it
        final data = ctr.infoState.value.dataOrNull;
        if (data != null) {
          coverType = _CoverType.square;
          cover = data.mvCover;
          title = data.musicTitle;
          if (data.musicPublish != null) {
            final time = DateTime.tryParse(
              data.musicPublish!,
            )?.millisecondsSinceEpoch;
            if (time != null) {
              pubdate = time ~/ 1000;
              dateFormat = DateFormatUtils.longFormat;
            }
          }
        }
      } catch (_) {}
      uri = _reply2Uri(reply, hasRoot, enterUri);
    } else {
      uri = _reply2Uri(reply, hasRoot);
    }

    if (kDebugMode) debugPrint(uri);
  }

  String _parseDyn(DynamicItemModel item) {
    String uri = '';
    try {
      switch (item.type) {
        case 'DYNAMIC_TYPE_AV':
          viewType = '观看';
          itemType = '视频';
          uri = 'bilibili://video/${item.basic!.commentIdStr}';
          break;

        case 'DYNAMIC_TYPE_ARTICLE':
          itemType = '专栏';
          uri = 'bilibili://following/detail/${item.idStr}';
          break;

        case 'DYNAMIC_TYPE_LIVE_RCMD':
          viewType = '观看';
          itemType = '直播';
          final roomId = item.modules.moduleDynamic!.major!.liveRcmd!.roomId;
          uri = 'bilibili://live/$roomId';
          break;

        case 'DYNAMIC_TYPE_UGC_SEASON':
          viewType = '观看';
          itemType = '合集';
          final aid = item.modules.moduleDynamic!.major!.ugcSeason!.aid;
          uri = 'bilibili://video/$aid';
          break;

        case 'DYNAMIC_TYPE_PGC':
        case 'DYNAMIC_TYPE_PGC_UNION':
          viewType = '观看';
          itemType =
              item.modules.moduleDynamic?.major?.pgc?.badge?.text ?? '番剧';
          final epid = item.modules.moduleDynamic!.major!.pgc!.epid;
          uri = 'bilibili://pgc/season/ep/$epid';
          break;

        // https://www.bilibili.com/medialist/detail/ml12345678
        case 'DYNAMIC_TYPE_MEDIALIST':
          itemType = '收藏夹';
          final mediaId = item.modules.moduleDynamic!.major!.medialist!.id;
          uri = 'bilibili://medialist/detail/$mediaId';
          break;

        // 纯文字动态查看
        // case 'DYNAMIC_TYPE_WORD':
        // # 装扮/剧集点评/普通分享
        // case 'DYNAMIC_TYPE_COMMON_SQUARE':
        // 转发的动态
        // case 'DYNAMIC_TYPE_FORWARD':
        // 图文动态查看
        // case 'DYNAMIC_TYPE_DRAW':
        default:
          itemType = '动态';
          uri = 'bilibili://following/detail/${item.idStr}';
          break;
      }
    } catch (_) {}
    return uri;
  }

  bool _exporting = false;

  bool get _canShareAlbum => Platform.isAndroid && DeviceUtils.sdkInt >= 29;
  bool get _active => mounted && ModalRoute.of(context)?.isCurrent == true;

  Future<void> _onSaveOrSharePic(CardAction action) async {
    if (_exporting) return;
    _exporting = true;
    var loading = false;
    var saved = false;
    void stopLoading() {
      if (loading) {
        loading = false;
        SmartDialog.dismiss(status: SmartStatus.loading);
      }
    }

    try {
      final save = action != CardAction.share;
      if (save &&
          PlatformUtils.isMobile &&
          !await ImageUtils.checkPermissionDependOnSdkInt()) {
        return;
      }
      if (!_active) return;
      SmartDialog.showLoading(msg: save ? '正在保存' : '正在生成图片');
      loading = true;
      await WidgetsBinding.instance.endOfFrame;
      if (!_active) return;
      final boundary = boundaryKey.currentContext?.findRenderObject();
      if (boundary is! RenderRepaintBoundary || !boundary.attached) {
        throw StateError('Card preview unavailable');
      }
      final png = await CardImage.capture(boundary);
      if (!_active) return;
      final name =
          "${Constants.appName}_${itemType}_${DateFormatUtils.only0_9.format(DateTime.now())}";
      if (save) {
        final result = await ImageUtils.saveByteImg(
          bytes: png,
          fileName: name,
          showLoading: false,
        );
        loading = false; // ImageUtils dismisses the save indicator.
        if (result == null || !result.isSuccess || !_active) return;
        saved = true;
        if (action == CardAction.saveAndShare) {
          await CardImage.shareAlbum(result.savedUri);
        }
      } else {
        stopLoading();
        if (Platform.isAndroid) {
          await CardImage.sharePng(png);
          // Keep the preview for retry or "保存并分享" after the chooser closes.
          return;
        }
        final result = await SharePlus.instance.share(
          ShareParams(
            files: [XFile.fromData(png, mimeType: 'image/png')],
            fileNameOverrides: ['$name.png'],
            sharePositionOrigin: await ShareUtils.sharePositionOrigin,
          ),
        );
        if (result.status == ShareResultStatus.dismissed) return;
      }
      if (_active) Get.back();
    } catch (_) {
      stopLoading();
      if (_active) {
        SmartDialog.showToast(
          saved
              ? '图片已保存，无法打开分享面板，请从相册分享'
              : action == CardAction.share
              ? (_canShareAlbum ? '分享失败，请尝试「保存并分享」' : '分享失败，请保存后从相册分享')
              : '保存图片失败，请重试',
        );
      }
    } finally {
      stopLoading();
      _exporting = false;
    }
  }

  ReplyItemGrpc _handleReply(ReplyInfo i, [divider = true]) => ReplyItemGrpc(
    replyItem: i,
    replyLevel: 0,
    upMid: widget.upMid,
    needsDivider: divider,
  );

  @override
  Widget build(BuildContext context) {
    late final coverSize = MediaQuery.textScalerOf(context).scale(65);

    final Widget child;

    switch (_item) {
      case ReplyInfo reply:
        child = _handleReply(reply, false);
      case DynamicItemModel dyn:
        child = DynamicPanel(
          item: dyn,
          isDetail: true,
          isSave: true,
        );
      case Iterable<ReplyInfo> chain:
        final first = chain.first;
        final List<Widget> children;
        if (first.parent == .ZERO) {
          children = [
            _handleReply(first, false),
            Divider(
              height: 20,
              color: colorScheme.outline.withValues(alpha: 0.1),
              thickness: 3.5,
            ),
            ...chain.skip(1).map(_handleReply),
          ];
        } else {
          children = chain.map(_handleReply).toList();
        }
        child = Column(children: children);
      default:
        throw UnsupportedError(_item.toString());
    }

    return Stack(
      clipBehavior: .none,
      alignment: .center,
      children: [
        SingleChildScrollView(
          hitTestBehavior: .deferToChild,
          padding: .only(top: 12 + padding.top, bottom: 80 + padding.bottom),
          child: Container(
            padding: const .symmetric(horizontal: 12),
            constraints: const BoxConstraints(maxWidth: 525),
            child: RepaintBoundary(
              key: boundaryKey,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: colorScheme.surface,
                  borderRadius: const .all(.circular(12)),
                ),
                child: AnimatedHeight(
                  vsync: this,
                  expand: showBottom,
                  curve: Curves.easeInOut,
                  duration: const Duration(milliseconds: 255),
                  child: Column(
                    mainAxisSize: .min,
                    crossAxisAlignment: .start,
                    children: [
                      IgnorePointer(child: child),
                      if (cover?.isNotEmpty == true &&
                          title?.isNotEmpty == true)
                        Container(
                          height: 81,
                          margin: const .symmetric(horizontal: 12),
                          padding: const .all(8),
                          decoration: BoxDecoration(
                            color: colorScheme.onInverseSurface,
                            borderRadius: const .all(.circular(8)),
                          ),
                          child: Row(
                            spacing: 10,
                            children: [
                              NetworkImgLayer(
                                src: cover!,
                                height: coverSize,
                                width: coverType == .def16_9
                                    ? coverSize * Style.aspectRatio16x9
                                    : coverSize,
                                quality: 100,
                                borderRadius: const .all(.circular(6)),
                              ),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: .start,
                                  children: [
                                    Expanded(
                                      child: Text(
                                        '$title\n',
                                        maxLines: 2,
                                        overflow: .ellipsis,
                                      ),
                                    ),
                                    if (pubdate != null)
                                      Text(
                                        softWrap: false,
                                        DateFormatUtils.format(
                                          pubdate,
                                          format: dateFormat,
                                        ),
                                        style: TextStyle(
                                          color: colorScheme.outline,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      showBottom
                          ? Stack(
                              clipBehavior: .none,
                              children: [
                                if (uri.isNotEmpty)
                                  Align(
                                    alignment: .centerRight,
                                    child: Row(
                                      children: [
                                        Expanded(
                                          child: Column(
                                            mainAxisSize: .min,
                                            crossAxisAlignment: .end,
                                            spacing: 4,
                                            children: [
                                              if (uname?.isNotEmpty == true)
                                                Text(
                                                  '@$uname',
                                                  maxLines: 1,
                                                  overflow: .ellipsis,
                                                  style: TextStyle(
                                                    color: colorScheme.primary,
                                                  ),
                                                ),
                                              Text(
                                                '识别二维码，$viewType$itemType',
                                                textAlign: .end,
                                                style: TextStyle(
                                                  color: colorScheme
                                                      .onSurfaceVariant,
                                                ),
                                              ),
                                              Text(
                                                DateFormatUtils.longFormatDs
                                                    .format(.now()),
                                                textAlign: .end,
                                                style: TextStyle(
                                                  fontSize: 13,
                                                  color: colorScheme.outline,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        GestureDetector(
                                          onTap: () => Utils.copyText(uri),
                                          child: Container(
                                            width: 88,
                                            height: 88,
                                            margin: const .all(12),
                                            padding: const .all(3),
                                            color: colorScheme.isDark
                                                ? Colors.white
                                                : colorScheme.surface,
                                            child: PrettyQrView.data(
                                              data: uri,
                                              decoration:
                                                  const PrettyQrDecoration(
                                                    shape:
                                                        PrettyQrSquaresSymbol(),
                                                  ),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                Align(
                                  alignment: .centerLeft,
                                  child: Image.asset(
                                    Assets.logo2,
                                    width: 100,
                                    cacheWidth: 100.cacheSize(context),
                                    color: colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            )
                          : const SizedBox(height: 12),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: DecoratedBox(
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: .topCenter,
                end: .bottomCenter,
                colors: [
                  Colors.transparent,
                  Colors.black54,
                ],
              ),
            ),
            child: Padding(
              padding: EdgeInsets.only(
                left: padding.left,
                right: padding.right,
                bottom: 25 + padding.bottom,
              ),
              child: Center(
                heightFactor: 1,
                child: FittedBox(
                  fit: .scaleDown,
                  child: Row(
                    mainAxisSize: .min,
                    spacing: _canShareAlbum ? 12 : 40,
                    children: [
                      iconButton(
                        size: 42,
                        tooltip: '关闭',
                        icon: const Icon(Icons.clear),
                        onPressed: Get.back,
                        bgColor: colorScheme.onInverseSurface,
                        iconColor: colorScheme.onSurfaceVariant,
                      ),
                      iconButton(
                        size: 42,
                        tooltip: showBottom ? '隐藏' : '显示',
                        context: context,
                        icon: showBottom
                            ? const Icon(Icons.visibility_off)
                            : const Icon(Icons.visibility),
                        onPressed: () => setState(() {
                          showBottom = !showBottom;
                        }),
                      ),
                      if (PlatformUtils.isMobile)
                        iconButton(
                          size: 42,
                          tooltip: '分享',
                          context: context,
                          icon: const Icon(Icons.share),
                          onPressed: () => _onSaveOrSharePic(CardAction.share),
                        ),
                      iconButton(
                        size: 42,
                        tooltip: '保存',
                        context: context,
                        icon: const Icon(Icons.save_alt),
                        onPressed: () => _onSaveOrSharePic(CardAction.save),
                      ),
                      if (_canShareAlbum)
                        Tooltip(
                          message: '先存入相册，再分享给微信等应用',
                          child: FilledButton.tonal(
                            onPressed: () =>
                                _onSaveOrSharePic(CardAction.saveAndShare),
                            style: FilledButton.styleFrom(
                              padding: const .symmetric(horizontal: 14),
                              minimumSize: const Size(0, 42),
                            ),
                            child: const Text('保存并分享'),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

enum _CoverType { def16_9, square }
