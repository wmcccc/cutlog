import 'dart:async';

import 'package:app/media/content_videos.dart';

/// 假的相簿位置操作：記下保留中的權限。
class FakeContentVideos implements ContentVideos {
  /// 目前保留著權限的位置。
  final held = <String>{};
  final taken = <String>[];
  final released = <String>[];
  final stats = <String, ContentStat>{};
  Object? takeError;
  Object? releaseError;
  Object? persistedError;
  String? picked;

  /// 位置 → 系統回報的類型；沒設就當影片。
  final mimes = <String, String?>{};
  Object? mimeError;

  /// 不是 null 時，下一次放權限要等它放行（測「卡住」）。
  Completer<void>? releaseGate;

  /// 位置 → 照片 EXIF 時間；沒設的當作讀不到而丟錯。
  final exifs = <String, ExifTime>{};
  Object? exifError;
  final exifCalls = <String>[];

  /// 現在在聽「選片結果沒人收」的人。
  void Function()? pickLost;

  @override
  void onPickLost(void Function()? listener) => pickLost = listener;

  @override
  Future<String?> pick() async => picked;

  @override
  Future<String?> mimeType(String uri) async {
    if (mimeError case final e?) throw e;
    return mimes.containsKey(uri) ? mimes[uri] : 'video/mp4';
  }

  @override
  Future<void> take(String uri) async {
    if (takeError case final e?) throw e;
    taken.add(uri);
    held.add(uri);
  }

  @override
  Future<void> release(String uri) async {
    final gate = releaseGate;
    releaseGate = null;
    if (gate != null) await gate.future;
    if (releaseError case final e?) throw e;
    released.add(uri);
    held.remove(uri);
  }

  @override
  Future<List<String>> persisted() async {
    if (persistedError case final e?) throw e;
    return held.toList();
  }

  @override
  Future<ContentStat> stat(String uri) async {
    final stat = stats[uri];
    if (stat == null) throw StateError('打不開 $uri');
    return stat;
  }

  @override
  Future<ExifTime> exifTime(String uri) async {
    exifCalls.add(uri);
    if (exifError case final e?) throw e;
    final exif = exifs[uri];
    if (exif == null) throw StateError('打不開 $uri');
    return exif;
  }
}
