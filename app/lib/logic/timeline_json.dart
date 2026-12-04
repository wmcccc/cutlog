import 'package:flutter/foundation.dart' show visibleForTesting;

import 'clip.dart';

/// 時間軸的 JSON 讀不懂。
class TimelineFormatException implements Exception {
  const TimelineFormatException(this.message);

  final String message;

  @override
  String toString() => message;
}

String encodeTimeline(List<Clip> clips) => throw UnimplementedError();

List<Clip> decodeTimeline(String text) => throw UnimplementedError();

/// 一個片段轉成 JSON 裡的一格資料。
@visibleForTesting
Map<String, Object> encodeClip(Clip clip) => throw UnimplementedError();

/// JSON 裡的一格資料轉成片段；[number] 是第幾段（從 1 開始），寫在錯誤訊息裡。
@visibleForTesting
Clip decodeClip(Object? data, int number) => throw UnimplementedError();

/// 讀出並檢查 `file` 欄位。
@visibleForTesting
String readFile(Map<String, Object?> data, int number) =>
    throw UnimplementedError();

/// 讀出並檢查格數欄位（`start` 或 `end`）。
@visibleForTesting
int readFrame(Map<String, Object?> data, String key, int number) =>
    throw UnimplementedError();
