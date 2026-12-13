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
  final sources = [
    ExportSource(
      clip: Clip(file: file, start: start, end: end),
      videoLength: videoLength,
      hasAudio: true,
    ),
  ];
  // 沒指定編碼器時，不傳參數，測試「預設是硬體編碼」。
  if (encoder == null) {
    return buildExportArguments(
      sources,
      canvas: canvas,
      bitrate: bitrate,
      outputPath: outputPath,
    );
  }
  return buildExportArguments(
    sources,
    canvas: canvas,
    bitrate: bitrate,
    outputPath: outputPath,
    encoder: encoder,
  );
}

const canvas = ExportCanvas(1920, 1080);

/// 第 120～300 格（3 秒）、有聲音、1920×1080 的濾鏡。
const graph120to300 =
    '[0:v]fps=30,tpad=stop_mode=clone:stop_duration=1,'
    'trim=end_frame=90,setpts=PTS-STARTPTS,'
    'scale=1920:1080:force_original_aspect_ratio=decrease:force_divisible_by=2,'
    'pad=1920:1080:(ow-iw)/2:(oh-ih)/2:color=black,setsar=1,'
    'scale=out_range=tv,format=yuv420p[v0];'
    '[0:a]aresample=48000,aformat=sample_fmts=fltp:channel_layouts=stereo,apad,'
    'atrim=end_sample=144000,asetpts=PTS-STARTPTS[a0];'
    '[v0][a0]concat=n=1:v=1:a=1[v][a]';

/// 多段：(檔案, 開頭, 結尾, 有沒有聲音)。
List<String> buildMany(
  List<(String, int, int, bool)> clips, {
  ExportCanvas canvas = canvas,
  String outputPath = output,
}) => buildExportArguments(
  [
    for (final c in clips)
      ExportSource(
        clip: Clip(file: c.$1, start: c.$2, end: c.$3),
        videoLength: oneHour,
        hasAudio: c.$4,
      ),
  ],
  canvas: canvas,
  bitrate: bitrate,
  outputPath: outputPath,
);

