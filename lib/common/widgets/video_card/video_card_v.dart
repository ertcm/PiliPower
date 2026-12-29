import 'package:PiliPlus/common/style.dart';
import 'package:PiliPlus/common/widgets/badge.dart';
import 'package:PiliPlus/common/widgets/image/image_save.dart';
import 'package:PiliPlus/common/widgets/image/network_img_layer.dart';
import 'package:PiliPlus/common/widgets/stat/stat.dart';
import 'package:PiliPlus/common/widgets/video_popup_menu.dart';
import 'package:PiliPlus/http/search.dart';
import 'package:PiliPlus/models/home/rcmd/result.dart';
import 'package:PiliPlus/models/model_rec_video_item.dart';
import 'package:PiliPlus/models_new/video/video_detail/dimension.dart';
import 'package:PiliPlus/utils/app_scheme.dart';
import 'package:PiliPlus/pages/rcmd/card_details.dart';
import 'package:get/get.dart';
import 'package:PiliPlus/utils/duration_utils.dart';
import 'package:PiliPlus/utils/extension/dimension_ext.dart';
import 'package:PiliPlus/utils/id_utils.dart';
import 'package:PiliPlus/utils/page_utils.dart';
import 'package:PiliPlus/utils/platform_utils.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

// 视频卡片 - 垂直布局
class VideoCardV extends StatelessWidget {
  final BaseRcmdVideoItemModel videoItem;
  final VoidCallback? onRemove;

  /// A token for the currently visible recommendation tab, or null when hidden.
  final Object? Function()? navigationToken;

  const VideoCardV({
    super.key,
    required this.videoItem,
    this.onRemove,
    this.navigationToken,
  });

