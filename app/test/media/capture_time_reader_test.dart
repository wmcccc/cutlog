// 讀一段片段的拍攝時間：影片（ffprobe）、照片（EXIF）、什麼時候要減片長。
import 'package:app/logic/capture_time.dart';
import 'package:app/logic/clip.dart';
import 'package:app/media/capture_time_reader.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_content_videos.dart';
import 'fake_media_runner.dart';

Duration taiwan(DateTime utc) => const Duration(hours: 8);

const recorded = '/data/user/0/app/files/rec_1.mp4';
const imported = 'content://media/picker/7';
const photoUri = 'content://media/picker/9';

void main() {
  late FakeContentVideos content;
  late List<List<String>> probed;
  late String Function(String path) jsonFor;

  CaptureTimeReader reader() => CaptureTimeReader(
    runner: FakeMediaRunner(
      onFfmpeg: (args, control) async => throw StateError('不該執行 FFmpeg'),
      onProbe: (args) {
        probed.add(args);
        return okResult(args, jsonFor(args.last));
      },
    ),
    content: content,
    zone: taiwan,
  );

  setUp(() {
    content = FakeContentVideos();
    probed = [];
    jsonFor = (_) => probeJson(creationTime: '2026-12-12T13:38:03.000000Z');
  });

  String label(CaptureInfo info) => switch (info) {
    CaptureAt() => info.label,
    CaptureNone(:final reason) => 'none:$reason',
    CaptureError(:final message) => 'error:$message',
  };

  test('app 自己錄的影片：記的是開始時間，不減片長（手機實測 13:38:03Z → 21:38）', () async {
    final info = await reader().read(
      const Clip(file: recorded, start: 0, end: 300),
    );
    expect(label(info), '2026.12.12 21:38');
  });

  test('相簿匯入的影片：記的是錄完的時間，減影像長度（14.4 秒）', () async {
    jsonFor = (_) => probeJson(creationTime: '2026-11-24T11:15:36.000000Z');
    final info = await reader().read(
      const Clip(file: imported, start: 0, end: 300),
    );
    // 11:15:36 − 14.4 秒 = 11:15:21Z → 台灣 19:15
    expect(label(info), '2026.11.24 19:15');
  });

  test('定格：用來源影片的規則（減的是原片長度，不是定格長度）', () async {
    jsonFor = (_) => probeJson(creationTime: '2026-11-24T11:15:36.000000Z');
    final info = await reader().read(
      Clip.freeze(imported, at: 10, frames: 180),
    );
    expect(label(info), '2026.11.24 19:15');
  });

  test('影片沒記時間：沒有時間（不是出錯）', () async {
    jsonFor = (_) => probeJson();
    final info = await reader().read(
      const Clip(file: recorded, start: 0, end: 300),
    );
    expect(info, isA<CaptureNone>());
  });

  test('影片時間是 1970 年：沒有時間', () async {
    jsonFor = (_) => probeJson(creationTime: '1970-01-01T00:00:00.000000Z');
    final info = await reader().read(
      const Clip(file: recorded, start: 0, end: 300),
    );
    expect(info, isA<CaptureNone>());
  });

  test('不認得來源的檔名（不是 rec_、video_、相簿位置）：出錯，不亂猜開始還是結束', () async {
    final info = await reader().read(
      const Clip(file: '/sdcard/x.mp4', start: 0, end: 300),
    );
    expect(info, isA<CaptureError>());
    expect((info as CaptureError).message, contains('/sdcard/x.mp4'));
  });

  test('舊版匯入的 video_ 檔：當相簿匯入（減片長）', () async {
    jsonFor = (_) => probeJson(creationTime: '2026-11-24T11:15:36.000000Z');
    final info = await reader().read(
      const Clip(file: '/app/files/video_123.mp4', start: 0, end: 300),
    );
    expect(label(info), '2026.11.24 19:15');
  });

  test('ffprobe 失敗：出錯，訊息有檔案和 ffprobe 完整輸出', () async {
    final failing = CaptureTimeReader(
      runner: FakeMediaRunner(
        onFfmpeg: (args, control) async => throw StateError('不該'),
        onProbe: (args) => failedResult(args, output: 'moov atom not found'),
      ),
      content: content,
      zone: taiwan,
    );
    final info = await failing.read(
      const Clip(file: recorded, start: 0, end: 300),
    );
    expect(info, isA<CaptureError>());
    final message = (info as CaptureError).message;
    expect(message, contains(recorded));
    expect(message, contains('moov atom not found'));
  });

  group('照片', () {
    test('有時間和時區：換成手機時區', () async {
      content.exifs[photoUri] = (
        dateTime: '2026:12:12 18:56:20',
        offset: '+09:00',
      );
      final info = await reader().read(Clip.photo(photoUri, frames: 180));
      expect(label(info), '2026.12.12 17:56');
      expect(probed, isEmpty, reason: '照片不用 ffprobe');
    });

    test('沒有時區：照原樣', () async {
      content.exifs[photoUri] = (dateTime: '2026:12:12 18:56:20', offset: null);
      final info = await reader().read(Clip.photo(photoUri, frames: 180));
      expect(label(info), '2026.12.12 18:56');
    });

    test('沒記時間：沒有時間', () async {
      content.exifs[photoUri] = (dateTime: null, offset: null);
      final info = await reader().read(Clip.photo(photoUri, frames: 180));
      expect(info, isA<CaptureNone>());
    });

    test('原生失敗（權限沒了、檔案不見）：出錯，訊息有位置和原因', () async {
      content.exifError = StateError('權限被收回');
      final info = await reader().read(Clip.photo(photoUri, frames: 180));
      expect(info, isA<CaptureError>());
      final message = (info as CaptureError).message;
      expect(message, contains(photoUri));
      expect(message, contains('權限被收回'));
    });
  });

  test('黑白畫面沒有檔案：不該來讀（程式錯誤，丟出來）', () async {
    await expectLater(
      reader().read(Clip.black(frames: 60)),
      throwsA(isA<StateError>()),
    );
  });
}
