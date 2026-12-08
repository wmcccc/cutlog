import 'dart:async';

import 'package:app/media/media_runner.dart';

import '../media/fake_media_runner.dart';

/// ffprobe 開始後先停住，等測試放行才回傳。
class SlowProbeRunner implements MediaRunner {
  SlowProbeRunner(this.probed, this.release, {this.respond});

  final Completer<void> probed;
  final Completer<void> release;

  /// 放行後回傳什麼；沒給就是成功。
  final MediaResult Function(List<String> args)? respond;
  int calls = 0;

  @override
  FfmpegJob startFfmpeg(List<String> arguments) =>
      throw StateError('不該執行 FFmpeg');

  @override
  Future<MediaResult> runFfprobe(List<String> arguments) async {
    calls++;
    probed.complete();
    await release.future;
    return respond?.call(arguments) ?? okResult(arguments, probeJson());
  }
}
