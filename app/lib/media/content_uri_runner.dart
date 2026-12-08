import 'dart:async';

import '../logic/video_source.dart';
import 'media_runner.dart';

/// FFmpeg 看不懂相簿位置（content URI）：執行前換成它看得懂的代號。
///
/// 一般路徑原封不動。結果裡的參數保留原本的位置，錯誤訊息才看得懂。
class ContentUriMediaRunner implements MediaRunner {
  ContentUriMediaRunner(this.inner, {required this.resolve});

  final MediaRunner inner;

  /// 把一個相簿位置換成代號；代號只用一次。
  final Future<String> Function(String uri) resolve;

  @override
  FfmpegJob startFfmpeg(List<String> arguments) {
    final original = List<String>.of(arguments);
    if (!original.any(isContentUri)) return inner.startFfmpeg(original);

    final cancelled = Completer<void>();
    FfmpegJob? job;

    Future<MediaResult> run() async {
      final List<String> translated;
      try {
        // 換代號可能很久（例如影片在雲端）：按取消就不等了
        final first = await Future.any<List<String>?>([
          _translate(original),
          cancelled.future.then((_) => null),
        ]);
        if (first == null || cancelled.isCompleted) return _cancel(original);
        translated = first;
      } catch (e, stack) {
        if (cancelled.isCompleted) return _cancel(original);
        return _unreadable(original, e, stack);
      }
      final started = job = inner.startFfmpeg(translated);
      return _withArguments(await started.result, original);
    }

    return FfmpegJob(
      result: run(),
      cancel: () async {
        if (!cancelled.isCompleted) cancelled.complete();
        await job?.cancel();
      },
    );
  }

  @override
  Future<MediaResult> runFfprobe(List<String> arguments) async {
    final original = List<String>.of(arguments);
    if (!original.any(isContentUri)) return inner.runFfprobe(original);
    final List<String> translated;
    try {
      translated = await _translate(original);
    } catch (e, stack) {
      return _unreadable(original, e, stack);
    }
    return _withArguments(await inner.runFfprobe(translated), original);
  }

  Future<List<String>> _translate(List<String> arguments) async => [
    for (final argument in arguments)
      isContentUri(argument) ? await _resolveOne(argument) : argument,
  ];

  Future<String> _resolveOne(String uri) async {
    try {
      return await resolve(uri);
    } catch (e) {
      throw StateError('打不開相簿裡的影片（可能權限沒了或原片已刪除）\n$uri\n$e');
    }
  }

  static MediaResult _withArguments(MediaResult r, List<String> arguments) =>
      MediaResult(
        arguments: arguments,
        returnCode: r.returnCode,
        success: r.success,
        cancelled: r.cancelled,
        output: r.output,
      );

  static MediaResult _cancel(List<String> arguments) => MediaResult(
    arguments: arguments,
    returnCode: null,
    success: false,
    cancelled: true,
    output: '開始前就取消了',
  );

  static MediaResult _unreadable(
    List<String> arguments,
    Object e,
    StackTrace stack,
  ) => MediaResult(
    arguments: arguments,
    returnCode: null,
    success: false,
    output: '$e\n$stack',
  );
}
