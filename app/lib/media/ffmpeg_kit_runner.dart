import 'dart:async';

import 'package:ffmpeg_kit_flutter_new_min_gpl/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/ffmpeg_kit_config.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/ffmpeg_session.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/ffprobe_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/return_code.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/session.dart';

import 'content_videos.dart';
import 'media_runner.dart';
import 'probe_output.dart';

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

  /// ffprobe 的結果從執行紀錄挑出「結果那一級」（[ffprobeOutputLevel]）。
  ///
  /// 不用 `-o` 寫檔：套件的 ffprobe 每次執行前沒把 `-o` 的檔名歸零，檔名存在
  /// 「每條執行緒各一份」的變數裡，套件用 10 條執行緒輪流跑，第 11 個工作起重用到
  /// 跑過 `-o` 的執行緒就失敗（`was already specified`，2026-12-19 查出）。
  /// 也不能整份紀錄直接當結果：紀錄的詳細程度是整個 app 共用的，別的 FFmpeg 指令
  /// 一開始跑就把它重設回「一般資訊」，跑到一半的 ffprobe 會多印 `Input #0, …`
  /// 說明混進 JSON（2026-12-18）。結果和說明是不同等級，挑等級兩個問題都避開。
  @override
  Future<MediaResult> runFfprobe(List<String> arguments) async {
    final session = await FFprobeKit.executeWithArguments(arguments);
    final result = await _toResult(arguments, session);
    if (!result.success) return result;
    final logs = await session.getAllLogs(_logWaitMs);
    final text = ffprobeOutputFromLogs([
      for (final log in logs)
        (level: log.getLevel(), message: log.getMessage()),
    ]);
    if (text.isEmpty) {
      return MediaResult(
        arguments: arguments,
        returnCode: result.returnCode,
        success: false,
        output: 'ffprobe 回報成功，但紀錄裡沒有結果那一級的內容：\n${result.output}',
      );
    }
    return MediaResult(
      arguments: arguments,
      returnCode: result.returnCode,
      success: true,
      output: text,
    );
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
