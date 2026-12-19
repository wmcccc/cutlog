import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/app_database.dart';
import '../data/font_store.dart';
import '../data/template_store.dart';
import '../data/timeline_store.dart';
import '../logic/clip.dart';
import '../logic/video_source.dart';
import '../logic/trim.dart';
import '../media/app_directory.dart';
import '../media/content_uri_runner.dart';
import '../media/content_videos.dart';
import '../media/ffmpeg_kit_runner.dart';
import '../media/gif_preview_maker.dart';
import '../media/media_runner.dart';
import '../media/photo_size.dart';
import '../media/video_info.dart';
import '../media/video_keeper.dart';
import '../media/video_picker.dart';
import 'export_controller.dart';
import 'gif_previews.dart';
import 'timeline_controller.dart';

/// 匯入畫面的狀態。
sealed class ImportState {
  const ImportState();
}

/// 還沒選影片。
class ImportIdle extends ImportState {
  const ImportIdle();
}

/// 正在開相簿，或讀某一段的影片資訊（[index] 是時間軸上第幾段，從 0 開始；開相簿時是 null）。
class ImportLoading extends ImportState {
  const ImportLoading({this.index});

  final int? index;
}

/// 打開了時間軸上的一段：預覽、縮圖、剪點、匯出都對著它。
class ImportLoaded extends ImportState {
  const ImportLoaded({
    required this.path,
    required this.info,
    required this.clip,
    required this.index,
    this.fresh = false,
  });

  final String path;

  /// 剛從相簿匯入而選取的（紅線要對準它的開頭）；點選的不是。
  final bool fresh;

  /// 黑白、照片沒有影片資訊（null）；定格是來源影片的資訊。
  final VideoInfo? info;

  /// 打開時時間軸上這一段的剪點（已檢查過）。
  final Clip clip;

  /// 這一段是時間軸上第幾段（從 0 開始）。
  final int index;
}

/// 失敗；[message] 是完整錯誤。[index] 是打開失敗的那一段（匯入失敗時是 null）。
class ImportFailed extends ImportState {
  const ImportFailed(this.message, {this.index});

  final String message;
  final int? index;
}

/// 相簿位置要做的事：選片、讀取權限、讀大小。
final contentVideosProvider = Provider<ContentVideos>(
  (ref) => const ContentVideos(),
);

final videoPickerProvider = Provider<VideoPicker>(
  (ref) => ContentUriVideoPicker(ref.watch(contentVideosProvider)),
);

/// 相簿位置要先換成 FFmpeg 看得懂的代號，檔案路徑原樣執行。
final mediaRunnerProvider = Provider<MediaRunner>(
  (ref) =>
      ContentUriMediaRunner(FfmpegKitRunner(), resolve: safParameterForRead),
);

final appDirectoryProvider = Provider<AppDirectory>(
  (ref) => appSupportDirectory,
);

/// app 裡的錄影（匯入的不複製進來）。
final videoKeeperProvider = Provider<VideoKeeper>(
  (ref) => MoveVideoKeeper(ref.watch(appDirectoryProvider)),
);

/// 手機上的正式資料庫（第一次用到時才打開）。
final appDatabaseProvider = Provider<AppDatabase>((ref) {
  final database = AppDatabase();
  ref.onDispose(database.close);
  return database;
});

final timelineStoreProvider = Provider<TimelineStore>(
  (ref) => TimelineStore(ref.watch(appDatabaseProvider)),
);

/// 文字模板的存檔（跟時間軸同一個資料庫、不同列）。
final templateStoreProvider = Provider<TemplateStore>(
  (ref) => TemplateStore(ref.watch(appDatabaseProvider)),
);

/// 匯入字型的清單存檔（同一個資料庫的第 7 列）。
final fontStoreProvider = Provider<FontStore>(
  (ref) => FontStore(ref.watch(appDatabaseProvider)),
);

/// 開 app 時發現、要讓使用者知道的事。
final startupNotesProvider = NotifierProvider<StartupNotes, List<String>>(
  StartupNotes.new,
);