  Future<void> onPushDetail(BuildContext context) async {
    if (ModalRoute.isCurrentOf(context) == false) return;
    final token = navigationToken?.call();
    if (navigationToken != null && token == null) return;
    switch (videoItem.goto) {
      case 'bangumi':
        PageUtils.viewPgc(epId: videoItem.param!);
        break;
      case 'av':
        var bvid = videoItem.bvid ?? IdUtils.av2bv(videoItem.aid!);
        var cid = videoItem.cid;
        Dimension? dimension;
        if (videoItem is RcmdVideoItemAppModel) {
          dimension = videoItem.uri?.dimension;
        }
        if (cid == null) {
          if (await SearchHttp.ab2cWithDimension(aid: videoItem.aid, bvid: bvid)
              case final res?) {
            cid = res.cid;
            dimension ??= res.dimension;
            if (!context.mounted ||
                !identical(
                  (context.widget as VideoCardV).videoItem,
                  videoItem,
                ) ||
                ModalRoute.isCurrentOf(context) == false ||
                (navigationToken != null &&
                    !identical(token, navigationToken!()))) {
              return;
            }
          }
        }
        if (cid != null) {
          PageUtils.toVideoPage(
            aid: videoItem.aid,
            bvid: bvid,
            cid: cid,
            cover: videoItem.cover,
            title: videoItem.title,
            dimension: dimension,
          );
        }
        break;
      // 动态
      case 'picture':
        try {
          PiliScheme.routePushFromUrl(videoItem.uri!);
        } catch (err) {
          SmartDialog.showToast(err.toString());
        }
        break;
      default:
        if (videoItem.uri?.isNotEmpty == true) {
          PiliScheme.routePushFromUrl(videoItem.uri!);
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    void onLongPress() => imageSaveDialog(
      title: videoItem.title,
      cover: videoItem.cover,
      bvid: videoItem.bvid,
    );
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Card(
          child: InkWell(
            onTap: () => onPushDetail(context),
            onLongPress: onLongPress,
            onSecondaryTap: PlatformUtils.isMobile ? null : onLongPress,
            borderRadius: const .all(.circular(12)),
            child: Column(
              crossAxisAlignment: .start,
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    AspectRatio(
                      aspectRatio: Style.aspectRatio,
                      child: NetworkImgLayer.adaptive(
                        src: videoItem.cover,
                        borderRadius: const .vertical(top: .circular(12)),
                      ),
                    ),
                    if (videoItem.duration > 0)
                      PBadge(
                        bottom: 6,
                        right: 7,
                        size: .small,
                        type: .gray,
                        text: DurationUtils.formatDuration(
                          videoItem.duration,
                        ),
                      ),
                  ],
                ),
                content(context),
              ],
            ),
          ),
        ),
        if (videoItem.goto == 'av')
          Positioned(
            right: -5,
            bottom: -2,
            width: 29,
            height: 29,
            child: VideoPopupMenu(
              iconSize: 17,
              videoItem: videoItem,
              onRemove: onRemove,
            ),
          ),
      ],
    );
  }

  Widget content(BuildContext context) {
    final theme = Theme.of(context);
    return Expanded(
      child: Padding(
        padding: const .fromLTRB(6, 5, 6, 5),
        child: Column(
          crossAxisAlignment: .start,
          children: [
            Expanded(
              child: Text(
                videoItem.title,
                maxLines: 2,
                overflow: .ellipsis,
                style: const TextStyle(height: 1.38),
              ),
            ),
            RecommendationDetails(
              item: videoItem,
              visibleTab: navigationToken,
              builder: (context, details) => Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  videoStat(theme, details.published),
                  _byline(theme, details),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _byline(ThemeData theme, CardDetails details) {
    final item = videoItem;
    final mid = details.mid;
    final name = details.name ?? '';
    final canOpen =
        item.goto == 'av' && mid != null && mid > 0 && name.isNotEmpty;
    final label = item.goto == 'bangumi'
        ? item.pgcBadge
        : item.goto == 'picture'
        ? '动态'
        : item.isFollowed
        ? '已关注'
        : item.rcmdReason;
    final text = Text(
      name,
      maxLines: 1,
      overflow: .ellipsis,
      semanticsLabel: canOpen ? '进入UP主$name的主页' : name,
      style: TextStyle(
        height: 1.36,
        fontSize: theme.textTheme.labelMedium!.fontSize,
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
    return SizedBox(
      height: 24,
      child: Row(
        spacing: 3,
        children: [
          if (label != null && label.isNotEmpty)
            Flexible(
              flex: 2,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: PBadge(
                  text: label,
                  isStack: false,
                  size: .small,
                  type: item.goto == 'av' ? .secondary : .line_primary,
                  fontSize: 10,
                ),
              ),
            ),
          Expanded(
            flex: 4,
            child: canOpen
                ? InkWell(
                    onTap: () {
                      if (navigationToken != null &&
                          navigationToken!() == null) {
                        return;
                      }
                      Get.toNamed('/member?mid=$mid');
                    },
                    borderRadius: BorderRadius.circular(4),
                    child: Align(alignment: Alignment.centerLeft, child: text),
                  )
                : text,
          ),
          if (item.goto == 'av') const SizedBox(width: 17),
        ],
      ),
    );
  }

  static final shortFormat = DateFormat('MM-dd');
  static final longFormat = DateFormat('yy-MM-dd');

  Widget videoStat(ThemeData theme, int? stamp) {
    final date = stamp != null && stamp > 0
        ? DateTime.fromMillisecondsSinceEpoch(stamp * 1000)
        : null;
    return Row(
      children: [
        Expanded(
          child: FittedBox(
            alignment: Alignment.centerLeft,
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 4,
              children: [
                StatWidget(type: .play, value: videoItem.stat.view),
                if (videoItem.goto != 'picture')
                  StatWidget(type: .danmaku, value: videoItem.stat.danmu),
              ],
            ),
          ),
        ),
        if (date != null) ...[
          const SizedBox(width: 4),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 58),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                (date.year == DateTime.now().year ? shortFormat : longFormat)
                    .format(date),
                maxLines: 1,
                semanticsLabel: '发布于${date.year}年${date.month}月${date.day}日',
                style: TextStyle(
                  fontSize: theme.textTheme.labelSmall!.fontSize,
                  color: theme.colorScheme.outline,
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}
