import 'dart:math';

import 'package:app/logic/clip.dart';
import 'package:app/logic/export_command.dart';
import 'package:app/logic/frame_time.dart';
import 'package:flutter_test/flutter_test.dart';

const oneHour = 216000;
const input = '/sdcard/a.mp4';
const output = '/data/out.mp4';
const bitrate = 8000000;

List<String> build(
  int start,
  int end, {
  int videoLength = oneHour,
  String file = input,
  int bitrate = bitrate,
  String outputPath = output,
  Encoder? encoder,
}) {
  final clip = Clip(file: file, start: start, end: end);
  // 沒指定編碼器時，不傳參數，測試「預設是硬體編碼」。
  if (encoder == null) {
    return buildExportArguments(
      clip,
      videoLength: videoLength,
      bitrate: bitrate,
      outputPath: outputPath,
    );
  }
  return buildExportArguments(
    clip,
    videoLength: videoLength,
    bitrate: bitrate,
    outputPath: outputPath,
    encoder: encoder,
  );
}

/// 選項後面的那一個參數，例如 valueOf(args, '-ss')。
String valueOf(List<String> args, String option) {
  final index = args.indexOf(option);
  expect(index, isNonNegative, reason: '找不到 $option');
  return args[index + 1];
}

/// 必須丟出 [ArgumentError]，而且訊息包含每一個 [keywords]。
void expectArgError(void Function() action, List<String> keywords) {
  expect(
    action,
    throwsA(
      isA<ArgumentError>().having(
        (e) => e.message.toString(),
        'message',
        allOf([for (final keyword in keywords) contains(keyword)]),
      ),
    ),
  );
}

