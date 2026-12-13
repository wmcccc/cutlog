import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart' show Colors;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../logic/clip.dart';
import '../logic/trim.dart';
import '../media/app_directory.dart';
import '../media/cover_maker.dart';
import '../media/preview_player.dart';
import '../media/still_player.dart';
import 'gif_previews.dart';
import 'import_controller.dart';

/// 預覽用的大圖（照片、定格）：FFmpeg 轉出來，方向和匯出一致。
final previewImageMakerProvider = Provider<CoverMaker>(
  (ref) => CoverMaker(
    ref.read(mediaRunnerProvider),
    appSupportDirectory,
    folder: 'previews',
    scale: CoverMaker.previewScale,
    // GIF 的定格從預覽小檔讀：透明處跟匯出一樣是黑的
    inputFor: previewInputOf(ref),
  ),
);

/// 靜止段（黑、白、照片、定格）的預覽畫面；整條預覽和單段預覽都用它。
final stillPlayerFactoryProvider = Provider<PreviewPlayer Function(Clip clip)>(
  (ref) => (clip) {
    final duration = frameToDuration(clip.end);
    switch (clip.type) {
      case ClipType.black:
        return StillPlayer.solid(Colors.black, duration: duration);
      case ClipType.white:
        return StillPlayer.solid(Colors.white, duration: duration);
      case ClipType.photo:
      case ClipType.freeze:
        return StillPlayer.image(() async {
          final made = await ref.read(previewImageMakerProvider).make(clip);
          final (width, height) = await _imageSize(made.path);
          return StillImage(made.path, width, height);
        }, duration: duration);
      case ClipType.video:
        throw ArgumentError('影片不是靜止段：${clip.file}');
    }
  },
);

/// 讀圖檔的寬高；讀不懂就丟例外（不用預設值）。
Future<(int, int)> _imageSize(String path) async {
  final bytes = await File(path).readAsBytes();
  final codec = await ui.instantiateImageCodec(bytes);
  try {
    final frame = await codec.getNextFrame();
    final image = frame.image;
    final size = (image.width, image.height);
    image.dispose();
    return size;
  } finally {
    codec.dispose();
  }
}