({int width, int height}) size(int width, int height) =>
    (width: width, height: height);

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
        '-filter_complex',
        graph120to300,
        '-map',
        '[v]',
        '-map',
        '[a]',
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
        '-filter_complex',
        '-map',
        '-map',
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
        expect(
          run,
          throwsA(
            isA<ClipException>().having(
              (e) => e.message,
              'message',
              startsWith('第 1 段：'),
            ),
          ),
        );
      }
    });

    test('20. 輸入路徑不是以 / 開頭：報錯', () {
      for (final path in [
        'a.mp4',
        '-i',
        'http://x/a.mp4',
        'concat:x',
        './a.mp4',
        'content:a',
      ]) {
        expectArgError(() => build(0, 60, file: path), ['第 1 段的路徑', '絕對路徑']);
      }
    });

    test('20-3. 輸入可以是相簿位置', () {
      const uri = 'content://media/picker/0/a%20b/media/1000';
      expect(valueOf(build(0, 60, file: uri), '-i'), uri);
    });

    test('20-4. 輸出不能是相簿位置（111）', () {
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
        '第 1 段的路徑',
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
        ['第 1 段的路徑'],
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
        '第 1 段的路徑必須是絕對路徑（以 / 開頭）：a.mp4',
      );
      expect(
        messageOf(() => build(0, 60, outputPath: 'out.mp4')),
        '輸出路徑必須是絕對路徑（以 / 開頭）：out.mp4',
      );
      expect(
        messageOf(() => build(0, 60, file: '/a\u0000.mp4')),
        '第 1 段的路徑含有空字元，不能使用',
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
        '-filter_complex',
        graph120to300,
        '-map',
        '[v]',
        '-map',
        '[a]',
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
        '-filter_complex',
        graph120to300,
        '-map',
        '[v]',
        '-map',
        '[a]',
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
        for (final option in [
          '-ss',
          '-t',
          '-i',
          '-filter_complex',
          '-c:a',
          '-b:a',
        ]) {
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
        ['第 1 段的路徑'],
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
        '-filter_complex',
        '-map',
        '-map',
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

  group('F. 多段接起來', () {
    test('40. 三段：每段各一組 -ss -t -i，照時間軸順序', () {
      final args = buildMany([
        ('/a.mp4', 60, 240, true),
        ('/b.mp4', 30, 210, false),
        ('/a.mp4', 0, 150, true), // 同一支影片可以出現兩次
      ]);
      expect(args.sublist(0, 16), [
        '-n',
        '-ss', '1.000000', '-t', '3.000000', '-i', '/a.mp4', //
        '-ss', '0.500000', '-t', '3.000000', '-i', '/b.mp4', //
        '-ss', '0.000000', '-t', //
      ]);
      expect(args[16], '2.500000');
      expect(args[17], '-i');
      expect(args[18], '/a.mp4');
    });

    test('41. 濾鏡：每段換 30fps、切到自己的長度、縮放加黑邊，最後接起來', () {
      final graph = valueOf(
        buildMany([
          ('/a.mp4', 60, 240, true),
          ('/b.mp4', 30, 210, false),
          ('/c.mp4', 0, 150, true),
        ], canvas: const ExportCanvas(1080, 1920)),
        '-filter_complex',
      );
      final parts = graph.split(';');
      expect(parts, hasLength(7));
      expect(
        parts[0],
        '[0:v]fps=30,tpad=stop_mode=clone:stop_duration=1,'
        'trim=end_frame=90,setpts=PTS-STARTPTS,'
        'scale=1080:1920:force_original_aspect_ratio=decrease:force_divisible_by=2,'
        'pad=1080:1920:(ow-iw)/2:(oh-ih)/2:color=black,setsar=1,'
        'scale=out_range=tv,format=yuv420p[v0]',
      );
      expect(parts[4], contains('trim=end_frame=75,'));
      expect(parts[5], contains('atrim=end_sample=120000'));
      expect(parts[6], '[v0][a0][v1][a1][v2][a2]concat=n=3:v=1:a=1[v][a]');
    });

    test('42. 沒聲音的段放同長度的靜音，不讀它的音軌', () {
      final graph = valueOf(
        buildMany([('/a.mp4', 0, 60, true), ('/b.mp4', 30, 210, false)]),
        '-filter_complex',
      );
      expect(graph, isNot(contains('[1:a]')));
      expect(
        graph.split(';')[3],
        'anullsrc=channel_layout=stereo:sample_rate=48000,'
        'aformat=sample_fmts=fltp:channel_layouts=stereo,'
        'atrim=end_sample=144000[a1]',
      );
      // 有聲音的段：補滿再切，聲音比剪點短也不會讓後面的段提早
      expect(graph.split(';')[1], contains('apad,atrim=end_sample=48000'));
    });

    test('43. 輸出一定接 [v] 和 [a]', () {
      final args = buildMany([('/a.mp4', 0, 60, false)]);
      expect(args.sublist(args.indexOf('-map'), args.indexOf('-map') + 4), [
        '-map',
        '[v]',
        '-map',
        '[a]',
      ]);
    });

    test('44. 第 2 段剪點不合理：訊息有「第 2 段」', () {
      expect(
        () => buildMany([('/a.mp4', 0, 60, true), ('/b.mp4', 60, 60, true)]),
        throwsA(
          isA<ClipException>().having(
            (e) => e.message,
            'message',
            startsWith('第 2 段：'),
          ),
        ),
      );
    });

    test('45. 第 3 段路徑不對：訊息有「第 3 段」', () {
      expectArgError(
        () => buildMany([
          ('/a.mp4', 0, 60, true),
          ('/b.mp4', 0, 60, true),
          ('b.mp4', 0, 60, true),
        ]),
        ['第 3 段的路徑'],
      );
    });

    test('46. 輸出跟任何一段的原片同名：報錯', () {
      expectArgError(
        () => buildMany([
          ('/a.mp4', 0, 60, true),
          ('/b.mp4', 0, 60, true),
        ], outputPath: '/b.mp4'),
        ['輸出', '原片'],
      );
    });

    test('47. 沒有片段：報錯', () {
      expectArgError(() => buildMany([]), ['沒有片段']);
    });

    test('48. 畫面大小是奇數、0、負數：報錯', () {
      for (final bad in const [
        ExportCanvas(1079, 1920),
        ExportCanvas(1080, 1921),
        ExportCanvas(0, 1920),
        ExportCanvas(-2, 1920),
      ]) {
        expectArgError(
          () => buildMany([('/a.mp4', 0, 60, true)], canvas: bad),
          ['偶數'],
        );
      }
    });
  });

  group('F2. 每段在 30fps 下分到幾格', () {
    List<int> counts(List<int> lengths) => exportFrameCounts([
      for (final length in lengths)
        Clip(file: '/a.mp4', start: 7, end: 7 + length),
    ]);

    test('偶數長度：剛好一半', () {
      expect(counts([180, 180, 150]), [90, 90, 75]);
    });

    test('奇數長度很多段：誤差不累加，總長最多差半格', () {
      final lengths = List.filled(11, 61); // 共 671 格
      final result = counts(lengths);
      expect(result.fold(0, (a, b) => a + b), 336);
      expect(result.every((n) => n == 30 || n == 31), isTrue);
    });

    test('超短的段至少 1 格，後面的段補回來', () {
      final result = counts([1, 1, 1, 1, 600]);
      expect(result.take(4), everyElement(1));
      expect(result.fold(0, (a, b) => a + b), 302);
    });

    test('指令用分到的格數切影像和聲音', () {
      final graph = valueOf(
        buildMany([('/a.mp4', 0, 61, true), ('/b.mp4', 0, 61, false)]),
        '-filter_complex',
      ).split(';');
      expect(graph[0], contains('trim=end_frame=31,'));
      expect(graph[1], contains('atrim=end_sample=49600,'));
      expect(graph[2], contains('trim=end_frame=30,'));
      expect(graph[3], contains('atrim=end_sample=48000'));
    });
  });

  group('G. 匯出畫面大小', () {
    test('49. 只有一段 1080p：跟它一樣', () {
      expect(exportCanvas([size(1920, 1080)]), const ExportCanvas(1920, 1080));
      expect(exportCanvas([size(1080, 1920)]), const ExportCanvas(1080, 1920));
    });

    test('50. 方向跟第一段', () {
      expect(
        exportCanvas([size(1080, 1920), size(1920, 1080)]),
        const ExportCanvas(1080, 1920),
      );
      expect(
        exportCanvas([size(1920, 1080), size(1080, 1920)]),
        const ExportCanvas(1920, 1080),
      );
    });

    test('51. 720p＋1080p：1080p（第一段是 720p 也一樣）', () {
      expect(
        exportCanvas([size(1280, 720), size(1920, 1080)]),
        const ExportCanvas(1920, 1080),
      );
    });

    test('52. 全部 720p：720p，不放大', () {
      expect(
        exportCanvas([size(1280, 720), size(720, 1280)]),
        const ExportCanvas(1280, 720),
      );
    });

    test('53. 1080p＋4K：1080p', () {
      expect(
        exportCanvas([size(3840, 2160), size(1920, 1080)]),
        const ExportCanvas(1920, 1080),
      );
    });

    test('54. 全部 4K：4K', () {
      expect(
        exportCanvas([size(3840, 2160), size(2160, 3840)]),
        const ExportCanvas(3840, 2160),
      );
    });

    test('55. 比例跟第一段（不是 16:9 也照比例）', () {
      // 4:3 的 1440×1080
      expect(
        exportCanvas([size(1440, 1080), size(1920, 1080)]),
        const ExportCanvas(1440, 1080),
      );
      // 正方形第一段：正方形
      expect(
        exportCanvas([size(1080, 1080), size(1920, 1080)]),
        const ExportCanvas(1080, 1080),
      );
      // 第一段 960×540，另一段 1080p：放大到 1080 短邊，長邊照比例
      expect(
        exportCanvas([size(960, 540), size(1920, 1080)]),
        const ExportCanvas(1920, 1080),
      );
    });

    test('56. 奇數寬高變成偶數', () {
      final canvas = exportCanvas([size(853, 479)]);
      expect(canvas.width.isEven && canvas.height.isEven, isTrue);
      expect(canvas, const ExportCanvas(852, 478));
    });

    test('57. 沒有片段或寬高不對：報錯', () {
      expectArgError(() => exportCanvas([]), ['沒有片段']);
      expectArgError(() => exportCanvas([size(0, 1080)]), ['寬高']);
    });
  });
}
