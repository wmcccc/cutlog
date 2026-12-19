import 'package:app/media/media_runner.dart';
import 'package:app/media/video_info.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_media_runner.dart';

const path = '/data/a.mp4';

FakeMediaRunner runnerReturning(MediaResult Function(List<String>) respond) {
  return FakeMediaRunner(
    onFfmpeg: (args, control) async => throw StateError('不該執行 FFmpeg'),
    onProbe: respond,
  );
}

FakeMediaRunner runnerWithJson(String json) =>
    runnerReturning((args) => okResult(args, json));

Future<VideoInfo> read(String json, {String file = path}) =>
    readVideoInfo(runnerWithJson(json), file);

/// 必須丟出 [MediaProbeException]，而且訊息包含每一個 [keywords]。
Future<void> expectProbeError(
  Future<Object?> future,
  List<String> keywords,
) async {
  await expectLater(
    future,
    throwsA(
      isA<MediaProbeException>().having(
        (e) => e.message,
        'message',
        allOf([for (final keyword in keywords) contains(keyword)]),
      ),
    ),
  );
}

void main() {
  group('拍攝時間（creation_time）', () {
    test('讀檔案（format）的 tags；手機實測的寫法', () async {
      final info = await read(
        probeJson(creationTime: '2026-11-24T11:15:36.000000Z'),
      );
      expect(info.creationTime, '2026-11-24T11:15:36.000000Z');
    });

    test('檔案沒寫、影像串流有寫：用串流的', () async {
      final info = await read(
        probeJson(streamCreationTime: '2026-11-24T11:15:36.000000Z'),
      );
      expect(info.creationTime, '2026-11-24T11:15:36.000000Z');
    });

    test('兩邊都有：用檔案的', () async {
      final info = await read(
        probeJson(
          creationTime: '2026-01-01T00:00:00Z',
          streamCreationTime: '2026-02-02T00:00:00Z',
        ),
      );
      expect(info.creationTime, '2026-01-01T00:00:00Z');
    });

    test('都沒寫：null（不是出錯，不影響其他欄位）', () async {
      final info = await read(probeJson());
      expect(info.creationTime, isNull);
      expect(info.lengthInFrames, 864);
    });

    test('帶 rotate 標籤的影像串流照樣讀得到', () async {
      final info = await read(
        probeJson(rotateTag: '90', streamCreationTime: '2026-02-02T00:00:00Z'),
      );
      expect(info.rotation, 270);
      expect(info.creationTime, '2026-02-02T00:00:00Z');
    });
  });

  group('A. 正常讀取', () {
    test('1. 橫拍 60fps：每個欄位都讀對', () async {
      final info = await read(probeJson());
      expect(info.codedWidth, 1920);
      expect(info.codedHeight, 1080);
      expect(info.rotation, 0);
      expect(info.fps, 60);
      expect(info.videoSeconds, 14.4);
      expect(info.bitrate, 16000000);
      expect(info.hasAudio, isTrue);
      expect(info.displayWidth, 1920);
      expect(info.displayHeight, 1080);
      expect(info.lengthInFrames, 864);
    });

    test('GIF（手機實測）：沒有位元率、沒有聲音也讀得出來，位元率是 null', () async {
      final info = await read(gifProbeJson());
      expect(info.codedWidth, 320);
      expect(info.codedHeight, 240);
      expect(info.rotation, 0);
      expect(info.bitrate, isNull);
      expect(info.hasAudio, isFalse);
      expect(info.videoSeconds, 0.7);
      expect(info.lengthInFrames, 42);
      expect(info.fps, closeTo(100 / 23, 1e-9));
    });

    test('GIF 沒有長度、沒有寬高：照樣報錯，只有位元率可以沒有', () async {
      await expectProbeError(
        read(probeJson(codec: 'gif', bitRate: null, duration: null)),
        ['長度', path],
      );
      await expectProbeError(
        read(probeJson(codec: 'gif', bitRate: null, width: null)),
        ['寬度', path],
      );
    });

    test('不是 GIF 的影片缺位元率：照舊報錯（只有 GIF 例外）', () async {
      await expectProbeError(read(probeJson(codec: 'h264', bitRate: null)), [
        '位元率',
        path,
      ]);
      await expectProbeError(read(probeJson(codec: 'webp', bitRate: null)), [
        '位元率',
        path,
      ]);
    });

    test('2. 長度用影像串流的，不用整個檔案的（聲音常比畫面長）', () async {
      final info = await read(
        probeJson(duration: '14.400000', formatDuration: '15.000000'),
      );
      expect(info.videoSeconds, 14.4);
      expect(info.lengthInFrames, 864);
    });

    test('3. 長度換格數：無條件捨去到 1/60 秒', () async {
      expect((await read(probeJson(duration: '14.41'))).lengthInFrames, 864);
      expect((await read(probeJson(duration: '145'))).lengthInFrames, 8700);
    });

    test('4. 30fps、29.97fps（分數）', () async {
      expect((await read(probeJson(avgFrameRate: '30/1'))).fps, 30);
      final ntsc = await read(
        probeJson(rFrameRate: '30000/1001', avgFrameRate: '30000/1001'),
      );
      expect(ntsc.fps, closeTo(29.97, 0.001));
    });

    test('5. 可變幀率：幀率用平均值（avg_frame_rate）', () async {
      final info = await read(
        probeJson(rFrameRate: '90000/1', avgFrameRate: '2997/100'),
      );
      expect(info.fps, closeTo(29.97, 0.001));
    });

    test('6. 沒音軌：hasAudio 是 false，不算錯誤', () async {
      final info = await read(probeJson(audio: false));
      expect(info.hasAudio, isFalse);
    });

    test('7. 有音軌：hasAudio 是 true', () async {
      expect((await read(probeJson(audio: true))).hasAudio, isTrue);
    });

    test('8. 封面圖（attached_pic）排在前面：要挑真正的影片', () async {
      final info = await read(probeJson(coverFirst: true));
      expect(info.codedWidth, 1920);
      expect(info.codedHeight, 1080);
      expect(info.fps, 60);
      expect(info.bitrate, 16000000);
    });

    test('9. ffprobe 的參數：JSON 格式、看串流和格式，路徑是最後一個', () async {
      final runner = runnerWithJson(probeJson());
      await readVideoInfo(runner, '/data/我的 "影片" 1.mp4');
      expect(runner.probeCalls, hasLength(1));
      final args = runner.probeCalls.single;
      expect(args, containsAllInOrder(['-print_format', 'json']));
      expect(args, contains('-show_streams'));
      expect(args, contains('-show_format'));
      expect(args.last, '/data/我的 "影片" 1.mp4');
      expect(runner.ffmpegCalls, isEmpty);
    });

    test('10. 同一份輸出讀兩次，結果一樣', () async {
      final a = await read(probeJson());
      final b = await read(probeJson());
      expect(a.codedWidth, b.codedWidth);
      expect(a.videoSeconds, b.videoSeconds);
      expect(a.bitrate, b.bitrate);
    });
  });

  group('B. 旋轉', () {
    test('11. 新寫法（display matrix）各角度統一成 0／90／180／270', () async {
      final expected = {
        -90: 270,
        90: 90,
        270: 270,
        -270: 90,
        180: 180,
        -180: 180,
        0: 0,
        360: 0,
      };
      for (final entry in expected.entries) {
        final info = await read(
          probeJson(
            displayMatrixRotation: entry.key,
            width: 1920,
            height: 1080,
          ),
        );
        expect(info.rotation, entry.value, reason: '角度 ${entry.key}');
      }
    });

    test('12. 舊寫法（rotate 標籤）：標籤 90 等於 270', () async {
      final expected = {'90': 270, '270': 90, '180': 180, '0': 0};
      for (final entry in expected.entries) {
        final info = await read(probeJson(rotateTag: entry.key));
        expect(info.rotation, entry.value, reason: '標籤 ${entry.key}');
      }
    });

    test('13. 新舊寫法都有：以新寫法為準', () async {
      final info = await read(
        probeJson(displayMatrixRotation: -90, rotateTag: '180'),
      );
      expect(info.rotation, 270);
    });

    test('14. side_data_list 裡沒有旋轉：視為 0 度', () async {
      // probeJson 在有 displayMatrixRotation 時才放 side_data_list；
      // 這裡手動確認沒有任何旋轉資訊時的結果
      expect((await read(probeJson())).rotation, 0);
    });

    test('15. 直拍（轉 90 或 270 度）：顯示的寬高對調', () async {
      for (final angle in [-90, 90, 270]) {
        final info = await read(
          probeJson(displayMatrixRotation: angle, width: 1920, height: 1080),
        );
        expect(info.codedWidth, 1920, reason: '檔案裡的寬高不變');
        expect(info.codedHeight, 1080);
        expect(info.displayWidth, 1080, reason: '角度 $angle');
        expect(info.displayHeight, 1920);
      }
    });

    test('16. 轉 0 或 180 度：顯示的寬高不變', () async {
      for (final angle in [0, 180, -180]) {
        final info = await read(
          probeJson(displayMatrixRotation: angle, width: 1920, height: 1080),
        );
        expect(info.displayWidth, 1920, reason: '角度 $angle');
        expect(info.displayHeight, 1080);
      }
    });

    test('17. 不是 90 的倍數的角度：報錯', () async {
      await expectProbeError(read(probeJson(displayMatrixRotation: 45)), [
        '旋轉',
        '45',
      ]);
      await expectProbeError(read(probeJson(rotateTag: '45')), ['旋轉', '45']);
    });

    test('18. 旋轉資訊不是數字：報錯', () async {
      await expectProbeError(read(probeJson(rotateTag: 'abc')), ['旋轉', 'abc']);
      await expectProbeError(read(probeJson(displayMatrixRotation: 'abc')), [
        '旋轉',
      ]);
    });
  });

  group('C. 資料不能用：丟完整錯誤，不用預設值', () {
    test('19. 位元率是 N/A', () async {
      await expectProbeError(read(probeJson(bitRate: 'N/A')), [
        '位元率',
        'N/A',
        path,
        '-show_streams',
      ]);
    });

    test('20. 位元率欄位不存在、是 0、是負的、不是數字', () async {
      for (final bad in [null, '0', '-5', 'abc', '']) {
        await expectProbeError(read(probeJson(bitRate: bad)), ['位元率', path]);
      }
    });

    test('21. 長度是 N/A、不存在、0、負的、不是數字', () async {
      for (final bad in ['N/A', null, '0', '0.000000', '-1', 'abc', '']) {
        await expectProbeError(read(probeJson(duration: bad)), ['長度', path]);
      }
    });

    test('22. 長度是 NaN 或無限大', () async {
      for (final bad in ['nan', 'NaN', 'inf', 'Infinity']) {
        await expectProbeError(read(probeJson(duration: bad)), ['長度']);
      }
    });

    test('23. 幀率是 0/0、除以 0、不存在、不是分數', () async {
      for (final bad in ['0/0', '30/0', '0/1', null, 'abc', '30', '']) {
        await expectProbeError(read(probeJson(avgFrameRate: bad)), [
          '幀率',
          path,
        ]);
      }
    });

    test('24. 寬或高不存在、是 0、是負的', () async {
      await expectProbeError(read(probeJson(width: null)), ['寬', path]);
      await expectProbeError(read(probeJson(height: null)), ['高', path]);
      await expectProbeError(read(probeJson(width: 0)), ['寬']);
      await expectProbeError(read(probeJson(height: -1)), ['高']);
    });

    test('25. 沒有影像串流（只有聲音）', () async {
      await expectProbeError(read(probeJson(video: false)), ['影像串流', path]);
    });

    test('26. 只有封面圖，沒有真正的影片', () async {
      final json = probeJson(coverFirst: true, video: false, audio: true);
      await expectProbeError(read(json), ['影像串流', path]);
    });

    test('27. 完全沒有串流（空檔、改了副檔名的文字檔）', () async {
      await expectProbeError(read('{"streams": [], "format": {}}'), [
        '影像串流',
        path,
      ]);
      await expectProbeError(read('{}'), ['影像串流']);
    });

    test('28. streams 不是清單', () async {
      await expectProbeError(read('{"streams": "abc"}'), ['streams']);
    });

    test('29. 欄位的型別不對（寬是文字、位元率是物件）', () async {
      final json = probeJson().replaceFirst('"width": 1920', '"width": "big"');
      await expectProbeError(read(json), ['寬']);
    });
  });

  group('D. ffprobe 本身有問題：錯誤附完整原文', () {
    test('30. JSON 壞掉：訊息有檔案、完整參數、原文', () async {
      const garbage = 'this is {not json';
      await expectProbeError(read(garbage), [path, '-show_streams', garbage]);
    });

    test('31. 輸出前面混到警告文字：解析失敗，原文照附', () async {
      final mixed = '[warn] something odd\n${probeJson()}';
      await expectProbeError(read(mixed), ['[warn] something odd', path]);
    });

    test('32. 輸出是空的', () async {
      await expectProbeError(read(''), [path, '-show_streams']);
    });

    test('33. JSON 最外層是清單，不是物件', () async {
      await expectProbeError(read('[1, 2, 3]'), [path]);
    });

    test('34. 回傳碼不是 0：訊息有回傳碼、參數、完整輸出', () async {
      final runner = runnerReturning(
        (args) =>
            failedResult(args, code: 1, output: 'No such file or directory'),
      );
      await expectProbeError(readVideoInfo(runner, path), [
        '1',
        path,
        '-show_streams',
        'No such file or directory',
      ]);
    });

    test('35. 回傳碼失敗，但輸出剛好是正常的 JSON：仍然算失敗', () async {
      final runner = runnerReturning(
        (args) => failedResult(args, code: 1, output: probeJson()),
      );
      await expectProbeError(readVideoInfo(runner, path), [path]);
    });

    test('36. 被取消：報錯，不回傳資料', () async {
      final runner = runnerReturning((args) => cancelledResult(args));
      await expectProbeError(readVideoInfo(runner, path), [path, '取消']);
    });

    test('37. 執行器自己丟例外：不吞掉，原樣往上丟', () async {
      final runner = FakeMediaRunner(
        onFfmpeg: (args, control) async => throw StateError('不該執行'),
        onProbe: (args) => throw StateError('套件壞了'),
      );
      await expectLater(
        readVideoInfo(runner, path),
        throwsA(isA<StateError>().having((e) => e.message, 'message', '套件壞了')),
      );
    });

    test('38. 每一種錯誤的完整訊息開頭', () async {
      Future<String> messageOf(String json) async {
        try {
          await read(json);
        } on MediaProbeException catch (e) {
          return e.message;
        }
        fail('沒有丟出 MediaProbeException');
      }

      expect(await messageOf(probeJson(bitRate: 'N/A')), startsWith('讀不到位元率'));
      expect(await messageOf(probeJson(video: false)), startsWith('找不到影像串流'));
      expect(await messageOf('oops'), startsWith('ffprobe 的輸出不是正確的 JSON'));
    });
  });
}
