/// 匯出時文字出現在第幾格（`docs/archive/04-text.md` 小項 3）。
///
/// 時間軸一格 1/60 秒，匯出 30fps。換算跟片段接縫用同一套累計規則
/// （[exportFrameCounts]）：整條的第 f 格 → 輸出第 `(f+1)~/2` 格（往後進位），
/// 再限制在它所在那段的輸出範圍內，這樣段被補成 1 格、整條往後挪時，
/// 對齊接縫的文字仍跟那段第一格同一格出現。
library;

import 'clip.dart';
import 'export_command.dart';
import 'sequence.dart';
import 'text_item.dart';
import 'timeline_data.dart';
import 'timestamp.dart';

/// 一次匯出最多幾句文字。每句是 FFmpeg 的一個輸入，手機實測（POCO F7 Pro）
/// 加了 `-threads 1` 後 340 句還成功、400 句整個 app 閃退（執行緒約 9 條／句，
/// 超過系統上限）；300 是打過折的安全值，見 docs/verified.md。
const maxExportTexts = 300;

/// 一句文字在匯出影片裡的 [start, end) 輸出格；結束那格不顯示。
class ExportTextCue {
  const ExportTextCue({
    required this.index,
    required this.start,
    required this.end,
  });

  /// 這句是 `texts` 的第幾個。
  final int index;
  final int start;
  final int end;
}

/// 要疊進匯出影片的文字，照疊放順序（軌道小的先畫，下面那條軌蓋在上面，
/// 同一軌照清單順序，跟預覽的 `textsShownAt` 一樣）。
///
/// 整句在片尾之後、或換成輸出格後不到 1 格的文字不放進去；跨過片尾的切到片尾。
/// 文字指到不存在的段時丟 [TextException]（存檔被改壞）。
List<ExportTextCue> exportTextCues(List<Clip> clips, List<TextItem> texts) {
  final data = TimelineData(clips: clips, texts: texts);
  final seq = Sequence(clips);
  final toOutput = _outputFrames(clips);

  final cues = <ExportTextCue>[];
  for (var i = 0; i < texts.length; i++) {
    final text = texts[i];
    if (text.clip < 0 || text.clip >= clips.length) {
      throw TextException(
        '第 ${i + 1} 句文字「${text.text}」指到第 ${text.clip + 1} 段，'
        '但時間軸只有 ${clips.length} 段',
      );
    }
    final span = data.spanOf(text);
    if (span.start >= seq.totalFrames) continue;
    final start = toOutput(span.start);
    final end = toOutput(span.end);
    if (end <= start) continue;
    cues.add(ExportTextCue(index: i, start: start, end: end));
  }
  cues.sort((a, b) {
    final byTrack = texts[a.index].track.compareTo(texts[b.index].track);
    return byTrack != 0 ? byTrack : a.index.compareTo(b.index);
  });
  return cues;
}

/// 一個時間戳在匯出影片裡的 [start, end) 輸出格；[clip] 是它開頭那一段。
class ExportStampCue {
  const ExportStampCue({
    required this.clip,
    required this.label,
    required this.start,
    required this.end,
  });

  final int clip;

  /// 要畫的字（`2026.12.20 09:41`）。
  final String label;
  final int start;
  final int end;
}

/// 要疊進匯出影片的時間戳（[cues] 是時間軸上的格數，通常是 `mergeCues` 的結果），
/// 換算規則跟文字完全一樣。讀時間出錯的、整個在片尾之後的、換成輸出格後不到 1 格的
/// 不放進去。指到不存在的段丟 [TextException]（存檔被改壞）。
List<ExportStampCue> exportStampCues(
  List<Clip> clips,
  List<TimestampCue> cues,
) {
  final seq = Sequence(clips);
  final toOutput = _outputFrames(clips);
  final result = <ExportStampCue>[];
  for (final cue in cues) {
    if (cue.clip < 0 || cue.clip >= clips.length) {
      throw TextException(
        '時間戳「${cue.label}」指到第 ${cue.clip + 1} 段，但時間軸只有 ${clips.length} 段',
      );
    }
    if (cue.status != StampStatus.shown) continue;
    if (cue.start >= seq.totalFrames) continue;
    final start = toOutput(cue.start);
    final end = toOutput(cue.end);
    if (end <= start) continue;
    result.add(
      ExportStampCue(clip: cue.clip, label: cue.label, start: start, end: end),
    );
  }
  return result;
}

/// 時間軸第 f 格 → 輸出第幾格的換算（文字和時間戳共用）。
int Function(int) _outputFrames(List<Clip> clips) {
  final seq = Sequence(clips);
  final counts = exportFrameCounts(clips);
  final outStarts = <int>[];
  var used = 0;
  for (final count in counts) {
    outStarts.add(used);
    used += count;
  }
  final outTotal = used;
  return (frame) {
    if (frame >= seq.totalFrames) return outTotal;
    final i = seq.locate(frame).index;
    final low = outStarts[i];
    final high = low + counts[i];
    final wanted = (frame + 1) ~/ 2;
    return wanted < low ? low : (wanted > high ? high : wanted);
  };
}