class StartupNotes extends Notifier<List<String>> {
  @override
  List<String> build() => const [];

  void add(String note) => state = [...state, note];
}

final importControllerProvider =
    NotifierProvider<ImportController, ImportState>(ImportController.new);

/// 管「現在打開的是時間軸上的哪一段」，以及從相簿匯入。
/// 預覽、縮圖、剪點、匯出都跟著 [ImportLoaded] 走。
class ImportController extends Notifier<ImportState> {
  /// 每次要打開一段加 1；比較晚回來的舊結果不能蓋掉新的。
  int _openToken = 0;

  /// 正在開相簿或匯入。
  bool _picking = false;

  @override
  ImportState build() {
    // 時間軸被清空、或讀不懂了：打開的那一段已經不算數
    ref.listen<TimelineState>(timelineControllerProvider, (previous, next) {
      final shown = state;
      final index = switch (shown) {
        ImportLoaded(:final index) => index,
        ImportLoading(:final index) => index,
        ImportFailed(:final index) => index,
        ImportIdle() => null,
      };
      if (index == null) return;
      if (next.error != null || index >= next.clips.length) reset();
    });
    return const ImportIdle();
  }

  /// 關掉目前打開的那一段（例：時間軸被清空）。
  void reset() {
    _openToken++;
    state = const ImportIdle();
  }

  /// 打開的那一段改了速度或音量：還是同一段，只換剪點資料（不重新讀影片）。
  void refreshClip(Clip clip) {
    final shown = state;
    if (shown is! ImportLoaded) return;
    state = ImportLoaded(
      path: shown.path,
      info: shown.info,
      clip: clip,
      index: shown.index,
    );
  }

  bool get _exporting => ref.read(exportControllerProvider).busy;

  /// 打開時間軸上第 [index] 段（從 0 開始）：讀影片資訊、檢查剪點。
  /// 匯出中、匯入中、時間軸還沒整理好時忽略；點正在開（或已打開）的同一段也忽略。
  Future<void> open(int index) async {
    if (_picking || _exporting) return;
    final timeline = ref.read(timelineControllerProvider);
    if (!timeline.ready) return;
    final shown = state;
    // 再點已選的同一段 = 取消選取
    if ((shown is ImportLoaded && shown.index == index) ||
        (shown is ImportFailed && shown.index == index)) {
      reset();
      return;
    }
    if (shown is ImportLoading && shown.index == index) return;

    void fail(String message) {
      state = ImportFailed(message, index: index);
    }

    if (index < 0 || index >= timeline.clips.length) {
      fail('時間軸沒有第 ${index + 1} 段（共 ${timeline.clips.length} 段）');
      return;
    }
    final clip = timeline.clips[index];
    final token = ++_openToken;
    state = ImportLoading(index: index);

    if (clip.isSolid || clip.type == ClipType.photo) {
      // 沒有影片可讀；照片讀不到時，預覽打開會顯示完整錯誤
      try {
        validateClip(clip, videoLength: 0);
      } on ClipException catch (e) {
        fail('第 ${index + 1} 段存的資料不合理：$e');
        return;
      }
      state = ImportLoaded(
        path: clip.file,
        info: null,
        clip: clip,
        index: index,
      );
      return;
    }
    if (clip.file.trim().isEmpty) {
      fail('第 ${index + 1} 段的影片檔案路徑是空的');
      return;
    }
    try {
      final info = await readVideoInfo(
        ref.read(mediaRunnerProvider),
        clip.file,
      );
      if (!ref.mounted || token != _openToken) return;
      validateClip(clip, videoLength: info.lengthInFrames);
      state = ImportLoaded(
        path: clip.file,
        info: info,
        clip: clip,
        index: index,
      );
    } on MediaProbeException catch (e) {
      if (!ref.mounted || token != _openToken) return;
      fail('打不開第 ${index + 1} 段的影片（可能已經被清掉或刪除）：\n${e.message}');
    } on ClipException catch (e) {
      if (!ref.mounted || token != _openToken) return;
      fail('第 ${index + 1} 段存的剪點不合理：$e\n檔案：${clip.file}');
    } catch (e, stack) {
      if (!ref.mounted || token != _openToken) return;
      fail('讀影片時發生非預期錯誤\n檔案：${clip.file}\n$e\n$stack');
    }
  }

