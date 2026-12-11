import 'dart:async';

import 'package:app/logic/thumb_index.dart';
import 'package:app/media/thumb_store.dart';
import 'package:app/media/thumbnailer.dart';

ThumbSet thumbSet(ThumbStage stage, int count, [String dir = '/t']) => ThumbSet(
  stage: stage,
  files: [for (var i = 0; i < count; i++) '$dir/${stage.name}/$i.jpg'],
);

/// 假的縮圖位置管理：記下被叫過什麼。
class FakeThumbStore implements ThumbStore {
  final log = <String>[];

  /// 下一次 [open] 要丟的錯誤。
  Object? openError;

  /// 依路徑決定 [open] 要不要丟錯（錯誤訊息帶路徑才分得出是哪一支）。
  bool failWithPath = false;
  Object? markError;
  List<String> pruneProblems = const [];
  final pruned = <Set<String>>[];
  List<String> warnings = const [];

  /// 有放東西就代表之前做好了。
  (ThumbSet, ThumbSet)? cached;

  /// 不是 null 時，[open] 要等它放行。
  Completer<void>? openGate;

  @override
  Future<ThumbPlace> open(String videoPath) async {
    log.add('open $videoPath');
    final gate = openGate;
    openGate = null;
    if (gate != null) await gate.future;
    if (openError case final e?) throw e;
    if (failWithPath) throw StateError('縮圖壞了 $videoPath');
    return ThumbPlace(
      directory: '/t$videoPath',
      coarse: cached?.$1,
      fine: cached?.$2,
      warnings: warnings,
    );
  }

  @override
  Future<void> markComplete(
    ThumbPlace place, {
    required ThumbSet coarse,
    required ThumbSet fine,
  }) async {
    log.add('mark ${place.directory}');
    if (markError case final e?) throw e;
  }

  @override
  Future<List<String>> prune(Set<String> inUse) async {
    pruned.add(inUse);
    return pruneProblems;
  }
}

/// 一個由測試控制何時完成的縮圖工作。
class FakeThumbJob {
  FakeThumbJob(this.videoPath, this.videoLength, this.directory);

  final String videoPath;
  final Duration videoLength;
  final String directory;

  final coarse = Completer<ThumbSet>();
  final fine = Completer<ThumbSet>();
  int cancelCalls = 0;
  int pauseCalls = 0;
  int resumeCalls = 0;
  Object? pauseError;

  /// 取消後，兩段是否自動以「已取消」結束（false：測試自己控制）。
  bool finishOnCancel = true;
  Object? cancelError;

  late final job = ThumbJob(
    coarse.future,
    fine.future,
    cancel: () async {
      cancelCalls++;
      if (finishOnCancel) finishCancelled();
      if (cancelError case final e?) throw e;
    },
    pause: () async {
      pauseCalls++;
      if (pauseError case final e?) throw e;
    },
    resume: () => resumeCalls++,
  );

  void finishCancelled() {
    if (!coarse.isCompleted) {
      coarse.completeError(const ThumbnailCancelledException());
    }
    if (!fine.isCompleted) {
      fine.completeError(const ThumbnailCancelledException());
    }
  }
}

/// 記下建立過的所有假工作。
class FakeThumbStarter {
  final jobs = <FakeThumbJob>[];
  Object? error;

  ThumbJob call({
    required String videoPath,
    required Duration videoLength,
    required String directory,
  }) {
    if (error case final e?) throw e;
    final fake = FakeThumbJob(videoPath, videoLength, directory);
    jobs.add(fake);
    return fake.job;
  }

  FakeThumbJob get single => jobs.single;
}
