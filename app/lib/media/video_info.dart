import 'dart:convert';

import '../logic/frame_time.dart';
import 'media_runner.dart';

/// ffprobe 讀不到、或讀到的資料不能用。
class MediaProbeException implements Exception {
  const MediaProbeException(this.message);

  /// 含檔案、完整參數、ffprobe 完整輸出。
  final String message;

  @override
  String toString() => message;
}

/// ffprobe 讀出來的影片資訊。
class VideoInfo {
  const VideoInfo({
    required this.codedWidth,
    required this.codedHeight,
    required this.rotation,
    required this.fps,
    required this.videoSeconds,
    required this.bitrate,
    required this.hasAudio,
    this.isGif = false,
    this.creationTime,
  });

  /// 檔案記的拍攝時間原文（ffprobe 的 `creation_time`，UTC）；沒記是 null。
  /// 這個時間是開始還是錄完，要看檔案怎麼來的（`capture_time.dart`）。
  final String? creationTime;

  /// 是 GIF（有透明、沒有位元率、沒有聲音）。
  final bool isGif;

  /// 檔案裡記的寬高（直拍通常是 1920×1080 加旋轉標記）。
  final int codedWidth;
  final int codedHeight;

  /// 統一成 0／90／180／270（ffprobe display matrix 的逆時針角度）。
  final int rotation;
  final double fps;

  /// 影像串流的長度，不是整個檔案的長度。
  final double videoSeconds;

  /// 影像位元率；GIF 沒有，是 null（匯出時不拿它決定位元率）。
  final int? bitrate;
  final bool hasAudio;

  bool get _sideways => rotation == 90 || rotation == 270;

  /// 轉正後實際看到的寬高。
  int get displayWidth => _sideways ? codedHeight : codedWidth;
  int get displayHeight => _sideways ? codedWidth : codedHeight;

  /// 影像長度換成 1/60 秒的格數（無條件捨去）。
  int get lengthInFrames => videoLengthInFrames(
    Duration(
      microseconds: (videoSeconds * Duration.microsecondsPerSecond).round(),
    ),
  );
}

/// 用 ffprobe 讀 [path] 的影片資訊。
///
/// 任何讀不到、或不能用的資料都丟 [MediaProbeException]，不用預設值。
Future<VideoInfo> readVideoInfo(MediaRunner runner, String path) async {
  final result = await runner.runFfprobe([
    '-v',
    'error',
    '-print_format',
    'json',
    '-show_streams',
    '-show_format',
    path,
  ]);

  MediaProbeException fail(String reason) => MediaProbeException(
    '$reason\n'
    '檔案：$path\n'
    '指令：ffprobe ${result.arguments.join(' ')}\n'
    '輸出：\n${result.output}',
  );

  if (result.cancelled) throw fail('ffprobe 被取消');
  if (!result.success) {
    throw fail('ffprobe 執行失敗（回傳碼 ${result.returnCode}）');
  }

  final Object? decoded;
  try {
    decoded = jsonDecode(result.output);
  } on FormatException catch (e) {
    throw fail('ffprobe 的輸出不是正確的 JSON：${e.message}');
  }
  if (decoded is! Map<String, Object?>) {
    throw fail('ffprobe 的輸出最外層不是物件');
  }

  final streams = decoded['streams'] ?? const <Object?>[];
  if (streams is! List<Object?>) throw fail('ffprobe 的 streams 不是清單');

  final maps = streams.whereType<Map<String, Object?>>().toList();
  final video = maps.where(_isRealVideo).firstOrNull;
  if (video == null) throw fail('找不到影像串流（只有封面圖、聲音或完全沒有串流）');

  final width = _positiveInt(video['width']);
  if (width == null) throw fail('讀不到寬度（width）：${video['width']}');
  final height = _positiveInt(video['height']);
  if (height == null) throw fail('讀不到高度（height）：${video['height']}');

  // GIF 的影像串流沒有位元率（手機實測 ffprobe 沒給）：只有 GIF 可以沒有，
  // 其他格式缺了照舊報錯；GIF 真的寫了就照讀，寫壞了也報錯
  final rawBitrate = video['bit_rate'];
  final isGif = video['codec_name'] == 'gif';
  final int? bitrate;
  if (isGif && (rawBitrate == null || rawBitrate == 'N/A')) {
    bitrate = null;
  } else {
    bitrate = _positiveInt(_parseInt(rawBitrate));
    if (bitrate == null) throw fail('讀不到位元率（bit_rate）：$rawBitrate');
  }

  final seconds = _parseSeconds(video['duration']);
  if (seconds == null) {
    throw fail('讀不到影像串流的長度（duration）：${video['duration']}');
  }

  final fps = _parseFrameRate(video['avg_frame_rate']);
  if (fps == null) {
    throw fail('讀不到幀率（avg_frame_rate）：${video['avg_frame_rate']}');
  }

  final int rotation;
  try {
    rotation = _readRotation(video);
  } on FormatException catch (e) {
    throw fail('旋轉資訊不能用：${e.message}');
  }

  return VideoInfo(
    codedWidth: width,
    codedHeight: height,
    rotation: rotation,
    fps: fps,
    videoSeconds: seconds,
    bitrate: bitrate,
    hasAudio: maps.any((s) => s['codec_type'] == 'audio'),
    isGif: isGif,
    creationTime: _creationTime(decoded['format'], video),
  );
}