void main() {
  group('C. 正常的指令', () {
    test('1. 第 120～300 格：整串指令完全相同', () {
      expect(build(120, 300), [
        '-n',
        '-ss',
        '2.000000',
        '-t',
        '3.000000',
        '-i',
        input,
        '-c:v',
        'h264_mediacodec',
        '-b:v',
        '8000000',
        '-pix_fmt',
        'yuv420p',
        '-c:a',
        'aac',
        '-b:a',
        '192k',
        output,
      ]);
    });

    test('2. 從第 0 格開始', () {
      expect(valueOf(build(0, 60), '-ss'), '0.000000');
    });

    test('3. 整支影片：-t 等於整支長度', () {
      final args = build(0, oneHour);
      expect(valueOf(args, '-ss'), '0.000000');
      expect(valueOf(args, '-t'), '3600.000000');
    });

    test('4. 最短 1 格', () {
      expect(valueOf(build(0, 1), '-t'), '0.016667');
    });

    test('5. 第 121 格不是整秒', () {
      expect(valueOf(build(121, 300), '-ss'), '2.016667');
    });

    test('6. 第 432000 格（2 小時處）', () {
      final args = build(432000, 432001, videoLength: 432001);
      expect(valueOf(args, '-ss'), '7200.000000');
    });

    test('7. 路徑有空格、中文、引號：原樣成為一個參數', () {
      for (final path in [
        '/sdcard/my video.mp4',
        '/sdcard/我的影片.mp4',
        '/sdcard/a"b\'c.mp4',
      ]) {
        final args = build(0, 60, file: path, outputPath: '/data/輸出 "1".mp4');
        expect(valueOf(args, '-i'), path);
        expect(args.last, '/data/輸出 "1".mp4');
      }
    });

    test('8. 第 1～122 格：-t 用格數相減再換算', () {
      final args = build(1, 122);
      expect(valueOf(args, '-ss'), '0.016667');
      // 121 / 60 = 2.016667；如果用兩個四捨五入後的秒數相減，會差 0.000001
      expect(valueOf(args, '-t'), '2.016667');
    });

    test('9. 位元率寫成純整數，不出現 8e6', () {
      expect(valueOf(build(0, 60, bitrate: 8000000), '-b:v'), '8000000');
      expect(valueOf(build(0, 60, bitrate: 100000000), '-b:v'), '100000000');
      expect(valueOf(build(0, 60, bitrate: 1), '-b:v'), '1');
    });

    test('10. 很大的格數：秒數不出現 e', () {
      const huge = 1 << 40;
      final args = build(0, huge, videoLength: huge);
      expect(valueOf(args, '-t'), isNot(contains('e')));
      expect(valueOf(args, '-ss'), '0.000000');
    });

    test('11. 每一格換成文字再換回來都不變', () {
      final wrong = <int>[];
      for (var frame = 0; frame <= oneHour; frame++) {
        final args = build(frame, frame + 1, videoLength: oneHour + 1);
        final start = secondsToFrame(double.parse(valueOf(args, '-ss')));
        final length = secondsToFrame(double.parse(valueOf(args, '-t')));
        if (start != frame || length != 1) wrong.add(frame);
      }
      expect(wrong, isEmpty);

      final random = Random(2026);
      for (var i = 0; i < 5000; i++) {
        final start = random.nextInt(oneHour);
        final end = start + 1 + random.nextInt(oneHour - start);
        final args = build(start, end);
        expect(
          secondsToFrame(double.parse(valueOf(args, '-ss'))),
          start,
          reason: '$start～$end',
        );
        expect(
          secondsToFrame(double.parse(valueOf(args, '-t'))),
          end - start,
          reason: '$start～$end',
        );
      }
    });

    test('12. -ss、-t 在 -i 前面，輸出路徑是最後一個', () {
      final args = build(120, 300);
      expect(args.indexOf('-ss'), lessThan(args.indexOf('-i')));
      expect(args.indexOf('-t'), lessThan(args.indexOf('-i')));
      expect(valueOf(args, '-i'), input);
      expect(args.last, output);
    });

    test('13. 每個選項都是獨立參數', () {
      final args = build(120, 300);
      final options = args.where((a) => a.startsWith('-')).toList();
      expect(options, [
        '-n',
        '-ss',
        '-t',
        '-i',
        '-c:v',
        '-b:v',
        '-pix_fmt',
        '-c:a',
        '-b:a',
      ]);
    });

    test('14. 畫質底線：硬體編碼、yuv420p，沒有直接複製或 HEVC', () {
      for (final args in [build(0, 1), build(120, 300), build(0, oneHour)]) {
        expect(valueOf(args, '-c:v'), 'h264_mediacodec');
        expect(valueOf(args, '-pix_fmt'), 'yuv420p');
        for (final banned in ['copy', 'libx264', 'libx265', 'hevc']) {
          expect(args, isNot(contains(banned)));
        }
      }
    });

    test('15. -b:v 等於傳進去的位元率', () {
      for (final rate in [1, 5000000, 8000000, 25000000]) {
        expect(valueOf(build(0, 60, bitrate: rate), '-b:v'), '$rate');
      }
    });

    test('16. 一定有 -n（輸出檔已存在時不覆蓋）', () {
      expect(build(0, 60), contains('-n'));
      expect(build(0, 60), isNot(contains('-y')));
    });

    test('17. 同一個片段呼叫兩次，結果一樣', () {
      expect(build(120, 300), build(120, 300));
    });

    test('18. 路徑中間或輸入結尾有空白：通過', () {
      expect(() => build(0, 60, file: '/sdcard/a.mp4 '), returnsNormally);
      expect(() => build(0, 60, outputPath: '/data/ out.mp4'), returnsNormally);
    });
  });

  group('D. 要報錯的情況', () {
    test('19. 剪點不合理：ClipException', () {
      for (final run in <void Function()>[
        () => build(-1, 60),
        () => build(60, 60),
        () => build(60, 30),
        () => build(0, oneHour + 1),
        () => build(0, 60, file: ''),
        () => build(0, 60, file: '   '),
        () => build(0, 60, videoLength: 0),
      ]) {
        expect(run, throwsA(isA<ClipException>()));
      }
    });

    test('20. 輸入路徑不是以 / 開頭：報錯', () {
      for (final path in [
        'a.mp4',
        '-i',
        'http://x/a.mp4',
        'concat:x',
        './a.mp4',
      ]) {
        expectArgError(() => build(0, 60, file: path), ['輸入路徑', '絕對路徑']);
      }
    });

    test('20-2. 輸入是相簿位置（content URI）：原封不動交給 -i', () {
      const uri = 'content://media/picker/0/a%20b/media/1000';
      final args = build(0, 60, file: uri);
      expect(args[args.indexOf('-i') + 1], uri);
    });

    test('20-3. 只有 content:// 沒有內容、含空字元：報錯', () {
      for (final path in ['content://', 'content://a/\u0000']) {
        expectArgError(() => build(0, 60, file: path), ['輸入路徑']);
      }
    });

    test('20-4. 輸出不能是相簿位置', () {
      expectArgError(() => build(0, 60, outputPath: 'content://a/o.mp4'), [
        '輸出路徑',
        '絕對路徑',
      ]);
    });

    test('21. 輸出路徑不是以 / 開頭：報錯', () {
      for (final path in [
        'out.mp4',
        '-y',
        'file:/data/out.mp4',
        ' /data/out.mp4',
      ]) {
        expectArgError(() => build(0, 60, outputPath: path), ['輸出路徑', '絕對路徑']);
      }
    });

    test('22. 路徑含空字元：報錯', () {
      expectArgError(() => build(0, 60, file: '/sdcard/a\u0000b.mp4'), [
        '輸入路徑',
        '空字元',
      ]);
      expectArgError(() => build(0, 60, outputPath: '/data/out\u0000.mp4'), [
        '輸出路徑',
        '空字元',
      ]);
    });

    test('23. 輸出路徑是空的或只有空白：報錯', () {
      for (final path in ['', ' ', '   ', '\t', '\n']) {
        expectArgError(() => build(0, 60, outputPath: path), ['輸出路徑', '空的']);
      }
    });

    test('24. 輸出不是小寫 .mp4：報錯（大寫 .MP4 存不進相簿，也擋）', () {
      for (final path in [
        '/data/out',
        '/data/out.txt',
        '/data/out.mov',
        '/data/out.mp4.txt',
        '/data/out.mp4x',
        '/data/out.mp4 ',
      ]) {
        expectArgError(() => build(0, 60, outputPath: path), ['.mp4']);
      }
      for (final path in ['/data/OUT.MP4', '/data/Out.Mp4', '/data/out.mP4']) {
        expectArgError(() => build(0, 60, outputPath: path), ['小寫', path]);
      }
      for (final path in ['/data/out.mp4', '/data/OUT.mp4']) {
        expect(() => build(0, 60, outputPath: path), returnsNormally);
      }
    });

    test('25. 輸出路徑跟原片文字完全相同：報錯', () {
      expectArgError(
        () => build(0, 60, file: '/sdcard/a.mp4', outputPath: '/sdcard/a.mp4'),
        ['輸出', '原片'],
      );
    });

    test('26. 位元率是 0：報錯', () {
      expectArgError(() => build(0, 60, bitrate: 0), ['位元率', '0']);
    });

    test('27. 位元率是負數：報錯', () {
      for (final rate in [-1, -8000000]) {
        expectArgError(() => build(0, 60, bitrate: rate), ['位元率', '$rate']);
      }
    });

    test('28. 好幾個錯誤同時發生：只報第一個', () {
      // 片段、輸入路徑、輸出路徑、位元率全都有問題 → 片段
      expect(
        () => build(60, 30, file: 'a.mp4', outputPath: 'out.txt', bitrate: 0),
        throwsA(isA<ClipException>()),
      );
      // 輸入路徑、輸出路徑、位元率有問題 → 輸入路徑
      expectArgError(
        () => build(0, 60, file: 'a.mp4', outputPath: 'out.txt', bitrate: 0),
        ['輸入路徑'],
      );
      // 輸出路徑、位元率有問題 → 輸出路徑
      expectArgError(() => build(0, 60, outputPath: 'out.txt', bitrate: 0), [
        '輸出路徑',
      ]);
      // 輸出路徑裡：不是絕對路徑 比 副檔名 先檢查
      expectArgError(() => build(0, 60, outputPath: 'out.txt'), ['絕對路徑']);
      // 只有位元率有問題
      expectArgError(() => build(0, 60, bitrate: 0), ['位元率']);
    });

    test('29. 每一種錯誤的完整訊息', () {
      String messageOf(void Function() action) {
        try {
          action();
        } on ArgumentError catch (e) {
          return e.message.toString();
        }
        fail('沒有丟出 ArgumentError');
      }

      expect(
        messageOf(() => build(0, 60, file: 'a.mp4')),
        '輸入路徑必須是絕對路徑（以 / 開頭）：a.mp4',
      );
      expect(
        messageOf(() => build(0, 60, outputPath: 'out.mp4')),
        '輸出路徑必須是絕對路徑（以 / 開頭）：out.mp4',
      );
      expect(
        messageOf(() => build(0, 60, file: '/a\u0000.mp4')),
        '輸入路徑含有空字元，不能使用',
      );
      expect(
        messageOf(() => build(0, 60, outputPath: '/a\u0000.mp4')),
        '輸出路徑含有空字元，不能使用',
      );
      expect(messageOf(() => build(0, 60, outputPath: '  ')), '輸出路徑是空的');
      expect(
        messageOf(() => build(0, 60, outputPath: '/data/out.txt')),
        '輸出檔必須是 .mp4（副檔名只能小寫）：/data/out.txt',
      );
      expect(
        messageOf(() => build(0, 60, outputPath: input)),
        '輸出不能跟原片是同一個檔案：$input',
      );
      expect(messageOf(() => build(0, 60, bitrate: 0)), '位元率必須大於 0：0');
    });
  });

  group('E. 選編碼器（硬體失敗時改用 x264）', () {
    test('30. 沒指定編碼器：跟明確指定硬體編碼完全相同', () {
      expect(build(120, 300), build(120, 300, encoder: Encoder.hardware));
    });

    test('31. 指定硬體編碼：整串指令完全相同', () {
      expect(build(120, 300, encoder: Encoder.hardware), [
        '-n',
        '-ss',
        '2.000000',
        '-t',
        '3.000000',
        '-i',
        input,
        '-c:v',
        'h264_mediacodec',
        '-b:v',
        '$bitrate',
        '-pix_fmt',
        'yuv420p',
        '-c:a',
        'aac',
        '-b:a',
        '192k',
        output,
      ]);
    });

    test('32. x264：整串指令完全相同（-preset medium -crf 18）', () {
      expect(build(120, 300, encoder: Encoder.software), [
        '-n',
        '-ss',
        '2.000000',
        '-t',
        '3.000000',
        '-i',
        input,
        '-c:v',
        'libx264',
        '-preset',
        'medium',
        '-crf',
        '18',
        '-pix_fmt',
        'yuv420p',
        '-c:a',
        'aac',
        '-b:a',
        '192k',
        output,
      ]);
    });

    test('33. x264 不用位元率，也沒有硬體編碼器的名字', () {
      final args = build(120, 300, encoder: Encoder.software);
      expect(args, isNot(contains('-b:v')));
      expect(args, isNot(contains('$bitrate')));
      expect(args, isNot(contains('h264_mediacodec')));
    });

    test('34. 畫質底線：x264 也有 yuv420p 和 -n，沒有 copy、HEVC、-y', () {
      for (final args in [
        build(0, 1, encoder: Encoder.software),
        build(120, 300, encoder: Encoder.software),
        build(0, oneHour, encoder: Encoder.software),
      ]) {
        expect(valueOf(args, '-c:v'), 'libx264');
        expect(valueOf(args, '-pix_fmt'), 'yuv420p');
        expect(args, contains('-n'));
        for (final banned in ['copy', 'libx265', 'hevc', '-y']) {
          expect(args, isNot(contains(banned)));
        }
      }
    });

    test('35. 兩種編碼器的剪點、輸入、輸出參數完全一樣', () {
      for (final range in [(0, 1), (120, 300), (1, 122), (0, oneHour)]) {
        final hardware = build(range.$1, range.$2, encoder: Encoder.hardware);
        final software = build(range.$1, range.$2, encoder: Encoder.software);
        for (final option in ['-ss', '-t', '-i', '-c:a', '-b:a']) {
          expect(valueOf(software, option), valueOf(hardware, option));
        }
        expect(software.last, hardware.last);
      }
    });

    test('36. x264 也先檢查片段、路徑，報同樣的錯誤', () {
      expect(
        () => build(60, 60, encoder: Encoder.software),
        throwsA(isA<ClipException>()),
      );
      expectArgError(
        () => build(0, 60, file: 'a.mp4', encoder: Encoder.software),
        ['輸入路徑'],
      );
      expectArgError(
        () => build(0, 60, outputPath: 'out.mp4', encoder: Encoder.software),
        ['輸出路徑'],
      );
      expectArgError(
        () => build(
          0,
          60,
          outputPath: '/data/out.txt',
          encoder: Encoder.software,
        ),
        ['.mp4'],
      );
    });

    test('37. x264 雖然不用位元率，傳 0 或負數仍然報錯（兩條路規則一致）', () {
      expectArgError(
        () => build(0, 60, bitrate: 0, encoder: Encoder.software),
        ['位元率'],
      );
      expectArgError(
        () => build(0, 60, bitrate: -1, encoder: Encoder.software),
        ['位元率'],
      );
    });

    test('38. x264 的選項順序：-ss、-t 在 -i 前面，輸出路徑最後', () {
      final args = build(120, 300, encoder: Encoder.software);
      expect(args.indexOf('-ss'), lessThan(args.indexOf('-i')));
      expect(args.indexOf('-t'), lessThan(args.indexOf('-i')));
      expect(args.last, output);
      expect(args.where((a) => a.startsWith('-')).toList(), [
        '-n',
        '-ss',
        '-t',
        '-i',
        '-c:v',
        '-preset',
        '-crf',
        '-pix_fmt',
        '-c:a',
        '-b:a',
      ]);
    });

    test('39. 同一個片段，硬體和 x264 各呼叫兩次，結果都一樣', () {
      expect(
        build(120, 300, encoder: Encoder.software),
        build(120, 300, encoder: Encoder.software),
      );
      expect(
        build(120, 300, encoder: Encoder.hardware),
        build(120, 300, encoder: Encoder.hardware),
      );
    });
  });
}
