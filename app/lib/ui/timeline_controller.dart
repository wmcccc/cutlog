import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../logic/clip.dart';
import '../logic/edit_history.dart';
import '../logic/recover_recordings.dart';
import '../logic/text_font.dart';
import '../logic/text_item.dart';
import '../logic/timeline.dart' show sameClips;
import '../logic/timeline_data.dart';
import '../logic/timeline_json.dart';
import '../logic/timestamp.dart';
import '../media/video_info.dart';
import '../media/video_keeper.dart';
import 'gif_previews.dart';
import 'import_controller.dart';

/// 時間軸上有哪些段（剪輯頁的片段列照這個畫）。
class TimelineState {
  const TimelineState({
    this.clips = const [],
    this.texts = const [],
    this.timestamp = const TimestampSettings(),
    this.loaded = false,
    this.error,
    this.organizing = false,
    this.canUndo = false,
    this.canRedo = false,
  });

  final bool canUndo;
  final bool canRedo;

  /// 照順序的所有片段。
  final List<Clip> clips;

  /// 所有文字（跟片段一起存、一起復原）。
  final List<TextItem> texts;

  /// 時間戳的開關和樣式（整條共用）。
  final TimestampSettings timestamp;

  /// 片段、文字、時間戳設定。
  TimelineData get data =>
      TimelineData(clips: clips, texts: texts, timestamp: timestamp);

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

  final _history = EditHistory();

  /// 復原可能用到的影片：縮圖和相簿權限這次開著的期間要留著。
  Set<String> get filesInHistory => _history.files;

  @override
  TimelineState build() => const TimelineState();

  Future<void>? _startup;

  /// 從資料庫讀出時間軸。讀不到時 [TimelineState.error] 是完整錯誤，不丟例外。
  Future<void> load() => _run(_loadNow);

  Future<void> _loadNow() async {
    final store = ref.read(timelineStoreProvider);
    try {
      final data = await store.loadData() ?? const TimelineData();
      _set(
        clips: data.clips,
        texts: data.texts,
        timestamp: data.timestamp,
        error: null,
      );
    } on TimelineFormatException catch (e) {
      _set(
        clips: const [],
        texts: const [],
        timestamp: const TimestampSettings(),
        error: '時間軸的存檔讀不懂：$e',
      );
    } catch (e, stack) {
      _set(
        clips: const [],
        texts: const [],
        timestamp: const TimestampSettings(),
        error: '讀時間軸失敗：$e\n$stack',
      );
    }
  }

  /// 開 app 時做一次：讀時間軸 → 列出沒用到的匯入影片 → 找回沒存進時間軸的錄影。
  /// 做完之前 [TimelineState.organizing] 是 true。叫兩次只做一次。
  Future<void> startup() => _startup ??= _startupNow();

