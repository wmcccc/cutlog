import 'package:app/media/gif_preview_maker.dart';
import 'package:app/media/video_info.dart';

/// 假的 GIF 預覽小檔製作器：記下被叫了什麼，不碰 FFmpeg 和檔案。
class FakeGifPreviewMaker implements GifPreviewMaker {
  /// 做過的 GIF（照順序）。
  final made = <String>[];

  /// 不是 null 就在做的時候丟出去。
  Object? makeError;

  /// [list] 回傳的已經做好的小檔（完整路徑）。
  List<String> existing = [];

  /// [removeUnused] 最後一次被問「要留的」。
  Set<String>? keepAsked;
  List<String> removeFailures = [];
  Object? removeError;

  /// 這個 GIF 做好後的路徑（假的）。
  static String pathOf(String source) =>
      '/gif_previews/${GifPreviewMaker.nameFor(source)}';

  @override
  Future<String> make(String source, VideoInfo info) async {
    made.add(source);
    if (makeError case final e?) throw e;
    return pathOf(source);
  }

  @override
  Future<List<String>> list() async => existing;

  @override
  Future<List<String>> removeUnused(Iterable<String> sources) async {
    keepAsked = sources.toSet();
    if (removeError case final e?) throw e;
    return removeFailures;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
