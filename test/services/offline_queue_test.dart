import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:PiliPlus/http/download.dart';
import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/models/video/play/url.dart';
import 'package:PiliPlus/models_new/download/bili_download_entry_info.dart';
import 'package:PiliPlus/models_new/download/bili_download_media_file_info.dart';
import 'package:PiliPlus/plugin/pl_player/models/data_source.dart';
import 'package:PiliPlus/services/download/download_service.dart';
import 'package:PiliPlus/utils/path_utils.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:path/path.dart' as path;

class _StagedQueue extends DownloadService {
  @override
  Future<void> queueDownload(BiliDownloadEntryInfo entry) => Future.value();
}

class _Queue extends DownloadService {
  final pending = <int, Completer<void>>{};
  final resolved = <int>[];
  final danmakuRequests = <int>[];
  final stalledDm = <int, Completer<void>>{};
  int codec = 7;

  @override
  Future<bool> downloadDanmaku({
    required BiliDownloadEntryInfo entry,
    bool isUpdate = false,
    bool Function()? cancelled,
    CancelToken? cancelToken,
  }) async {
    danmakuRequests.add(entry.cid);
    await stalledDm[entry.cid]?.future;
    return false;
  }

  @override
  Future<BiliDownloadMediaInfo> resolveMedia(
    BiliDownloadEntryInfo entry,
  ) async {
    resolved.add(entry.cid);
    await pending[entry.cid]?.future;
    Type2File media(String kind) => Type2File(
      id: kind == 'video' ? 64 : 30216,
      baseUrl: 'https://example.invalid/${entry.cid}/$kind',
      bandwidth: 1,
      codecid: kind == 'video' ? codec : 0,
      size: 0,
      md5: '',
      noRexcode: false,
    );
    entry
      ..mediaType = 2
      ..hasDashAudio = true
      ..progressiveDurations = const [];
    return Type2(video: [media('video')], audio: [media('audio')]);
  }
}

