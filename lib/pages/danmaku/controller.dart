import 'package:PiliPlus/grpc/bilibili/community/service/dm/v1.pb.dart';
import 'package:PiliPlus/pages/danmaku/danmaku_source.dart';
import 'package:PiliPlus/pages/danmaku/native_danmaku.dart';
import 'package:PiliPlus/pages/danmaku/segment_cache.dart';
import 'package:PiliPlus/plugin/pl_player/controller.dart';
import 'package:PiliPlus/plugin/pl_player/models/data_source.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/path_utils.dart';
import 'package:path/path.dart' as path;

class PlDanmakuController {
  PlDanmakuController(
    int cid,
    this._player,
    this._isFileSource,
  ) {
    segments = _createSegments(cid);
  }

  final bool _isFileSource;
  final PlPlayerController _player;
  final _account = Accounts.main;
  final _owner = Accounts.main.mid;
  bool get sameOwner =>
      identical(Accounts.main, _account) && _owner == _account.mid;
  bool get _loggedIn => sameOwner && _account.isLogin;
  late final DanmakuSegments segments;
  Future<OfflineDanmaku?>? _file;
  bool _disposed = false;

  DanmakuSegments _createSegments(int cid) {
    late final DanmakuSegments source;
    bool current() => !_disposed && identical(segments, source) && sameOwner;
    source = DanmakuSegments(
      cid,
      (index, token) async {
        if (!current() || cid <= 0) return null;
        final List<DanmakuElem> items;
        if (_isFileSource) {
          if (_player.cid != cid || _player.dataSource is! FileSource) {
            return null;
          }
          final file = await (_file ??= OfflineDanmaku.read(
            path.join(
              (_player.dataSource as FileSource).dir,
              PathUtils.danmakuName,
            ),
          ));
          if (!current() || token.isCancelled || file == null) return null;
          items = await file.rows(index, token: token);
        } else {
          final response = await TvDanmakuSource.load(
            cid: cid,
            aid: _player.currentAid,
            part: index + 1,
            token: token,
            current: current,
          );
          if (!current() || token.isCancelled || response == null) return null;
          if (response.state == 1) _player.dmState.add(cid);
          items = response.elems;
        }
        if (!current() || token.isCancelled) return null;
        return DanmakuSegment(
          items,
          filters: _player.filters,
          merge: _player.mergeDanmaku,
          countUsers: _player.mergeDanmakuUsers,
          self: _loggedIn ? _player.midHash : null,
        );
      },
      loadTimeout: _isFileSource ? null : const Duration(seconds: 10),
      onLoad: TvNativeDanmaku.tracing ? TvNativeDanmaku.reportSegment : null,
    );
    return source;
  }

  void dispose() {
    _disposed = true;
    segments.dispose();
    _file = null;
  }

  List<DanmakuElem>? getCurrentDanmaku(int progress) =>
      segments.at(progress, duration: _player.durationInMilliseconds);
}
