import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../media/app_directory.dart';
import '../media/gif_preview_maker.dart';
import 'import_controller.dart';

/// 讀影像用的檔：GIF 讀預覽小檔（透明處是黑的），其他照原檔。
String Function(String file) previewInputOf(Ref ref) =>
    (file) => ref.read(gifPreviewsProvider)[file] ?? file;

final gifPreviewMakerProvider = Provider<GifPreviewMaker>(
  (ref) => GifPreviewMaker(ref.read(mediaRunnerProvider), appSupportDirectory),
);

/// GIF 原檔（相簿位置）→ 預覽小檔路徑。
///
/// 預覽要同步決定播哪個檔，所以放在記憶體裡：開 app 時從資料夾載入、匯入新的 GIF 時加進去。
/// 不在索引裡的片段照原檔播（一般影片都是這樣）；GIF 的小檔不見時播原檔會顯示播放器的完整錯誤。
final gifPreviewsProvider = NotifierProvider<GifPreviews, Map<String, String>>(
  GifPreviews.new,
);

class GifPreviews extends Notifier<Map<String, String>> {
  @override
  Map<String, String> build() => const {};

  void add(String source, String path) => state = {...state, source: path};

  /// 開 app／清空時：刪掉 [sources]（時間軸還在用的檔）以外的小檔，
  /// 再把還在用且小檔存在的載進索引。回傳刪不掉的原因（要顯示給使用者）。
  Future<List<String>> tidy(Set<String> sources) async {
    final maker = ref.read(gifPreviewMakerProvider);
    final failures = await maker.removeUnused(sources);
    final byName = {
      for (final path in await maker.list())
        path.substring(path.lastIndexOf('/') + 1): path,
    };
    if (!ref.mounted) return failures;
    state = {
      for (final source in sources)
        source: ?byName[GifPreviewMaker.nameFor(source)],
    };
    return failures;
  }
}
