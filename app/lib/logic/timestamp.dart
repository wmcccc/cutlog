/// 時間戳：設定（開關＋樣式）和每一段的時間戳軌（`specs/product.md`「時間戳」）。
///
/// 拍攝時間本身不存檔：每次開 app 從檔案重讀（見 `capture_time.dart`），
/// 所以以前就在時間軸上的片段也有時間戳。
library;

import 'dart:convert';

import 'capture_time.dart';
import 'clip.dart';
import 'sequence.dart';
import 'text_item.dart';
import 'text_look_json.dart';
import 'timeline_json.dart';

/// 時間戳的預設樣式：右下角、右對齊、白字加陰影、比一般文字小。
/// 框寬 0.6、大小 36（參考寬度 600）剛好放得下 `2026.12.20 09:41` 一行。
const TextLook defaultTimestampLook = TextLook(
  x: 0.68,
  y: 0.93,
  align: TextAlignment.right,
  size: 36,
  width: 0.6,
);

/// 整條時間戳軌共用的設定。
class TimestampSettings {
  const TimestampSettings({
    this.enabled = true,
    this.look = defaultTimestampLook,
  });

  final bool enabled;
  final TextLook look;

  TimestampSettings copyWith({bool? enabled, TextLook? look}) =>
      TimestampSettings(
        enabled: enabled ?? this.enabled,
        look: look ?? this.look,
      );

  @override
  bool operator ==(Object other) =>
      other is TimestampSettings &&
      enabled == other.enabled &&
      look == other.look;

  @override
  int get hashCode => Object.hash(enabled, look);
}

/// 設定轉成 JSON；跟預設一樣的欄位不寫（全部都是預設就是 `{}`）。
String encodeTimestamp(TimestampSettings s) => jsonEncode({
  if (!s.enabled) 'enabled': false,
  ...encodeLook(s.look, base: defaultTimestampLook),
});

/// 讀設定；壞資料丟 [TimelineFormatException]，訊息寫出哪個欄位。
/// （限制：同一個欄位重複寫兩次，後面那個會蓋掉前面，不報錯。）
TimestampSettings decodeTimestamp(String json) {
  final Object? data;
  try {
    data = jsonDecode(json);
  } on FormatException catch (e) {
    throw TimelineFormatException('時間戳設定不是正確的 JSON：$e');
  }
  if (data is! Map<String, Object?>) {
    throw TimelineFormatException('時間戳設定應該是物件，讀到的是：$data');
  }
  final unknown = data.keys.where(
    (k) => k != 'enabled' && !lookFields.contains(k),
  );
  if (unknown.isNotEmpty) {
    throw TimelineFormatException('時間戳設定有不認識的欄位：${unknown.join('、')}');
  }
  final f = JsonFields(data, '時間戳設定', TimelineFormatException.new);
  return TimestampSettings(
    enabled: f.flag('enabled', true),
    look: f.look(base: defaultTimestampLook),
  );
}

enum StampStatus {
  /// 有時間，要畫。
  shown,

  /// 讀時間時出錯：時間戳軌顯示「!」，預覽和匯出不畫。
  error,
}

/// 一段片段的時間戳：在時間軸上的 [start, end) 格，結束那格不顯示。
class TimestampCue {
  const TimestampCue({
    required this.clip,
    required this.start,
    required this.end,
    required this.status,
    required this.label,
    this.error,
  });

  /// 第幾段（`clips` 的位置）。
  final int clip;
  final int start;
  final int end;
  final StampStatus status;

  /// 要畫的字（`2026.12.20 09:41`）；出錯是 `!`。
  final String label;

  /// 出錯時的完整錯誤。
  final String? error;
}

/// 每段片段一個時間戳。[infos] 是每支檔案讀到的時間（用檔案路徑當 key）。
///
/// 黑白畫面、檔案本來就沒記時間、還沒讀到的，不產生；讀取出錯的產生 `error`。
/// [enabled] 是 false 時什麼都不產生。
List<TimestampCue> timestampCues(
  List<Clip> clips,
  Map<String, CaptureInfo> infos, {
  bool enabled = true,
}) {
  if (!enabled || clips.isEmpty) return const [];
  final seq = Sequence(clips);
  final cues = <TimestampCue>[];
  for (var i = 0; i < clips.length; i++) {
    final clip = clips[i];
    if (clip.isSolid) continue;
    final start = seq.startOf(i);
    final end = start + clipFrames(clip);
    switch (infos[clip.file]) {
      case CaptureAt(:final label):
        cues.add(
          TimestampCue(
            clip: i,
            start: start,
            end: end,
            status: StampStatus.shown,
            label: label,
          ),
        );
      case CaptureError(:final message):
        cues.add(
          TimestampCue(
            clip: i,
            start: start,
            end: end,
            status: StampStatus.error,
            label: '!',
            error: message,
          ),
        );
      case CaptureNone():
      case null:
    }
  }
  return cues;
}

/// 要讀拍攝時間的檔案：影片、照片、定格的來源影片（黑白沒有檔案），
/// 照第一次出現的順序，同一個檔案只算一次。
List<String> filesNeedingTime(List<Clip> clips) {
  final files = <String>[];
  for (final clip in clips) {
    if (clip.isSolid) continue;
    if (!files.contains(clip.file)) files.add(clip.file);
  }
  return files;
}

/// 匯出用：只留要畫的（出錯的不畫），相鄰而且同一個時間的合成一個，
/// 這樣分割出來的好幾段只畫一張圖。
List<TimestampCue> mergeCues(List<TimestampCue> cues) {
  final merged = <TimestampCue>[];
  for (final cue in cues) {
    if (cue.status != StampStatus.shown) continue;
    final last = merged.lastOrNull;
    if (last != null && last.end == cue.start && last.label == cue.label) {
      merged[merged.length - 1] = TimestampCue(
        clip: last.clip,
        start: last.start,
        end: cue.end,
        status: StampStatus.shown,
        label: last.label,
      );
    } else {
      merged.add(cue);
    }
  }
  return merged;
}