  Future<void> _startupNow() {
    state = TimelineState(
      clips: state.clips,
      texts: state.texts,
      timestamp: state.timestamp,
      loaded: state.loaded,
      error: state.error,
      organizing: true,
    );
    return _run(() async {
      try {
        await _loadNow();
        if (state.error == null) await _tidy(deleteDiscarded: true);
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
      _history.clear();
      _set(
        clips: const [],
        texts: const [],
        timestamp: const TimestampSettings(),
        error: null,
        organizing: true,
      );
      try {
        // 刪過的影片下次開 app 才刪，這裡只是不找回它們
        await _tidy(deleteDiscarded: false);
      } finally {
        _set(organizing: false);
      }
    });
  }

  /// 列沒用到的匯入影片、找回錄影、放掉沒用到的相簿權限；每一步的問題都寫進開 app 提示，不丟例外。
  Future<void> _tidy({required bool deleteDiscarded}) async {
    final notes = ref.read(startupNotesProvider.notifier);
    final timeout = ref.read(recoveryTimeoutProvider);
    final used = {for (final clip in state.clips) clip.file};
    try {
      var discarded = await _discarded(notes).timeout(timeout);
      if (deleteDiscarded) {
        await _deleteDiscarded(used, discarded, notes).timeout(timeout);
      }
      // 刪不掉的也不能當成沒用到的、或找回來
      final skip = {...used, ...discarded};
      await _listUnusedImports(skip, notes).timeout(timeout);
      await _recover(skip, notes).timeout(timeout);
      await _tidyGifPreviews(used, notes).timeout(timeout);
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

  /// 之前被刪掉的影片。紀錄讀不懂就重設（什麼都不刪），不然之後都改不了時間軸。
  Future<Set<String>> _discarded(StartupNotes notes) async {
    final store = ref.read(timelineStoreProvider);
    try {
      return await store.pendingDeletes();
    } on FormatException catch (e) {
      notes.add('刪掉的影片紀錄壞了，已重設（影片都沒刪）：$e');
      await store.setPendingDeletes({});
      return {};
    }
  }

  /// 開 app 時才真正刪掉 [discarded]。只刪「列出來確實沒人用」的檔案。
  Future<void> _deleteDiscarded(
    Set<String> used,
    Set<String> discarded,
    StartupNotes notes,
  ) async {
    if (discarded.isEmpty) return;
    final keeper = ref.read(videoKeeperProvider);
    final store = ref.read(timelineStoreProvider);
    try {
      // 錄影用 orphanRecordings：同一個檔案換個寫法也認得出還在用
      final unused = {
        ...await keeper.orphanRecordings(used),
        for (final file in await keeper.leftovers(null))
          if (!_fileName(file).startsWith(recordingPrefix) &&
              !used.contains(file))
            file,
      };
      final failed = <String>{};
      for (final file in discarded.where(unused.contains)) {
        final problem = await keeper.release(file);
        if (problem == null) continue;
        failed.add(file);
        if (ref.mounted) notes.add(problem);
      }
      // 不在清單裡的（本來就沒有、或又被用到）不用再記
      await store.setPendingDeletes(failed);
    } catch (e, stack) {
      if (ref.mounted) notes.add('刪掉不用的影片失敗（下次再試）：$e\n$stack');
    }
  }

  static String _fileName(String path) =>
      path.substring(path.lastIndexOf('/') + 1);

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

  /// 刪掉時間軸沒用到的 GIF 預覽小檔，把還在用的載進索引（預覽靠它找小檔）。
  Future<void> _tidyGifPreviews(Set<String> used, StartupNotes notes) async {
    try {
      final problems = await ref.read(gifPreviewsProvider.notifier).tidy(used);
      if (!ref.mounted) return;
      for (final problem in problems) {
        notes.add(problem);
      }
    } catch (e, stack) {
      if (ref.mounted) notes.add('整理 GIF 預覽小檔失敗：$e\n$stack');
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
    // 匯入的字型檔也靠這種權限讀：清單讀不到就不知道哪些是字型，寧可一個都不放
    final Set<String> fontUris;
    try {
      fontUris = {
        for (final f in await ref.read(fontStoreProvider).load()) f.uri,
      };
    } catch (e, stack) {
      if (ref.mounted) {
        notes.add('讀不到匯入字型的清單，為了不放掉字型檔的讀取權限，這次一個權限都不放：$e\n$stack');
      }
      return;
    }
    for (final uri in held) {
      // 超時後整理已經結束，使用者可能正在匯入，不能再放
      if (!ref.mounted || !state.organizing) return;
      if (used.contains(uri) || fontUris.contains(uri)) continue;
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
  Future<List<Clip>> append(Clip clip) => _clips((d) => d.append(clip));

  /// 把 [clip] 插在整條的第 [frame] 格（播放線）；規則見 [TimelineData.insertAt]。
  Future<List<Clip>> insertAt(int frame, Clip clip) =>
      _clips((d) => d.insertAt(frame, clip).data);

  /// 第 [index] 段（[expected] 是畫面上看到的）在原片第 [sourceFrame] 格做定格。
  Future<List<Clip>> freezeAt(
    int index,
    Clip expected,
    int sourceFrame, {
    required int frames,
  }) => _clips(
    (d) =>
        d.freezeAt(index, sourceFrame, frames: frames, expected: expected).data,
  );

  /// 改第 [index] 段（從 0 開始）的剪點，回傳改完的時間軸。
  /// 那一段已經是別支影片、或沒有那一段時丟 [ClipException]。
  /// [expected] 是畫面上看到的那一段；時間軸上已經不一樣就丟 [ClipException]。
  /// [fromStart]：拖的是左邊（照片、黑白、定格的文字要照這個移，見 [TimelineData.replaceClip]）。
  Future<List<Clip>> replaceAt(
    int index,
    Clip clip, {
    Clip? expected,
    bool fromStart = false,
  }) => _clips((d) {
    if (expected != null) {
      if (index < 0 || index >= d.clips.length) {
        throw ClipException('時間軸沒有第 ${index + 1} 段（共 ${d.clips.length} 段）');
      }
      if (!sameClips([d.clips[index]], [expected])) {
        throw ClipException('第 ${index + 1} 段跟畫面上的不一樣，沒有改');
      }
    }
    return d.replaceClip(index, clip, fromStart: fromStart);
  });

  /// 分割、刪除；規則見 [TimelineData.split]、[TimelineData.removeClip]。
  Future<List<Clip>> split(int index, Clip expected, int frame) =>
      _clips((d) => d.split(index, expected, frame));

  Future<List<Clip>> remove(int index, Clip expected) =>
      _clips((d) => d.removeClip(index, expected));

  /// 把第 [from] 段移到第 [to] 個位置；規則見 [TimelineData.moveClip]。
  Future<List<Clip>> move(int from, int to, Clip expected) =>
      _clips((d) => d.moveClip(from, to, expected));

  /// 文字的操作（都算一個復原步驟；規則見 [TimelineData]）。
  Future<TimelineData> addText(
    int frame, {
    required String text,
    TextLook look = const TextLook(),
  }) => _edit((d) => d.addText(frame, text: text, look: look));

  Future<TimelineData> moveText(int index, int frame) =>
      _edit((d) => d.moveText(index, frame));

  Future<TimelineData> resizeText(
    int index, {
    required bool fromStart,
    required int frame,
  }) => _edit((d) => d.resizeText(index, fromStart: fromStart, frame: frame));

  Future<TimelineData> updateText(int index, {String? text, TextLook? look}) =>
      _edit((d) => d.updateText(index, text: text, look: look));

  Future<TimelineData> removeText(int index) =>
      _edit((d) => d.removeText(index));

  /// 改時間戳的開關或樣式（算一個復原步驟；設定沒變不留紀錄）。
  Future<TimelineData> setTimestamp(TimestampSettings settings) =>
      _edit((d) => d.withTimestamp(settings));

  /// 刪掉匯入的字型時：時間軸裡用它的文字和時間戳換成思源黑體，
  /// 復原紀錄的每一步也換掉（所以按復原拿不回已刪的字型）。
  /// 這不算一個復原步驟。寫入失敗時丟錯，什麼都沒換。
  Future<void> replaceFont(String id) {
    final store = ref.read(timelineStoreProvider);
    return _run(() async {
      final data = await store.changeData((d) => replaceFontInTimeline(d, id));
      _history.mapAll((d) => replaceFontInTimeline(d, id));
      _set(
        clips: data.clips,
        texts: data.texts,
        timestamp: data.timestamp,
        error: null,
      );
    });
  }

  /// 回到上一步／重做；沒得做時什麼都不做。寫入失敗時丟錯，紀錄不變。
  Future<void> undo() =>
      _travel(() => _history.undoTarget, (c) => _history.undone(c));

  Future<void> redo() =>
      _travel(() => _history.redoTarget, (c) => _history.redone(c));

  Future<void> _travel(
    TimelineData? Function() target,
    void Function(TimelineData current) done,
  ) {
    final store = ref.read(timelineStoreProvider);
    return _run(() async {
      final to = target();
      if (to == null) return;
      var before = const TimelineData();
      final data = await store.changeData((current) {
        before = current;
        return to;
      });
      done(before);
      _set(
        clips: data.clips,
        texts: data.texts,
        timestamp: data.timestamp,
        error: null,
      );
    });
  }

  Future<List<Clip>> _clips(TimelineData Function(TimelineData) edit) async =>
      (await _edit(edit)).clips;

  /// 改時間軸（片段和文字）並記進復原紀錄。
  Future<TimelineData> _edit(TimelineData Function(TimelineData) edit) {
    final store = ref.read(timelineStoreProvider);
    return _run(() async {
      var before = const TimelineData();
      final data = await store.changeData((current) {
        before = current;
        return edit(current);
      });
      _history.record(before, data);
      _set(
        clips: data.clips,
        texts: data.texts,
        timestamp: data.timestamp,
        error: null,
      );
      return data;
    });
  }

  static const _keep = Object();

  /// 只改有傳的欄位；畫面關掉後才做完的操作：資料庫已經寫了，畫面不用更新。
  void _set({
    List<Clip>? clips,
    List<TextItem>? texts,
    TimestampSettings? timestamp,
    Object? error = _keep,
    bool? organizing,
  }) {
    if (!ref.mounted) return;
    state = TimelineState(
      clips: clips ?? state.clips,
      texts: texts ?? state.texts,
      timestamp: timestamp ?? state.timestamp,
      loaded: true,
      error: identical(error, _keep) ? state.error : error as String?,
      organizing: organizing ?? state.organizing,
      canUndo: _history.undoTarget != null,
      canRedo: _history.redoTarget != null,
    );
  }

  /// 一次只做一個；前一個失敗不會讓後面的卡住。
  Future<T> _run<T>(Future<T> Function() operation) {
    final result = _queue.then((_) => operation());
    _queue = result.then<void>((_) {}, onError: (_) {});
    return result;
  }
}