  /// 開相簿選影片，讀資訊、保留讀取權限、加到時間軸最後面，再打開它。
  ///
  /// 匯入中、匯出中、時間軸還沒整理好時再叫會被忽略。每次 `await` 之後先看 `ref.mounted`：
  /// 畫面已經關掉就什麼都不做。
  Future<void> pick() async {
    if (_picking || _exporting) return;
    if (!ref.read(timelineControllerProvider).ready) return;
    _picking = true;
    try {
      await _pick();
    } finally {
      _picking = false;
    }
  }

  Future<void> _pick() async {
    final before = state;
    final token = ++_openToken; // 正在讀的舊的那段不用再打開了
    state = const ImportLoading();

    final String? path;
    try {
      path = await ref.read(videoPickerProvider).pickVideo();
    } on PlatformException catch (e) {
      if (!ref.mounted) return;
      state = ImportFailed('開相簿失敗：$e');
      return;
    } catch (e, stack) {
      if (!ref.mounted) return;
      state = ImportFailed('開相簿失敗：$e\n$stack');
      return;
    }
    if (!ref.mounted) return;

    if (path == null) {
      state = before; // 按取消：回到選之前的樣子
      return;
    }
    if (path.trim().isEmpty) {
      state = ImportFailed('相簿回傳的路徑是空白：「$path」');
      return;
    }

    // 照片和影片在同一個挑選畫面；先問系統是哪一種（測試用的檔案路徑當影片）
    final String? mime;
    try {
      mime = isContentUri(path)
          ? await ref.read(contentVideosProvider).mimeType(path)
          : 'video/mp4';
    } catch (e, stack) {
      if (!ref.mounted) return;
      state = ImportFailed('問系統這個檔案是照片還是影片時失敗\n檔案：$path\n$e\n$stack');
      return;
    }
    if (!ref.mounted) return;
    // GIF 當影片匯入（會動、可以分割刪除改速度）；其他圖片是照片
    final isGif = mime == 'image/gif';
    if (!isGif && mime != null && mime.startsWith('image/')) {
      await _pickPhoto(path, token);
      return;
    }
    if (!isGif && (mime == null || !mime.startsWith('video/'))) {
      state = ImportFailed(
        '系統分不出選到的是照片還是影片，沒有加入\n'
        '檔案：$path\n系統回報的類型：${mime == null || mime.isEmpty ? '（沒有）' : mime}',
      );
      return;
    }

    final VideoInfo info;
    try {
      info = await readVideoInfo(ref.read(mediaRunnerProvider), path);
      if (!ref.mounted) return;
      if (info.lengthInFrames < 1) {
        state = ImportFailed(
          '影片太短，無法剪（長度 ${info.videoSeconds} 秒，不到 1/60 秒）\n檔案：$path',
        );
        return;
      }
    } on MediaProbeException catch (e) {
      if (!ref.mounted) return;
      state = ImportFailed(e.message);
      return;
    } catch (e, stack) {
      if (!ref.mounted) return;
      state = ImportFailed('讀影片資訊時發生非預期錯誤\n檔案：$path\n$e\n$stack');
      return;
    }

    // GIF 先轉預覽小檔（預覽播它，匯出讀原檔）；轉不出來就整個不加入
    String? gifPreview;
    if (isGif) {
      try {
        gifPreview = await ref.read(gifPreviewMakerProvider).make(path, info);
      } on GifPreviewException catch (e) {
        if (!ref.mounted) return;
        state = ImportFailed(e.message);
        return;
      } catch (e, stack) {
        if (!ref.mounted) return;
        state = ImportFailed('做 GIF 預覽小檔時發生非預期錯誤\n檔案：$path\n$e\n$stack');
        return;
      }
      if (!ref.mounted) return;
    }

    // 確定能用才保留讀取權限，重開 app 後還讀得到
    final content = ref.read(contentVideosProvider);
    try {
      await content.take(path);
    } catch (e, stack) {
      if (!ref.mounted) return;
      state = ImportFailed('拿不到這支影片的長期讀取權限\n檔案：$path\n$e\n$stack');
      return;
    }
    if (!ref.mounted) return;

    // 加到時間軸最後面；加不進去就把剛拿的權限放掉
    final Clip clip;
    final int index;
    try {
      // 先記進索引：時間軸一變預覽就會建播放器，那時要找得到小檔
      if (gifPreview != null) {
        ref.read(gifPreviewsProvider.notifier).add(path, gifPreview);
      }
      clip = fullClip(path, videoLength: info.lengthInFrames);
      final clips = await ref
          .read(timelineControllerProvider.notifier)
          .append(clip);
      index = clips.length - 1;
    } catch (e, stack) {
      if (!ref.mounted) return;
      String? problem;
      // 同一支影片的別段還在用、或復原可能用到，權限不能放
      final used =
          ref
              .read(timelineControllerProvider)
              .clips
              .any((c) => c.file == path) ||
          ref
              .read(timelineControllerProvider.notifier)
              .filesInHistory
              .contains(path);
      if (!used) {
        try {
          await content.release(path);
        } catch (e2, stack2) {
          problem = '放掉剛拿的讀取權限也失敗：$path\n$e2\n$stack2';
        }
        if (!ref.mounted) return;
      }
      state = ImportFailed(
        '匯入的影片加不進時間軸：\n$e\n$stack'
        '${problem == null ? '' : '\n$problem'}',
      );
      return;
    }
    if (!ref.mounted || token != _openToken) return;
    state = ImportLoaded(
      path: path,
      info: info,
      clip: clip,
      index: index,
      fresh: true,
    );
  }

