import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../logic/clip.dart';
import '../logic/recover_recordings.dart';
import '../logic/timeline_json.dart';
import '../media/video_info.dart';
import '../media/video_keeper.dart';
import 'import_controller.dart';

/// 時間軸上有哪些段（剪輯頁的片段列照這個畫）。
class TimelineState {
  const TimelineState({
    this.clips = const [],
    this.loaded = false,
    this.error,
    this.organizing = false,
  });

  /// 照順序的所有片段。
  final List<Clip> clips;

  /// 開 app 的第一次讀取做完了（成功或失敗都算）。沒做完時不能說「沒有片段」。
  final bool loaded;

  /// 讀不到時的完整錯誤；null 表示沒問題。
  final String? error;

  /// 開 app（或清空）後正在找回上次沒存進時間軸的錄影。這時錄影、匯入都要等，
  /// 不然新錄的會排到被找回的舊錄影前面，或存檔壞掉時寫不進去而被丟掉。
  final bool organizing;

  /// 可以錄影、匯入、打開某一段：讀完了、沒有錯、沒在整理。
  bool get ready => loaded && error == null && !organizing;
}

/// 找回錄影最多等多久；超過就顯示錯誤，不能永遠卡在「整理中」。
final recoveryTimeoutProvider = Provider<Duration>(
  (ref) => const Duration(seconds: 60),
);

final timelineControllerProvider =
    NotifierProvider<TimelineController, TimelineState>(TimelineController.new);

/// 管時間軸的內容：讀、加一段、改一段的剪點。
/// 讀和寫都走 [TimelineStore]（讀 + 改 + 寫在同一個交易），
/// 這裡再讓所有操作排隊一個一個做，畫面上的清單才不會被比較晚回來的舊結果蓋掉。
class TimelineController extends Notifier<TimelineState> {
  Future<void> _queue = Future.value();

  @override
  TimelineState build() => const TimelineState();

  Future<void>? _startup;

  /// 從資料庫讀出時間軸。讀不到時 [TimelineState.error] 是完整錯誤，不丟例外。
  Future<void> load() => _run(_loadNow);

  Future<void> _loadNow() async {
    final store = ref.read(timelineStoreProvider);
    try {
      final clips = await store.load() ?? const <Clip>[];
      _set(clips: clips, error: null);
    } on TimelineFormatException catch (e) {
      _set(clips: const [], error: '時間軸的存檔讀不懂：$e');
    } catch (e, stack) {
      _set(clips: const [], error: '讀時間軸失敗：$e\n$stack');
    }
  }

  /// 開 app 時做一次：讀時間軸 → 列出沒用到的匯入影片 → 找回沒存進時間軸的錄影。
  /// 做完之前 [TimelineState.organizing] 是 true。叫兩次只做一次。
  Future<void> startup() => _startup ??= _startupNow();

  Future<void> _startupNow() {
    state = TimelineState(
      clips: state.clips,
      loaded: state.loaded,
      error: state.error,
      organizing: true,
    );
    return _run(() async {
      try {
        await _loadNow();
        if (state.error == null) await _tidy();
      } finally {
        _set(organizing: false);
      }
    });
  }

  /// 清空時間軸（影片檔不刪，相簿讀取權限放掉），再馬上找回 `rec_` 錄影。寫入失敗時丟出原本的錯誤，畫面不變。
  Future<void> clear() {
    final store = ref.read(timelineStoreProvider);
    return _run(() async {
      await store.save(const []);
      _set(clips: const [], error: null, organizing: true);
      try {
        await _tidy();
      } finally {
        _set(organizing: false);
      }
    });
  }

  /// 列沒用到的匯入影片、找回錄影、放掉沒用到的相簿權限；每一步的問題都寫進開 app 提示，不丟例外。
  Future<void> _tidy() async {
    final notes = ref.read(startupNotesProvider.notifier);
    final timeout = ref.read(recoveryTimeoutProvider);
    final used = {for (final clip in state.clips) clip.file};
    try {
      await _listUnusedImports(used, notes).timeout(timeout);
      await _recover(used, notes).timeout(timeout);
      // 排最後：就算卡住超時，錄影也已經找回來了
      await _releaseUnusedPermissions(used, notes).timeout(timeout);
    } on TimeoutException {
      if (ref.mounted) {
        notes.add('整理上次的影片超過 ${timeout.inSeconds} 秒還沒做完，先跳過（影片都沒刪）');
      }
    } catch (e, stack) {
      if (ref.mounted) notes.add('整理上次的影片失敗：$e\n$stack');
    }
  }

