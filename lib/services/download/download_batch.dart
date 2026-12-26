typedef DownloadTask = ({int? cid, Future<bool> Function() enqueue});

/// Acknowledges only jobs whose metadata was persisted by DownloadService.
/// Enqueue sequentially to keep disk writes bounded on large seasons.
class DownloadBatch {
  DownloadBatch(this.queued);

  final Set<int> queued;
  final _pending = <int>{};

  Future<({int added, int failed, int skipped})> submit(
    Iterable<DownloadTask> tasks,
  ) async {
    var added = 0;
    var failed = 0;
    var skipped = 0;
    for (final task in tasks) {
      final cid = task.cid;
      if (cid == null || cid <= 0) {
        failed++;
        continue;
      }
      if (queued.contains(cid) || !_pending.add(cid)) {
        skipped++;
        continue;
      }
      try {
        if (await task.enqueue()) {
          queued.add(cid);
          added++;
        } else {
          skipped++;
        }
      } catch (_) {
        // A missing episode or disk error must leave that item retryable.
        failed++;
      } finally {
        _pending.remove(cid);
      }
    }
    return (added: added, failed: failed, skipped: skipped);
  }
}
