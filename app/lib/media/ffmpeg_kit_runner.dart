import 'dart:async';

import 'package:ffmpeg_kit_flutter_new_min_gpl/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/ffmpeg_kit_config.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/ffmpeg_session.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/ffprobe_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/return_code.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/session.dart';

import 'content_videos.dart';
import 'media_runner.dart';

/// 把相簿位置換成 FFmpeg 看得懂的 `saf:` 代號（代號只用一次）。
Future<String> safParameterForRead(String uri) async {
  // 套件失敗時只回一句話、沒有原因，所以先自己打開一次拿完整錯誤
  await const ContentVideos().stat(uri);
  final parameter = await FFmpegKitConfig.getSafParameterForRead(uri);
  if (parameter == null || parameter.isEmpty) {
    throw StateError('套件沒有給相簿位置的代號：「$parameter」');
  }
  return parameter;
}

/// 真的呼叫 FFmpeg／ffprobe（ffmpeg_kit_flutter_new_min_gpl 3.0.0）。只能在手機上跑。
class FfmpegKitRunner implements MediaRunner {
  /// 非同步執行時，紀錄可能比「結束」晚送到；讀紀錄時最多等這麼久（毫秒）。
  static const _logWaitMs = 5000;

  // 任何指令都不要帶 `-y`：FFmpeg 在 app 裡執行，`-y`／`-n` 留在全域變數不歸零，
  // 之後匯出的 `-n` 會失敗（both -y and -n supplied）。要覆蓋就自己先刪檔。
  @override
  FfmpegJob startFfmpeg(List<String> arguments) {
    final args = List<String>.of(arguments);
    final finished = Completer<FFmpegSession>();
    final started = FFmpegKit.executeWithArgumentsAsync(args, (session) {
      if (!finished.isCompleted) finished.complete(session);
    });

    Future<MediaResult> waitResult() async {
      await started; // 啟動失敗時，例外從這裡往上丟
      return _toResult(args, await finished.future);
    }

    return FfmpegJob(
      result: waitResult(),
      cancel: () async {
        final id = (await started).getSessionId();
        if (id != null) await FFmpegKit.cancel(id);
      },
    );
  }

  @override
  Future<MediaResult> runFfprobe(List<String> arguments) async {
    final args = List<String>.of(arguments);
    final session = await FFprobeKit.executeWithArguments(args);
    return _toResult(args, session);
  }

  static Future<MediaResult> _toResult(
    List<String> args,
    Session session,
  ) async {
    final code = await session.getReturnCode();
    final logs = await session.getAllLogsAsString(_logWaitMs) ?? '';
    // 套件本身出例外（不是 FFmpeg 回報失敗）時，回傳碼是 null，原因在 stack trace
    final stack = code == null ? await session.getFailStackTrace() : null;
    return MediaResult(
      arguments: args,
      returnCode: code?.getValue(),
      success: ReturnCode.isSuccess(code),
      cancelled: ReturnCode.isCancel(code),
      output: stack == null ? logs : '$logs\n套件錯誤：\n$stack',
    );
  }
}
