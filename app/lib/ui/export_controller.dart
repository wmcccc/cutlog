import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../logic/clip.dart';
import '../logic/export_name.dart';
import '../logic/timestamp.dart';
import '../media/exporter.dart';
import '../media/gallery_saver.dart';
import '../media/video_info.dart';
import 'capture_times.dart';
import 'font_controller.dart';
import 'import_controller.dart';
import 'sequence_controller.dart';
import 'thumbs_controller.dart';
import 'timeline_controller.dart';

enum ExportPhase { idle, exporting, saving }

/// 匯出和存相簿的狀態。
class ExportState {
  const ExportState({
    this.checked = false,
    this.phase = ExportPhase.idle,
    this.cancelling = false,
    this.message,
    this.problems = const [],
    this.unsaved = const [],
    this.retry,
  });

  /// 開 app 檢查做完了沒；沒做完不能匯出（清殘留會刪到正在寫的暫存檔）。
  final bool checked;
  final ExportPhase phase;

  /// 按了取消、還在等它停。
  final bool cancelling;

  /// 上一次的結果（成功、已取消）。
  final String? message;

  /// 上一次的完整錯誤和警告。
  final List<String> problems;

  /// 匯出好、還沒進相簿的影片。
  final List<String> unsaved;

  /// [unsaved] 裡剛剛存失敗的那一支。
  final String? retry;

  bool get busy => phase != ExportPhase.idle;
}

final exporterProvider = Provider<Exporter>(
  (ref) => Exporter(
    ref.watch(mediaRunnerProvider),
    // 匯出遇到不能畫的字型一定停下來（不會默默換成思源黑體）
    fontProblem: (font) =>
        ref.read(fontControllerProvider.notifier).problemFor(font),
  ),
);

final galleryWriterProvider = Provider<GalleryWriter>(
  (ref) => MediaStoreGalleryWriter(),
);

/// 清相簿半成品；回傳清掉幾個。
final galleryCleanerProvider = Provider<Future<int> Function()>(
  (ref) => MediaStoreGalleryWriter().removeLeftovers,
);

/// 檔名用的現在時間。
final exportClockProvider = Provider<DateTime Function()>(
  (ref) => DateTime.now,
);

/// 匯出時要不要暫停第二段縮圖。打包時加
/// `--dart-define=EXPORT_PAUSE_THUMBS=false` 可以量沒暫停要多久。
final pauseThumbsOnExportProvider = Provider<bool>(
  (ref) =>
      const bool.fromEnvironment('EXPORT_PAUSE_THUMBS', defaultValue: true),
);

/// 不是正在開相簿或匯入。
final _wholeTimelineProvider = Provider<bool>(
  (ref) => switch (ref.watch(importControllerProvider)) {
    ImportIdle() => true,
    // 選了一段（含打不開的）照樣可以匯出整條；只有開相簿、匯入中不行
    ImportFailed() || ImportLoaded() => true,
    ImportLoading(:final index) => index != null,
  },
);

/// 現在可以匯出的整條時間軸；沒有片段、匯入中時是 null。
final exportableClipsProvider = Provider<List<Clip>?>((ref) {
  if (!ref.watch(_wholeTimelineProvider)) return null;
  final timeline = ref.watch(timelineControllerProvider);
  if (!timeline.ready || timeline.clips.isEmpty) return null;
  return timeline.clips;
});

final exportControllerProvider =
    NotifierProvider<ExportController, ExportState>(ExportController.new);

/// 開 app 檢查、匯出、存相簿。同一時間只做一件。
class ExportController extends Notifier<ExportState> {
  bool _checkStarted = false;
  bool _cancelRequested = false;

  @override
  ExportState build() => const ExportState();

  /// 開 app 時做一次：清殘留、列出還沒進相簿的。一項失敗不擋其他項。
  Future<void> startupCheck() async {
    if (_checkStarted) return;
    _checkStarted = true;
    final notes = ref.read(startupNotesProvider.notifier);
    final appDirectory = ref.read(appDirectoryProvider);
    final cleanGallery = ref.read(galleryCleanerProvider);
    void note(String text) {
      if (ref.mounted) notes.add(text);
    }

    String? directory;
    String? base;
    try {
      base = await appDirectory();
      directory = _exportDirectory(base);
    } catch (e, stack) {
      note('找不到匯出資料夾\n$e\n$stack');
    }

    if (base != null) {
      try {
        final report = await Exporter.deleteLeftoverTextImages(base);
        if (report.failures.isNotEmpty) {
          note('清不掉上次的文字暫存圖片\n${report.failures.join('\n')}');
        }
      } catch (e, stack) {
        note('清上次的文字暫存圖片失敗\n$e\n$stack');
      }
    }

    if (directory != null) {
      try {
        await Directory(directory).create(recursive: true);
      } catch (e) {
        note('建不了匯出資料夾：$directory\n$e');
      }
      try {
        final report = await Exporter.deleteLeftoverTempFiles(
          Directory(directory),
        );
        if (report.failures.isNotEmpty) {
          note('清不掉上次的暫存檔\n${report.failures.join('\n')}');
        }
      } catch (e, stack) {
        note('清上次的暫存檔失敗\n$e\n$stack');
      }
    }

    try {
      await cleanGallery();
    } on GallerySaveException catch (e) {
      note(e.message);
    } catch (e, stack) {
      note('清除相簿半成品失敗\n$e\n$stack');
    }

    var unsaved = const <String>[];
    if (directory != null) {
      try {
        unsaved = await GallerySaver.listUnsaved(Directory(directory));
      } catch (e, stack) {
        note('查不了還沒存進相簿的影片\n$e\n$stack');
      }
    }

    if (!ref.mounted) return;
    _set(checked: true, unsaved: unsaved);
  }

