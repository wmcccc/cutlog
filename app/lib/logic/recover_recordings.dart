/// 找回「已經搬進 app、還沒存進時間軸就被強制關掉」的錄影
/// （使用者決定，`docs/product-decisions.md` 第 35 題）。
library;

import 'clip.dart';
import 'recorded_clip.dart';

/// 錄好的影片在 `videos/` 裡的檔名開頭（匯入的是 `video_`）。
const recordingPrefix = 'rec_';

/// `rec_<錄影微秒>.mp4` 或同一微秒的 `rec_<錄影微秒>_<編號>.mp4`。
final _recordingName = RegExp(r'^rec_(\d+)(?:_(\d+))?\.mp4$');

/// 一支沒存進時間軸的錄影，讀過之後的結果。
class OrphanRecording {
  /// 讀得到：[lengthInFrames] 是影像實際長度（1 格 = 1/60 秒）。
  const OrphanRecording.readable(this.file, {required int this.lengthInFrames})
    : error = null;

  /// 讀不到：[error] 是完整錯誤訊息。
  const OrphanRecording.unreadable(this.file, {required String this.error})
    : lengthInFrames = null;

  final String file;
  final int? lengthInFrames;
  final String? error;
}

/// [clips] 照錄影先後、要加到時間軸最後面；[problems] 是沒加回去的（檔案都沒刪）。
class RecoveryPlan {
  const RecoveryPlan({required this.clips, required this.problems});

  final List<Clip> clips;
  final List<String> problems;
}

/// 決定哪些要加回時間軸：檔名看得出錄影時間、讀得到、至少 10 格。
/// 不丟例外，有問題的都放進 [RecoveryPlan.problems]。
RecoveryPlan planRecovery(List<OrphanRecording> found) {
  final good = <({Clip clip, int time, int number})>[];
  final problems = <({String file, String text})>[];
  final seen = <String>{};

  for (final item in found) {
    if (!seen.add(item.file)) continue;

    void problem(String reason) => problems.add((
      file: item.file,
      text: '上次錄的影片沒加回時間軸（檔案沒刪）：${item.file}\n原因：$reason',
    ));

    final name = item.file.substring(item.file.lastIndexOf('/') + 1);
    final match = _recordingName.firstMatch(name);
    final time = match == null ? null : int.tryParse(match.group(1)!);
    final number = match?.group(2) == null ? 1 : int.tryParse(match!.group(2)!);
    if (time == null || number == null) {
      problem('檔名看不出錄影時間，不知道該排在哪裡（應該像 rec_1765260000123456.mp4）');
      continue;
    }

    final length = item.lengthInFrames;
    if (length == null) {
      problem('讀不了這支影片\n${item.error}');
      continue;
    }

    final Clip? clip;
    try {
      clip = recordedClip(item.file, lengthInFrames: length);
    } on ClipException catch (e) {
      problem('$e');
      continue;
    }
    if (clip == null) {
      problem('太短：只有 $length 格，少於 $minRecordedFrames 格');
      continue;
    }
    good.add((clip: clip, time: time, number: number));
  }

  good.sort((a, b) {
    final byTime = a.time.compareTo(b.time);
    return byTime != 0 ? byTime : a.number.compareTo(b.number);
  });
  problems.sort((a, b) => a.file.compareTo(b.file));
  return RecoveryPlan(
    clips: [for (final g in good) g.clip],
    problems: [for (final p in problems) p.text],
  );
}
