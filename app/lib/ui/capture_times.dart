/// 每支檔案的拍攝時間：時間軸出現新檔案就去讀，讀過的記著（只放記憶體，
/// 每次開 app 重讀，所以以前就在時間軸上的片段也有時間戳）。
///
/// 時間戳軌、預覽、匯出都從這裡拿時間（用檔案路徑當 key）。還沒讀到的先不畫；
/// 讀的過程出錯記成 [CaptureError]，時間戳軌上顯示「!」。
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../logic/capture_time.dart';
import '../logic/clip.dart';
import '../logic/timestamp.dart';
import '../media/capture_time_reader.dart';
import 'import_controller.dart';
import 'timeline_controller.dart';

final captureTimeReaderProvider = Provider<CaptureTimeReader>(
  (ref) => CaptureTimeReader(
    runner: ref.read(mediaRunnerProvider),
    content: ref.read(contentVideosProvider),
  ),
);

final captureTimesProvider =
    NotifierProvider<CaptureTimesController, Map<String, CaptureInfo>>(
      CaptureTimesController.new,
    );

class CaptureTimesController extends Notifier<Map<String, CaptureInfo>> {
  /// 正在讀的檔案（同一支不會同時讀兩次）。
  final _inflight = <String, Future<void>>{};

  @override
  Map<String, CaptureInfo> build() {
    ref.listen(
      timelineControllerProvider.select((s) => s.clips),
      (_, clips) => _sync(clips),
    );
    // 第一次不能在 build 裡改 state，等 build 完再開始
    scheduleMicrotask(() {
      if (ref.mounted) _sync(ref.read(timelineControllerProvider).clips);
    });
    return const {};
  }

  void _sync(List<Clip> clips) {
    final used = filesNeedingTime(clips);
    // 不在時間軸、也不在復原紀錄裡的檔案忘掉（清空後再加同一支會重讀，檔案可能換了）
    final keep = {
      ...used,
      ...ref.read(timelineControllerProvider.notifier).filesInHistory,
    };
    final next = {
      for (final e in state.entries)
        // 出錯的：這次有用到就重讀（可能是暫時的，例如權限剛放掉）
        if (keep.contains(e.key) &&
            !(e.value is CaptureError && used.contains(e.key)))
          e.key: e.value,
    };
    if (next.length != state.length) state = next;
    for (final file in used) {
      if (state.containsKey(file) || _inflight.containsKey(file)) continue;
      final clip = clips.firstWhere((c) => !c.isSolid && c.file == file);
      _inflight[file] = _enqueue(clip);
    }
  }

  /// 一支一支讀，不同時讀。ffmpeg-kit 只留最近約 10 個執行紀錄，
  /// 同時讀太多支，較早的紀錄會被擠掉，讀結果時出現「Session not found」
  /// （2026-12-18 手機上實際發生）。
  Future<void> _queue = Future.value();

  Future<void> _enqueue(Clip clip) {
    final run = _queue.then((_) => _load(clip));
    _queue = run;
    return run;
  }

  Future<void> _load(Clip clip) async {
    CaptureInfo info;
    try {
      info = await ref.read(captureTimeReaderProvider).read(clip);
    } catch (e, stack) {
      info = CaptureError('讀拍攝時間失敗\n檔案：${clip.file}\n$e\n$stack');
    } finally {
      _inflight.remove(clip.file);
    }
    if (!ref.mounted) return;
    state = {...state, clip.file: info};
  }

  /// 等到目前時間軸上每支檔案都讀完。匯出前用，才不會漏掉還沒讀到的時間戳。
  Future<void> settled() async {
    if (!ref.mounted) return;
    _sync(ref.read(timelineControllerProvider).clips);
    while (_inflight.isNotEmpty) {
      await Future.wait(_inflight.values.toList());
    }
  }
}
