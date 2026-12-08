import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../media/ffmpeg_kit_runner.dart';
import '../media/media_runner.dart';
import '../media/video_info.dart';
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
  const ImportLoaded({required this.path, required this.info});

  final String path;
  final VideoInfo info;
}

/// 失敗；[message] 是完整錯誤。
class ImportFailed extends ImportState {
  const ImportFailed(this.message);

  final String message;
}

final videoPickerProvider = Provider<VideoPicker>(
  (ref) => ImagePickerVideoPicker(),
);

final mediaRunnerProvider = Provider<MediaRunner>((ref) => FfmpegKitRunner());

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

    try {
      final info = await readVideoInfo(ref.read(mediaRunnerProvider), path);
      if (!ref.mounted) return;
      state = ImportLoaded(path: path, info: info);
    } on MediaProbeException catch (e) {
      if (!ref.mounted) return;
      state = ImportFailed(e.message);
    } catch (e, stack) {
      if (!ref.mounted) return;
      state = ImportFailed('讀影片資訊時發生非預期錯誤\n檔案：$path\n$e\n$stack');
    }
  }
}