  /// 匯出整條時間軸，成功就存進相簿。不能匯出時什麼都不做。
  Future<void> export() async {
    if (!state.checked || state.busy) return;
    final clips = ref.read(exportableClipsProvider);
    if (clips == null) return;

    _cancelRequested = false;
    state = ExportState(
      checked: true,
      phase: ExportPhase.exporting,
      unsaved: state.unsaved,
    );

    // 預覽和第二段縮圖都先停，不搶解碼器和 CPU
    unawaited(ref.read(sequenceControllerProvider.notifier).pause());
    final thumbs = ref.read(pauseThumbsOnExportProvider)
        ? ref.read(thumbsControllerProvider.notifier)
        : null;
    if (thumbs != null) unawaited(thumbs.pause());

    try {
      await _exportAndSave(clips);
    } finally {
      if (ref.mounted) {
        thumbs?.resume();
        _set(phase: ExportPhase.idle, cancelling: false);
      }
    }
  }

  Future<void> _exportAndSave(List<Clip> clips) async {
    final exporter = ref.read(exporterProvider);
    final now = ref.read(exportClockProvider);
    final String base;
    final ExportResult result;
    var failedStamps = const <String>[];
    try {
      base = await ref.read(appDirectoryProvider)();
      if (!ref.mounted) return;
      // 找資料夾的時候就按了取消
      if (_cancelRequested) {
        _set(message: '已取消匯出');
        return;
      }
      final fileName = exportFileName(
        now(),
        isTaken: (name) =>
            FileSystemEntity.typeSync('${_exportDirectory(base)}/$name') !=
            FileSystemEntityType.notFound,
      );
      // 時間戳：開著才要讀；等每支檔案的拍攝時間都讀完，不然會漏掉時間戳
      final timeline = ref.read(timelineControllerProvider);
      var stamps = const <TimestampCue>[];
      if (timeline.timestamp.enabled) {
        await ref.read(captureTimesProvider.notifier).settled();
        if (!ref.mounted) return;
        if (_cancelRequested) {
          _set(message: '已取消匯出');
          return;
        }
        final all = timestampCues(clips, ref.read(captureTimesProvider));
        stamps = mergeCues(all);
        failedStamps = [
          for (final cue in all)
            if (cue.status == StampStatus.error)
              '第 ${cue.clip + 1} 段（${clips[cue.clip].file}）：${cue.error}',
        ];
      }
      // 匯入的字型要先讀完，不然會把還在載入的字型當成不見而擋下
      await ref.read(fontControllerProvider.notifier).ensureLoaded();
      if (!ref.mounted) return;
      result = await exporter.export(
        clips,
        texts: timeline.texts,
        stamps: stamps,
        stampLook: timeline.timestamp.look,
        baseDirectory: base,
        fileName: fileName,
      );
    } on ExportCancelledException catch (e) {
      if (!ref.mounted) return;
      _set(message: '已取消匯出');
      if (e.hardwareFailure case final failure?) {
        _addProblem('取消之前，硬體編碼已經失敗：\n$failure');
      }
      return;
    } catch (e, stack) {
      if (!ref.mounted) return;
      // 自己丟的例外訊息已經完整；其他的附上 stack trace
      final complete =
          e is ExportException ||
          e is ClipException ||
          e is MediaProbeException;
      _addProblem('匯出失敗\n${complete ? '$e' : '$e\n$stack'}');
      return;
    }
    // 畫面關掉了：成品留著，下次開 app 會列出來
    if (!ref.mounted) return;

    if (result.hardwareFailure case final failure?) {
      _addProblem('硬體編碼失敗，已改用 x264 匯出。硬體失敗原因：\n$failure');
    }
    if (failedStamps.isNotEmpty) {
      _addProblem(
        '影片做好了，但有 ${failedStamps.length} 段讀不到拍攝時間，那幾段沒有時間戳'
        '（時間軸上時間戳軌的「!」也看得到）：\n${failedStamps.join('\n')}',
      );
    }
    if (result.textCleanupFailure case final failure?) {
      _addProblem('影片做好了，但文字暫存圖片沒刪乾淨（下次開 app 會再清）：\n$failure');
    }
    if (_cancelRequested) {
      await _discard(result.outputPath);
      return;
    }
    _set(phase: ExportPhase.saving, cancelling: false);
    await _save(base, result.outputPath);
  }