  /// 選到的是照片：讀得到才保留權限、加到時間軸最後面（預設 3 秒），再打開它。
  Future<void> _pickPhoto(String path, int token) async {
    try {
      await readPhotoSize(ref.read(mediaRunnerProvider), path);
    } on PhotoReadException catch (e) {
      if (!ref.mounted) return;
      state = ImportFailed(e.message);
      return;
    } catch (e, stack) {
      if (!ref.mounted) return;
      state = ImportFailed('讀照片時發生非預期錯誤\n檔案：$path\n$e\n$stack');
      return;
    }
    if (!ref.mounted) return;

    final content = ref.read(contentVideosProvider);
    try {
      await content.take(path);
    } catch (e, stack) {
      if (!ref.mounted) return;
      state = ImportFailed('拿不到這張照片的長期讀取權限\n檔案：$path\n$e\n$stack');
      return;
    }
    if (!ref.mounted) return;

    final clip = Clip.photo(path, frames: defaultStillFrames);
    final int index;
    try {
      final clips = await ref
          .read(timelineControllerProvider.notifier)
          .append(clip);
      index = clips.length - 1;
    } catch (e, stack) {
      if (!ref.mounted) return;
      String? problem;
      final used = ref
          .read(timelineControllerProvider)
          .clips
          .any((c) => c.file == path);
      if (!used) {
        try {
          await content.release(path);
        } catch (e2, stack2) {
          problem = '放掉剛拿的讀取權限也失敗：$path\n$e2\n$stack2';
        }
        if (!ref.mounted) return;
      }
      state = ImportFailed(
        '匯入的照片加不進時間軸：\n$e\n$stack'
        '${problem == null ? '' : '\n$problem'}',
      );
      return;
    }
    if (!ref.mounted || token != _openToken) return;
    state = ImportLoaded(
      path: path,
      info: null,
      clip: clip,
      index: index,
      fresh: true,
    );
  }
}
