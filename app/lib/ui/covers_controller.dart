import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../logic/clip.dart';
import '../logic/recording_state.dart';
import '../logic/video_source.dart';
import '../media/app_directory.dart';
import '../media/cover_maker.dart';
import 'export_controller.dart';
import 'gif_previews.dart';
import 'import_controller.dart';
import 'recording_controller.dart';
import 'timeline_controller.dart';

final coverMakerProvider = Provider<CoverMaker>(
  (ref) => CoverMaker(
    ref.read(mediaRunnerProvider),
    appSupportDirectory,
    inputFor: previewInputOf(ref),
  ),
);

/// 確認原檔讀得到；讀不到就丟例外。
final videoCheckProvider = Provider<Future<void> Function(String file)>(
  (ref) => (file) async {
    if (isContentUri(file)) {
      await ref.read(contentVideosProvider).stat(file);
    } else if (!await File(file).exists()) {
      throw FileSystemException('找不到影片檔', file);
    }
  },
);

/// 片段列的封面。key 是 [CoverMaker.nameFor]。
class CoversState {
  const CoversState({
    this.ready = const {},
    this.errors = const {},
    this.unreadable = const {},
  });

  /// 原檔讀不到的影片（它們沒有封面）。
  final Set<String> unreadable;

  /// 做好的封面檔路徑。
  final Map<String, String> ready;

  /// 做失敗的完整錯誤。
  final Map<String, String> errors;
}

final coversControllerProvider =
    NotifierProvider<CoversController, CoversState>(CoversController.new);

/// 照時間軸上的順序，一次做一張封面。錄影中、匯出中先等（不跟它們搶 CPU）。
/// 時間軸整理好之後清一次沒用到的封面。
class CoversController extends Notifier<CoversState> {
  bool _working = false;
  bool _cleaned = false;

  @override
  CoversState build() {
    ref.listen<TimelineState>(
      timelineControllerProvider,
      (_, _) => _kick(),
      fireImmediately: true,
    );
    ref.listen<bool>(_busyProvider, (_, busy) {
      if (!busy) _kick();
    });
    return const CoversState();
  }

  static final _busyProvider = Provider<bool>((ref) {
    final recording = ref.watch(
      recordingControllerProvider.select(
        (s) =>
            s.phase != RecordingPhase.ready &&
            s.phase != RecordingPhase.notReady,
      ),
    );
    final exporting = ref.watch(exportControllerProvider.select((s) => s.busy));
    return recording || exporting;
  });

  void _kick() {
    if (_working) return;
    scheduleMicrotask(() {
      if (ref.mounted) unawaited(_run());
    });
  }

  Future<void> _run() async {
    if (_working) return;
    _working = true;
    try {
      final timeline = ref.read(timelineControllerProvider);
      if (!timeline.ready) return;
      final maker = ref.read(coverMakerProvider);

      if (!_cleaned) {
        _cleaned = true;
        final failures = await maker.removeUnused(timeline.clips);
        if (!ref.mounted) return;
        for (final failure in failures) {
          ref.read(startupNotesProvider.notifier).add(failure);
        }
      }

      while (ref.mounted) {
        if (ref.read(_busyProvider)) return; // 錄完、匯出完會再叫醒
        final clips = ref.read(timelineControllerProvider).clips;
        final Clip? next = clips.cast<Clip?>().firstWhere((clip) {
          if (clip!.isSolid) return false; // 純色，不用封面
          final key = CoverMaker.nameFor(clip);
          return !state.unreadable.contains(clip.file) &&
              !state.ready.containsKey(key) &&
              !state.errors.containsKey(key);
        }, orElse: () => null);
        if (next == null) return;
        final key = CoverMaker.nameFor(next);
        // 封面做過就一直在，要另外確認原檔還在，不然刪掉的片段看起來是好的
        try {
          await ref.read(videoCheckProvider)(next.file);
        } catch (e, stack) {
          if (!ref.mounted) return;
          // 不放進 errors（那會整段顯示在頁面上）：格子上有圖示，
          // 播到那段時預覽會顯示完整錯誤
          debugPrint('讀不到原檔：${next.file}\n$e\n$stack');
          state = CoversState(
            ready: state.ready,
            errors: state.errors,
            unreadable: {...state.unreadable, next.file},
          );
          continue;
        }
        if (!ref.mounted) return;
        try {
          final result = await maker.make(next);
          if (!ref.mounted) return;
          state = CoversState(
            ready: {...state.ready, key: result.path},
            errors: state.errors,
            unreadable: state.unreadable,
          );
        } catch (e, stack) {
          if (!ref.mounted) return;
          state = CoversState(
            ready: state.ready,
            errors: {
              ...state.errors,
              key: e is CoverException ? e.message : '$e\n$stack',
            },
            unreadable: state.unreadable,
          );
        }
      }
    } finally {
      _working = false;
    }
  }
}