  /// 取消得太晚，影片已經做好：照使用者的意思刪掉，不存相簿。
  Future<void> _discard(String path) async {
    try {
      await File(path).delete();
    } on PathNotFoundException {
      // 本來就沒有了
    } catch (e, stack) {
      if (!ref.mounted) return;
      _addProblem('取消得太晚，影片已經做好，而且刪不掉：$path\n$e\n$stack');
      _set(unsaved: _with(path));
      return;
    }
    if (!ref.mounted) return;
    _set(message: '取消得太晚，影片已經做好了；已經刪掉，沒有存進相簿');
  }

  /// 取消目前的匯出。存相簿中不能取消。
  Future<void> cancel() async {
    if (state.phase != ExportPhase.exporting || state.cancelling) return;
    _cancelRequested = true;
    _set(cancelling: true);
    try {
      await ref.read(exporterProvider).cancel();
    } catch (e, stack) {
      if (!ref.mounted || state.phase != ExportPhase.exporting) {
        debugPrint('取消匯出失敗：$e\n$stack');
        return;
      }
      // 沒取消成功：匯出照常進行，可以再按一次
      _cancelRequested = false;
      _set(cancelling: false);
      _addProblem('取消失敗\n$e\n$stack');
    }
  }

  /// 把 [ExportState.unsaved] 裡的一支存進相簿。
  Future<void> saveUnsaved(String path) async {
    if (!state.checked || state.busy || !state.unsaved.contains(path)) return;
    state = ExportState(
      checked: true,
      phase: ExportPhase.saving,
      unsaved: state.unsaved,
    );
    try {
      final String base;
      try {
        base = await ref.read(appDirectoryProvider)();
      } catch (e, stack) {
        if (ref.mounted) _addProblem('找不到匯出資料夾\n$e\n$stack');
        return;
      }
      if (!ref.mounted) return;
      await _save(base, path);
    } finally {
      if (ref.mounted) _set(phase: ExportPhase.idle);
    }
  }

  Future<void> _save(String base, String path) async {
    final GallerySaveResult result;
    try {
      final saver = GallerySaver(
        ref.read(galleryWriterProvider),
        exportDirectory: _exportDirectory(base),
      );
      result = await saver.save(path);
    } catch (e, stack) {
      if (!ref.mounted) return;
      _addProblem(e is GallerySaveException ? e.message : '存進相簿失敗\n$e\n$stack');
      // 檔案還在才能再存一次
      final exists =
          FileSystemEntity.typeSync(path) != FileSystemEntityType.notFound;
      state = ExportState(
        checked: state.checked,
        phase: state.phase,
        problems: state.problems,
        unsaved: exists ? _with(path) : _without(path),
        retry: exists ? path : null,
      );
      return;
    }
    if (!ref.mounted) return;
    final name = path.substring(path.lastIndexOf('/') + 1);
    _set(
      message:
          '已存進相簿（Movies/${GallerySaver.album}/）\n檔名：$name'
          '${result.location == null ? '' : '\n位置：${result.location}'}',
      unsaved: _without(path),
    );
    if (result.deleteFailure case final failure?) _addProblem(failure);
  }

  static String _exportDirectory(String base) => '$base/cutlog';

  List<String> _with(String path) =>
      state.unsaved.contains(path) ? state.unsaved : [...state.unsaved, path];

  List<String> _without(String path) => [
    for (final p in state.unsaved)
      if (p != path) p,
  ];

  void _addProblem(String problem) =>
      _set(problems: [...state.problems, problem]);

  /// 只改有給的欄位。要清掉訊息時整個重建 [ExportState]。
  void _set({
    bool? checked,
    ExportPhase? phase,
    bool? cancelling,
    String? message,
    List<String>? problems,
    List<String>? unsaved,
  }) {
    state = ExportState(
      checked: checked ?? state.checked,
      phase: phase ?? state.phase,
      cancelling: cancelling ?? state.cancelling,
      message: message ?? state.message,
      problems: problems ?? state.problems,
      unsaved: unsaved ?? state.unsaved,
      retry: state.retry,
    );
  }
}