/// 先看整個檔案的 tags，再看影像串流的 tags；都沒有（或不是文字）就是 null。
String? _creationTime(Object? format, Map<String, Object?> video) {
  for (final holder in [format, video]) {
    if (holder is! Map<String, Object?>) continue;
    final tags = holder['tags'];
    if (tags is! Map<String, Object?>) continue;
    final value = tags['creation_time'];
    if (value is String && value.trim().isNotEmpty) return value;
  }
  return null;
}

/// 是影片，而且不是附在檔案裡的封面圖。
bool _isRealVideo(Map<String, Object?> stream) {
  if (stream['codec_type'] != 'video') return false;
  final disposition = stream['disposition'];
  if (disposition is Map<String, Object?> && disposition['attached_pic'] == 1) {
    return false;
  }
  return true;
}

int? _parseInt(Object? value) => value is String ? int.tryParse(value) : null;

int? _positiveInt(Object? value) => value is int && value > 0 ? value : null;

double? _parseSeconds(Object? value) {
  if (value is! String) return null;
  final seconds = double.tryParse(value);
  if (seconds == null || !seconds.isFinite || seconds <= 0) return null;
  return seconds;
}

/// "30000/1001" → 29.97；分母或分子是 0（例如 0/0）就算讀不到。
double? _parseFrameRate(Object? value) {
  if (value is! String) return null;
  final parts = value.split('/');
  if (parts.length != 2) return null;
  final numerator = int.tryParse(parts[0]);
  final denominator = int.tryParse(parts[1]);
  if (numerator == null || denominator == null) return null;
  if (numerator <= 0 || denominator <= 0) return null;
  return numerator / denominator;
}

/// 新寫法（side_data_list 裡的 display matrix）優先，其次舊寫法（rotate 標籤），
/// 都沒有就是 0 度。結果統一成 0／90／180／270。
int _readRotation(Map<String, Object?> video) {
  final sideData = video['side_data_list'];
  if (sideData is List<Object?>) {
    for (final entry in sideData) {
      if (entry is Map<String, Object?> && entry.containsKey('rotation')) {
        final value = entry['rotation'];
        if (value is! num || value != value.truncate()) {
          throw FormatException('display matrix 的旋轉角度不是整數：$value');
        }
        return _normalize(value.toInt());
      }
    }
  }

  final tags = video['tags'];
  if (tags is Map<String, Object?> && tags.containsKey('rotate')) {
    final tag = tags['rotate'];
    final clockwise = tag is String ? int.tryParse(tag) : null;
    if (clockwise == null) {
      throw FormatException('rotate 標籤不是整數：$tag');
    }
    // 舊標籤是順時針角度，換成跟新寫法一樣的逆時針角度
    return _normalize(-clockwise);
  }
  return 0;
}

int _normalize(int degrees) {
  if (degrees % 90 != 0) {
    throw FormatException('旋轉角度不是 90 的倍數：$degrees');
  }
  return ((degrees % 360) + 360) % 360;
}