Future<void> _until(bool Function() done) async {
  for (var i = 0; i < 300; i++) {
    if (done()) return;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  fail('Timed out waiting for offline transfer');
}

Future<BiliDownloadEntryInfo> _fixture(
  int cid, {
  bool done = false,
  bool paused = false,
}) async {
  final page = path.join(downloadPath, '1');
  final dir = path.join(page, 'c_$cid');
  final entry =
      BiliDownloadEntryInfo(
          progressiveDurations: const [1000, 2000],
          typeTag: '64',
          isCompleted: done,
          totalBytes: 4,
          downloadedBytes: done ? 4 : 0,
          title: '集 $cid',
          cover: '',
          preferedVideoQuality: 64,
          guessedTotalBytes: 4,
          totalTimeMilli: 3000,
          danmakuCount: 0,
          avid: 1,
          bvid: 'BV1xx411c7mD',
          pageData: PageInfo(cid: cid, page: cid, hasAlias: false, tid: 1),
        )
        ..entryDirPath = dir
        ..pageDirPath = page
        ..status = paused ? .pause : .wait;
  await Directory(path.join(dir, '64')).create(recursive: true);
  await File(path.join(dir, 'entry.json'))
      .writeAsString(jsonEncode(entry.toJson()));
  await File(path.join(dir, PathUtils.coverName)).writeAsBytes([1]);
  return entry;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory scratch;
  final requests = <String>[];
  final ranges = <String, String>{};
  final streams = <String, StreamController<Uint8List>>{};
  setUpAll(() async {
    scratch = await Directory.systemTemp.createTemp('piliplus-offline-');
    appSupportDirPath = scratch.path;
    tmpDirPath = scratch.path;
    await GStorage.init();
    await GStorage.setting.putAll({
      SettingBoxKey.cachePlayInfo: false,
      SettingBoxKey.enableSponsorBlock: false,
    });
    Request();
    Request.http11Dio.interceptors.insert(
      0,
      InterceptorsWrapper(
        onRequest: (o, h) {
          requests.add(o.uri.path);
          ranges[o.uri.path] = o.headers['range'].toString();
          final stream = streams[o.uri.path];
          final headers = {'content-length': ['2']};
          final body = stream == null
              ? ResponseBody.fromBytes([1, 2], 200, headers: headers)
              : ResponseBody(stream.stream, 200, headers: headers);
          h.resolve(
            Response<ResponseBody>(
              requestOptions: o,
              statusCode: 200,
              data: body,
            ),
          );
        },
      ),
    );
  });
  setUp(() async {
    requests.clear();
    ranges.clear();
    streams.clear();
    downloadPath = (await scratch.createTemp('多段 缓存#')).path;
  });
  tearDownAll(() async {
    Request.http11Dio.close(force: true);
    await Hive.close();
    await scratch.delete(recursive: true);
  });
  test(
    'media durations prefer millisecond metadata or complete progressive parts',
    () {
      expect(
        DownloadHttp.mediaDuration(PlayUrlModel(timeLength: 254635), 255000),
        254635,
      );
      final p = PlayUrlModel()..durl = [Durl(length: 1011), Durl(length: 1080)];
      expect(DownloadHttp.mediaDuration(p, 3000), 2091);
      p.durl!.last.length = 0;
      expect(DownloadHttp.mediaDuration(p, 3000), 3000);
      expect(
        DownloadHttp.mediaDuration(PlayUrlModel(dash: Dash(duration: 361)), 0),
        361000,
      );
      expect(DownloadHttp.mediaDuration(PlayUrlModel(timeLength: -1), -1), 0);
    },
  );
  test('old local duration is refined once for the active file, never a partial clock or stale entry', () async {
    final entry = await _fixture(5, done: true);
    entry
      ..progressiveDurations = const []
      ..totalTimeMilli = 255000;
    final service = _StagedQueue();
    service.downloadList.add(entry);
    await service.recordMediaDuration(entry, 0);
    await service.recordMediaDuration(entry, 1050);
    expect(entry.totalTimeMilli, 255000);
    await service.recordMediaDuration(entry, 254640);
    expect(entry.totalTimeMilli, 254640);
    service.downloadList.clear();
    await service.recordMediaDuration(entry, 253100);
    final disk = jsonDecode(
      await File(path.join(entry.entryDirPath, 'entry.json')).readAsString(),
    );
    expect(disk['total_time_milli'], 254640);
    service.downloadList.add(entry);
    entry.progressiveDurations = const [125000, 129640];
    await service.recordMediaDuration(entry, 254400);
    expect(entry.totalTimeMilli, 254640);
  });
  test(
    'audio-only cache needs just one DASH file and survives a rescan',
    () async {
      final service = _Queue();
      final entry = await _fixture(75, done: true)
        ..mediaType = 2
        ..hasDashAudio = true
        ..audioOnly = true
        ..audioQuality = 30216
        ..audioQualityPithyDescription = '标准'
        ..progressiveDurations = const []
        ..mediaBytes = const [4];
      await File(path.join(entry.entryDirPath, '64', PathUtils.videoNameType2))
          .writeAsBytes([1, 2, 3, 4]);
      await File(path.join(entry.entryDirPath, 'entry.json'))
          .writeAsString(jsonEncode(entry.toJson()));
      service.initDownloadList();
      await service.waitForInitialization;
      final saved = service.downloadList.single;
      expect(saved.audioOnly, isTrue);
      expect(saved.audioQualityPithyDescription, '标准');
      expect(saved.audioQuality, 30216);
      expect(FileSource.fromEntry(saved).audioSource, isNull);
      expect(saved.totalBytes, 4);
    },
  );

  test('missing parts go to repair queue, valid parts survive rescans with local URIs', () async {
    final entry = await _fixture(1, done: true);
    File part(int i) => File(path.join(entry.entryDirPath, '64', '$i.mp4'));
    await part(0).writeAsBytes([1, 2]);
    final corrupt = await _fixture(2);
    await File(path.join(corrupt.entryDirPath, 'entry.json'))
        .writeAsString('{');
    final service = _Queue()..initDownloadList();
    await service.waitForInitialization;
    expect(service.scanError, isNotNull);
    expect(service.downloadList, isEmpty);
    expect(
      service.waitDownloadQueue.single.status,
      DownloadStatus.failDownload,
    );
    await part(1).writeAsBytes([3, 4]);
    final cover = File(path.join(entry.entryDirPath, PathUtils.coverName));
    await cover.writeAsBytes([0, 1, 2]);
    for (var i = 0; i < 2; i++) {
      service.initDownloadList();
      await service.waitForInitialization;
      expect(service.downloadList.single.cid, 1);
      expect(service.waitDownloadQueue, isEmpty);
    }
    final stored = service.downloadList.single;
    expect(stored.localCover, cover.path);
    expect(stored.audioQuality, isNull);
    stored.audioQuality = 30216;
    expect(
      BiliDownloadEntryInfo.fromJson(
        stored.toJson(),
        stored.entryDirPath,
      ).audioQuality,
      30216,
    );
    final source = FileSource.fromEntry(stored);
    expect(source.parts.map((e) => e.durationMs), [1000, 2000]);
    expect(Uri.parse(source.parts.last.url).toFilePath(), part(1).path);
    expect(progressivePlaylist(source.parts), contains(',length=2.0;'));
    const bare = 'https://example.invalid/测试;一';
    expect(
      progressivePlaylist([(url: bare, durationMs: 0)]),
      contains('%${utf8.encode(bare).length}%$bare;'),
    );
  });

  test('DASH completes once per item, skips paused entries and preserves them across restart', () async {
    await _fixture(1);
    await _fixture(2, paused: true);
    await _fixture(3);
    final service = _Queue()..initDownloadList();
    await service.waitForInitialization;
    service.nextDownload();
    await _until(
      () => service.downloadList.length == 2 && service.curCid == null,
    );
    expect(service.resolved, unorderedEquals([1, 3]));
    expect(
      requests,
      unorderedEquals(['/1/video', '/1/audio', '/3/video', '/3/audio']),
    );
    expect(service.waitDownloadQueue.single.cid, 2);
    service.initDownloadList();
    await service.waitForInitialization;
    expect(service.downloadList.map((e) => e.cid), unorderedEquals([1, 3]));
    expect(service.waitDownloadQueue.single.status, DownloadStatus.pause);
    final finished = service.downloadList.first;
    expect(finished.totalBytes, 4);
    expect(finished.downloadedBytes, 4);
    expect(finished.mediaBytes, [2, 2]);
    expect(await service.bytesOnDisk(), greaterThan(8));
    await File(path.join(finished.entryDirPath, '64', PathUtils.audioNameType2))
        .delete();
    service.initDownloadList();
    await service.waitForInitialization;
    expect(service.downloadList, hasLength(1));
    expect(
      service.waitDownloadQueue.firstWhere((e) => e.cid == finished.cid).status,
      DownloadStatus.failDownload,
    );
  });

  test('truncated video is detected and changed codecs never resume incompatible bytes', () async {
    await _fixture(1);
    final service = _Queue()..initDownloadList();
    await service.waitForInitialization;
    service.nextDownload();
    await _until(
      () => service.downloadList.isNotEmpty && service.curCid == null,
    );
    final dir = service.downloadList.single.entryDirPath;
    await File(path.join(dir, '64', PathUtils.videoNameType2))
        .writeAsBytes([1]);
    service.initDownloadList();
    await service.waitForInitialization;
    expect(
      service.waitDownloadQueue.single.status,
      DownloadStatus.failDownload,
    );
    service.codec = 12;
    ranges.clear();
    await service.queueDownload(service.waitDownloadQueue.single);
    await _until(
      () => service.downloadList.isNotEmpty && service.curCid == null,
    );
    // A changed representation requests the entire file without Range.
    expect(ranges, {'/1/video': 'null', '/1/audio': 'bytes=2-'});
    expect(service.downloadList.single.totalBytes, 4);
  });

  for (final failedTrack in ['video', 'audio']) {
    test('a failed $failedTrack cancels a stalled peer and keeps the previous index', () async {
      final entry = await _fixture(4);
      final index = File(path.join(entry.entryDirPath, '64', 'index.json'));
      await index.writeAsString('previous');
      await _fixture(5);
      for (final track in ['video', 'audio']) {
        streams['/4/$track'] = StreamController<Uint8List>();
      }
      final service = _Queue()..initDownloadList();
      await service.waitForCurrentScan();
      final first = service.waitDownloadQueue.firstWhere((e) => e.cid == 4);
      await service.queueDownload(first);
      await _until(() => streams.values.every((s) => s.hasListener));
      streams['/4/$failedTrack']!.addError(const FormatException('bad media'));
      await _until(() => service.downloadList.length == 1 && service.curCid == null);
      expect(service.downloadList.single.cid, 5);
      expect(first.status, failedTrack == 'audio'
          ? DownloadStatus.failDownloadAudio : DownloadStatus.failDownload);
      expect(streams.values.every((s) => !s.hasListener), isTrue);
      expect(await index.readAsString(), 'previous');
      for (final s in streams.values) {
        await s.close();
      }
    });
  }

  test('pause drains both stalled writers before restarting the same CID', () async {
    await _fixture(6);
    for (final track in ['video', 'audio']) {
      streams['/6/$track'] = StreamController<Uint8List>();
    }
    final service = _Queue()..initDownloadList();
    await service.waitForCurrentScan();
    final entry = service.waitDownloadQueue.single;
    await service.queueDownload(entry);
    await _until(() => streams.values.every((s) => s.hasListener));
    await service.cancelDownload(isDelete: false, downloadNext: false)
        .timeout(const Duration(seconds: 2));
    expect(entry.status, DownloadStatus.pause);
    expect(streams.values.every((s) => !s.hasListener), isTrue);
    for (final s in streams.values) {
      await s.close();
    }
    streams.clear();
    await service.queueDownload(entry);
    await _until(() => service.downloadList.length == 1);
    expect(service.downloadList.single, same(entry));
    expect(service.resolved, [6, 6]);
  });

  test('late media resolution cannot restart a paused transfer', () async {
    await _fixture(1);
    final service = _Queue()..initDownloadList();
    await service.waitForInitialization;
    final entry = service.waitDownloadQueue.single;
    final barrier = service.pending[1] = Completer<void>();
    final task = service.queueDownload(entry);
    await _until(() => service.resolved.isNotEmpty);
    final pause = service.cancelDownload(isDelete: false, downloadNext: false);
    barrier.complete();
    await Future.wait([task, pause]);
    expect(requests, isEmpty);
    expect(entry.status, DownloadStatus.pause);
    service.initDownloadList();
    await service.waitForInitialization;
    expect(service.waitDownloadQueue.single.status, DownloadStatus.pause);
  });

  for (final phase in ['address', 'danmaku']) {
    test(
      'offline pause and start next item without waiting on a stalled $phase request',
      () async {
        await _fixture(1);
        await _fixture(2, paused: true);
        final service = _Queue()..initDownloadList();
        await service.waitForInitialization;
        final old = service.waitDownloadQueue.firstWhere((e) => e.cid == 1);
        final next = service.waitDownloadQueue.firstWhere((e) => e.cid == 2);
        final pending = phase == 'address'
            ? service.pending
            : service.stalledDm;
        final barrier = pending[1] = Completer<void>();
        addTearDown(() {
          if (!barrier.isCompleted) barrier.complete();
        });
        final load = service.queueDownload(old);
        await _until(
          () =>
              (phase == 'address' ? service.resolved : service.danmakuRequests)
                  .contains(1),
        );
        expect(service.hasActiveTransfer, isTrue);
        await service
            .cancelDownload(isDelete: false, downloadNext: false)
            .timeout(const Duration(seconds: 1));
        await load;
        expect(old.status, DownloadStatus.pause);
        expect(service.hasActiveTransfer, isFalse);
        await service.queueDownload(next);
        await _until(() => service.downloadList.length == 1);
        expect(service.downloadList.single.cid, 2);
        barrier.complete();
        await Future<void>.delayed(const Duration(milliseconds: 25));
        expect(service.waitDownloadQueue.single.status, DownloadStatus.pause);
        expect(requests, unorderedEquals(['/2/video', '/2/audio']));
        expect(service.curCid, isNull);
      },
    );
  }

  test(
    'a stale offline row cannot resume a different file with the same CID',
    () async {
      final old = await _fixture(33, paused: true);
      final service = _Queue()..initDownloadList();
      await service.waitForInitialization;
      expect(service.waitDownloadQueue.single, equals(old));
      expect(service.ownsEntry(old), isFalse);
      expect(service.ownsEntry(service.waitDownloadQueue.single), isTrue);
      await service.queueDownload(old);
      expect(service.resolved, isEmpty);
      expect(service.curDownload.value, isNull);
    },
  );

  test(
    'older cache files remain valid and publication metadata is optional',
    () async {
      final entry = await _fixture(100);
      final original = entry.toJson();
      expect(original.containsKey('pubdate'), isFalse);
      expect(
        BiliDownloadEntryInfo.fromJson(original, entry.entryDirPath).published,
        isNull,
      );
      entry.published = 1712449256;
      expect(
        BiliDownloadEntryInfo.fromJson(
          entry.toJson(),
          entry.entryDirPath,
        ).published,
        1712449256,
      );
    },
  );

  test(
    'deleting a finished group keeps its queued siblings and unrelated files',
    () async {
      final entry = await _fixture(1, done: true);
      for (var i = 0; i < 2; i++) {
        await File(path.join(entry.entryDirPath, '64', '$i.mp4'))
            .writeAsBytes([1, 2]);
      }
      final queued = await _fixture(2);
      final other = await File(path.join(entry.pageDirPath, 'notes.txt'))
          .writeAsString('keep');
      final service = _Queue()..initDownloadList();
      await service.waitForInitialization;
      await GStorage.watchProgress.putAll({'1': 2000, '2': 1000});
      await service.deletePage(pageDirPath: entry.pageDirPath);
      expect(GStorage.watchProgress.get('1'), isNull);
      expect(GStorage.watchProgress.get('2'), 1000);
      expect(service.downloadList, isEmpty);
      expect(service.waitDownloadQueue.single.cid, 2);
      expect(Directory(entry.entryDirPath).existsSync(), isFalse);
      expect(Directory(queued.entryDirPath).existsSync(), isTrue);
      expect(other.readAsStringSync(), 'keep');
    },
  );
}