  Future<void> _listUnusedImports(Set<String> used, StartupNotes notes) async {
    try {
      final found = await ref.read(videoKeeperProvider).leftovers(null);
      final unused = found.where((f) {
        final name = f.substring(f.lastIndexOf('/') + 1);
        return name.startsWith(importPrefix) && !used.contains(f);
      }).toList();
      if (unused.isEmpty || !ref.mounted) return;
      notes.add('app 裡有沒用到的影片（沒有刪除）：\n${unused.join('\n')}');
    } catch (e, stack) {
      if (ref.mounted) notes.add('檢查沒用到的影片失敗：$e\n$stack');
    }
  }

  /// 時間軸沒用到的相簿讀取權限放掉（系統有數量上限）。
  /// 只在時間軸讀得懂時做，不然不知道哪些還在用。
  Future<void> _releaseUnusedPermissions(
    Set<String> used,
    StartupNotes notes,
  ) async {
    final content = ref.read(contentVideosProvider);
    final List<String> held;
    try {
      held = await content.persisted();
    } catch (e, stack) {
      if (ref.mounted) notes.add('讀不到保留中的相簿權限：$e\n$stack');
      return;
    }
    for (final uri in held) {
      // 超時後整理已經結束，使用者可能正在匯入，不能再放
      if (!ref.mounted || !state.organizing) return;
      if (used.contains(uri)) continue;
      try {
        await content.release(uri);
      } catch (e, stack) {
        if (ref.mounted) notes.add('放不掉沒用到的相簿權限：$uri\n$e\n$stack');
      }
    }
  }

  Future<void> _recover(Set<String> used, StartupNotes notes) async {
    final List<String> orphans;
    try {
      orphans = await ref.read(videoKeeperProvider).orphanRecordings(used);
    } catch (e, stack) {
      if (ref.mounted) notes.add('找上次沒存進時間軸的錄影失敗：$e\n$stack');
      return;
    }
    if (orphans.isEmpty) return;

    final runner = ref.read(mediaRunnerProvider);
    final found = <OrphanRecording>[];
    for (final file in orphans) {
      try {
        final info = await readVideoInfo(runner, file);
        found.add(
          OrphanRecording.readable(file, lengthInFrames: info.lengthInFrames),
        );
      } catch (e, stack) {
        found.add(
          OrphanRecording.unreadable(
            file,
            error: e is MediaProbeException ? e.message : '$e\n$stack',
          ),
        );
      }
    }
    final plan = planRecovery(found);
    if (!ref.mounted) return;
    for (final problem in plan.problems) {
      notes.add(problem);
    }
    if (plan.clips.isEmpty) return;
    try {
      final clips = await ref.read(timelineStoreProvider).appendAll(plan.clips);
      _set(clips: clips);
      notes.add('找回 ${plan.clips.length} 段上次錄的影片，已加到時間軸最後面');
    } catch (e, stack) {
      if (ref.mounted) {
        notes.add('找回的錄影寫不進時間軸（影片檔都沒刪）：$e\n$stack');
      }
    }
  }

  /// 加一段到最後面，回傳加完的時間軸。寫入失敗時丟出原本的錯誤，畫面上的清單不變。
  Future<List<Clip>> append(Clip clip) {
    final store = ref.read(timelineStoreProvider);
    return _run(() async {
      final clips = await store.append(clip);
      _set(clips: clips, error: null);
      return clips;
    });
  }

  /// 改第 [index] 段（從 0 開始）的剪點，回傳改完的時間軸。
  /// 那一段已經是別支影片、或沒有那一段時丟 [ClipException]。
  Future<List<Clip>> replaceAt(int index, Clip clip) {
    final store = ref.read(timelineStoreProvider);
    return _run(() async {
      final clips = await store.replaceAt(index, clip);
      _set(clips: clips, error: null);
      return clips;
    });
  }

  static const _keep = Object();

  /// 只改有傳的欄位；畫面關掉後才做完的操作：資料庫已經寫了，畫面不用更新。
  void _set({List<Clip>? clips, Object? error = _keep, bool? organizing}) {
    if (!ref.mounted) return;
    state = TimelineState(
      clips: clips ?? state.clips,
      loaded: true,
      error: identical(error, _keep) ? state.error : error as String?,
      organizing: organizing ?? state.organizing,
    );
  }

  /// 一次只做一個；前一個失敗不會讓後面的卡住。
  Future<T> _run<T>(Future<T> Function() operation) {
    final result = _queue.then((_) => operation());
    _queue = result.then<void>((_) {}, onError: (_) {});
    return result;
  }
}
