import 'dart:convert';

import 'package:flutter/foundation.dart' show visibleForTesting;

import 'clip.dart';

/// 時間軸的 JSON 讀不懂。
class TimelineFormatException implements Exception {
  const TimelineFormatException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 時間軸轉成 JSON 文字。
String encodeTimeline(List<Clip> clips) =>
    jsonEncode([for (final clip in clips) encodeClip(clip)]);

/// JSON 文字轉回時間軸；只要有一段讀不懂就丟出 [TimelineFormatException]。
/// 這裡只檢查格式，剪點合不合理由 [validateClip] 檢查。
List<Clip> decodeTimeline(String text) {
  final Object? data;
  try {
    data = jsonDecode(text, reviver: duplicateFieldChecker());
  } on FormatException catch (e) {
    throw TimelineFormatException('時間軸不是正確的 JSON：$e');
  }
  if (data is! List<Object?>) {
    throw TimelineFormatException('時間軸應該是陣列，讀到的是：$data');
  }
  return [for (var i = 0; i < data.length; i++) decodeClip(data[i], i + 1)];
}

/// 檢查同一段有沒有重複的欄位（內建的 jsonDecode 會靜靜地用後面那個值）。
///
/// jsonDecode 會依序把讀到的每個欄位交給這個函式：先給一段裡的每個欄位，
/// 再給整段（這時 key 是第幾段，從 0 開始）。
///
/// [unit] 是錯誤訊息裡「第 N ＿」的量詞（片段是「段」、文字是「句」）。
Object? Function(Object?, Object?) duplicateFieldChecker({String unit = '段'}) {
  var seen = <String>{};
  String? duplicate;
  return (key, value) {
    if (key is String && !seen.add(key)) {
      duplicate ??= key;
    }
    if (value is Map || value is List) {
      if (duplicate != null && key is int) {
        throw TimelineFormatException('第 ${key + 1} $unit的 $duplicate 重複出現');
      }
      seen = {};
      duplicate = null;
    }
    return value;
  };
}

/// 片段的欄位；其他欄位都算不認識。
const _fields = {'file', 'start', 'end', 'speed', 'volume', 'type', 'at'};

const _typeNames = {
  'photo': ClipType.photo,
  'black': ClipType.black,
  'white': ClipType.white,
  'freeze': ClipType.freeze,
};

/// 一個片段轉成 JSON 裡的一格資料。
@visibleForTesting
Map<String, Object> encodeClip(Clip clip) => {
  'file': clip.file,
  'start': clip.start,
  'end': clip.end,
  if (clip.speed != defaultSpeed) 'speed': clip.speed,
  if (clip.volume != defaultVolume) 'volume': clip.volume,
  if (clip.type != ClipType.video) 'type': clip.type.name,
  if (clip.type == ClipType.freeze) 'at': clip.freezeAt,
};

/// JSON 裡的一格資料轉成片段；[number] 是第幾段（從 1 開始），寫在錯誤訊息裡。
@visibleForTesting
Clip decodeClip(Object? data, int number) {
  if (data is! Map<String, Object?>) {
    throw TimelineFormatException('第 $number 段不是片段資料：$data');
  }
  final unknown = data.keys.where((key) => !_fields.contains(key));
  if (unknown.isNotEmpty) {
    throw TimelineFormatException('第 $number 段有不認識的欄位：${unknown.join('、')}');
  }
  final type = _readType(data, number);
  if (type != ClipType.freeze && data.containsKey('at')) {
    throw TimelineFormatException('第 $number 段不是定格，不能有 at');
  }
  if (type != ClipType.video) {
    for (final key in ['speed', 'volume']) {
      if (data.containsKey(key)) {
        throw TimelineFormatException('第 $number 段是${type.name}，不能有 $key');
      }
    }
  }
  final file = readFile(data, number);
  if ((type == ClipType.black || type == ClipType.white) && file.isNotEmpty) {
    throw TimelineFormatException('第 $number 段是${type.name}，file 必須是空的：$file');
  }
  return Clip(
    type: type,
    freezeAt: type == ClipType.freeze ? _readAt(data, number) : 0,
    file: file,
    start: readFrame(data, 'start', number),
    end: readFrame(data, 'end', number),
    speed: _readPercent(
      data,
      'speed',
      number,
      minSpeed,
      maxSpeed,
      defaultSpeed,
    ),
    volume: _readPercent(data, 'volume', number, 0, maxVolume, defaultVolume),
  );
}

/// 讀出並檢查 `file` 欄位。
@visibleForTesting
String readFile(Map<String, Object?> data, int number) {
  final value = data['file'];
  if (value is! String) {
    throw TimelineFormatException('第 $number 段的 file 應該是文字，讀到的是：$value');
  }
  return value;
}

/// 讀出並檢查格數欄位（`start` 或 `end`）。
@visibleForTesting
int readFrame(Map<String, Object?> data, String key, int number) {
  final value = data[key];
  if (value is! int) {
    throw TimelineFormatException('第 $number 段的 $key 應該是整數，讀到的是：$value');
  }
  return value;
}

/// 讀百分比欄位；沒寫就是 [fallback]，寫了要是 [low]～[high] 的整數。
int _readPercent(
  Map<String, Object?> data,
  String key,
  int number,
  int low,
  int high,
  int fallback,
) {
  if (!data.containsKey(key)) return fallback;
  final value = data[key];
  if (value is! int) {
    throw TimelineFormatException('第 $number 段的 $key 應該是整數，讀到的是：$value');
  }
  if (value < low || value > high) {
    throw TimelineFormatException(
      '第 $number 段的 $key 要在 $low～$high 之間，讀到的是：$value',
    );
  }
  return value;
}

ClipType _readType(Map<String, Object?> data, int number) {
  if (!data.containsKey('type')) return ClipType.video;
  final value = data['type'];
  if (value is! String) {
    throw TimelineFormatException('第 $number 段的 type 應該是文字，讀到的是：$value');
  }
  final type = _typeNames[value];
  if (type == null) {
    throw TimelineFormatException('第 $number 段的 type 不認識：$value');
  }
  return type;
}

int _readAt(Map<String, Object?> data, int number) {
  if (!data.containsKey('at')) {
    throw TimelineFormatException('第 $number 段是定格，少了 at（停在第幾格）');
  }
  final value = data['at'];
  if (value is! int) {
    throw TimelineFormatException('第 $number 段的 at 應該是整數，讀到的是：$value');
  }
  return value;
}
