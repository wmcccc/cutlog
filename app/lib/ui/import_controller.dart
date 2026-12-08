import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/app_database.dart';
import '../data/timeline_store.dart';
import '../logic/clip.dart';
import '../logic/timeline_json.dart';
import '../media/app_directory.dart';
import '../media/content_uri_runner.dart';
import '../media/ffmpeg_kit_runner.dart';
import '../media/media_runner.dart';
import '../media/video_info.dart';
import '../media/video_keeper.dart';
import '../media/video_picker.dart';

/// 匯入畫面的狀態。
sealed class ImportState {
  const ImportState();
}

/// 還沒選影片。
class ImportIdle extends ImportState {
  const ImportIdle();
}

/// 正在開相簿或讀影片資訊。
class ImportLoading extends ImportState {
  const ImportLoading();
}

/// 讀到了。
class ImportLoaded extends ImportState {
  const ImportLoaded({required this.path, required this.info, this.restored});

  final String path;
  final VideoInfo info;

  /// 開 app 時讀回來的剪點（已檢查過）；剛選的影片是 null。
  final Clip? restored;
}

/// 失敗；[message] 是完整錯誤。
class ImportFailed extends ImportState {
  const ImportFailed(this.message);

  final String message;
}

/// 實驗 R3：打包時加 `--dart-define=VIDEO_KEEP=cache`（方法 2）或
/// `uri`（方法 3）換方法。
const _videoKeep = String.fromEnvironment('VIDEO_KEEP', defaultValue: 'move');

/// 方法 3 要拿原檔位置，得用自己寫的選片。
final videoPickerProvider = Provider<VideoPicker>(
  (ref) => _videoKeep == 'uri'
      ? const ContentUriVideoPicker()
      : ImagePickerVideoPicker(),
);

/// 不管哪種方法都包這一層：資料庫裡可能留著別種打包版本存的相簿位置。
final mediaRunnerProvider = Provider<MediaRunner>(
  (ref) =>
      ContentUriMediaRunner(FfmpegKitRunner(), resolve: safParameterForRead),
);

/// 實驗 R4：打包時加 `--dart-define=APP_DIR=channel` 換方法 2。
final appDirectoryProvider = Provider<AppDirectory>(
  (ref) => appDirectoryFor(
    const String.fromEnvironment('APP_DIR', defaultValue: 'path_provider'),
  ),
);

final videoKeeperProvider = Provider<VideoKeeper>(
  (ref) => videoKeeperFor(_videoKeep, ref.watch(appDirectoryProvider)),
);

/// 手機上的正式資料庫（第一次用到時才打開）。
final timelineStoreProvider = Provider<TimelineStore>((ref) {
  final database = AppDatabase();
  ref.onDispose(database.close);
  return TimelineStore(database);
});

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

class ImportController extends Notifier<ImportState> {
  @override
  ImportState build() => const ImportIdle();

  /// 開相簿選影片，再用 ffprobe 讀資訊。
  ///
  /// 讀取中再叫一次會被忽略。每次 `await` 之後先看 `ref.mounted`：
  /// 畫面已經關掉就什麼都不做。
  Future<void> pick() async {
    if (state is ImportLoading) return;
    final before = state;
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

    // 確定能用才收進 app
    try {
      final kept = await ref.read(videoKeeperProvider).keep(path);
      if (!ref.mounted) return;
      state = ImportLoaded(path: kept, info: info);
    } on VideoKeepException catch (e) {
      if (!ref.mounted) return;
      state = ImportFailed(e.message);
    } catch (e, stack) {
      if (!ref.mounted) return;
      state = ImportFailed('收影片時發生非預期錯誤\n檔案：$path\n$e\n$stack');
    }
  }

  /// 開 app 時讀回上次的影片和剪點。已經有影片就不做。
  Future<void> restore() async {
    if (state is! ImportIdle) return;
    state = const ImportLoading();
    const overwrite = '重新選影片的話，會覆蓋掉這筆舊資料。';
    void fail(String what) {
      state = ImportFailed('讀不回上次的剪點。$overwrite\n$what');
    }

    final List<Clip>? clips;
    try {
      clips = await ref.read(timelineStoreProvider).load();
    } on TimelineFormatException catch (e) {
      if (!ref.mounted) return;
      fail('存的內容讀不懂：$e');
      return;
    } catch (e, stack) {
      if (!ref.mounted) return;
      fail('資料庫讀取失敗：$e\n$stack');
      return;
    }
    if (!ref.mounted) return;

    await _listLeftovers(clips);
    if (!ref.mounted) return;

    if (clips == null || clips.isEmpty) {
      state = const ImportIdle();
      return;
    }
    if (clips.length > 1) {
      fail('目前只支援 1 段，資料庫有 ${clips.length} 段');
      return;
    }
    final clip = clips.single;
    if (clip.file.trim().isEmpty) {
      fail('影片檔案路徑是空的');
      return;
    }

    try {
      final info = await readVideoInfo(
        ref.read(mediaRunnerProvider),
        clip.file,
      );
      if (!ref.mounted) return;
      validateClip(clip, videoLength: info.lengthInFrames);
      state = ImportLoaded(path: clip.file, info: info, restored: clip);
    } on MediaProbeException catch (e) {
      if (!ref.mounted) return;
      fail('打不開上次的影片（可能已經被清掉或刪除）：\n$e');
    } on ClipException catch (e) {
      if (!ref.mounted) return;
      fail('存的剪點不合理：$e\n檔案：${clip.file}');
    } catch (e, stack) {
      if (!ref.mounted) return;
      fail('讀影片時發生非預期錯誤\n檔案：${clip.file}\n$e\n$stack');
    }
  }

  /// 只列出來，不刪。列不出來不影響讀回剪點。
  Future<void> _listLeftovers(List<Clip>? clips) async {
    final notes = ref.read(startupNotesProvider.notifier);
    try {
      // 資料庫可能有好幾段（手改的）：每一段用到的都不算殘留
      final used = {for (final clip in clips ?? const <Clip>[]) clip.file};
      final found = await ref
          .read(videoKeeperProvider)
          .leftovers(used.firstOrNull);
      if (!ref.mounted) return;
      final unused = found.where((f) => !used.contains(f)).toList();
      if (unused.isEmpty) return;
      notes.add('app 裡有沒用到的影片（沒有刪除）：\n${unused.join('\n')}');
    } catch (e, stack) {
      if (!ref.mounted) return;
      notes.add('檢查沒用到的影片失敗：$e\n$stack');
    }
  }
}
