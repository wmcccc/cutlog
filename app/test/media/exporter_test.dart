import 'package:app/logic/timestamp.dart';

import 'dart:async';
import 'dart:io';

import 'package:app/logic/clip.dart';
import 'package:app/logic/export_command.dart';
import 'package:app/logic/text_item.dart';
import 'package:app/media/exporter.dart';
import 'package:app/media/media_runner.dart';
import 'package:app/media/text_png.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_media_runner.dart';

/// 一個測試用的小世界：真的暫存資料夾 + 假的 FFmpeg。
class Harness {
  Harness({
    FfmpegScript? ffmpeg,
    String? sourceJson,
    String Function(bool software)? outputJson,
    this.onOutputProbe,
    String? source,
    TextPngWriter? textWriter,
    String? Function(String font)? fontProblem,
  }) : _customFfmpeg = ffmpeg {
    root = Directory.systemTemp.createTempSync('cutlog_test_');
    Directory('${root.path}/src').createSync();
    src = source ?? '${root.path}/src/a.mp4';
    if (source == null) File(src).writeAsStringSync('source video');
    base = '${root.path}/out';
    Directory(base).createSync();
    this.sourceJson = sourceJson ?? probeJson();
    this.outputJson = outputJson ?? ((_) => outJson());
    runner = FakeMediaRunner(onFfmpeg: _ffmpeg, onProbe: _probe);
    exporter = Exporter(
      runner,
      writeText: textWriter ?? _fakeTextWriter,
      fontProblem: fontProblem ?? (_) => null,
    );
    clip = Clip(file: src, start: 60, end: 300);
    harnesses.add(this);
  }

  late final Directory root;
  late final String src;
  late final String base;
  late final String sourceJson;
  late final String Function(bool software) outputJson;
  late final FakeMediaRunner runner;
  late final Exporter exporter;
  late Clip clip;
  final FfmpegScript? _customFfmpeg;
  final void Function(String path)? onOutputProbe;

  final List<String> events = [];
  bool lastSoftware = false;

  String get cutlogDir => '$base/cutlog';
  String get finalPath => '$cutlogDir/out.mp4';
  String get tmpPath => Exporter.tempPathFor(finalPath);

  /// 另外幾支原片：路徑 → ffprobe 的輸出。
  final Map<String, String> others = {};

  /// 再放一支原片進來。
  String addSource(String name, [String? json]) {
    final path = '${root.path}/src/$name';
    File(path).writeAsStringSync('another video');
    others[path] = json ?? probeJson();
    return path;
  }

  /// 假的畫圖：記下收到什麼，在指定路徑寫一個小檔。
  final List<({String text, double scale, String path})> written = [];

  Future<void> _fakeTextWriter(
    String text,
    TextLook look, {
    required double scale,
    required String path,
  }) async {
    written.add((text: text, scale: scale, path: path));
    File(path).writeAsBytesSync([1, 2, 3]);
  }

  Future<ExportResult> export({
    Clip? clip,
    List<Clip>? clips,
    List<TextItem> texts = const [],
    List<TimestampCue> stamps = const [],
    TextLook stampLook = defaultTimestampLook,
    String fileName = 'out.mp4',
  }) => exporter.export(
    clips ?? [clip ?? this.clip],
    texts: texts,
    stamps: stamps,
    stampLook: stampLook,
    baseDirectory: base,
    fileName: fileName,
  );

  /// 預設的假 FFmpeg：在輸出路徑寫出一個不是空的檔案，回報成功。
  Future<MediaResult> writeFileAndSucceed(List<String> args) async {
    File(args.last).writeAsStringSync('video data');
    return okResult(args);
  }

  Future<MediaResult> _ffmpeg(List<String> args, FakeJobControl control) {
    events.add('ffmpeg');
    lastSoftware = args.contains('libx264');
    final custom = _customFfmpeg;
    if (custom != null) return custom(args, control);
    return writeFileAndSucceed(args);
  }

  MediaResult _probe(List<String> args) {
    final path = args.last;
    if (path == src || others.containsKey(path)) {
      events.add('probe:source');
      return okResult(args, others[path] ?? sourceJson);
    }
    events.add('probe:output');
    onOutputProbe?.call(path);
    return okResult(args, outputJson(lastSoftware));
  }
}

/// 匯出成品的 ffprobe 輸出：固定 30fps。預設是 [Harness.clip] 的 4 秒。
String outJson({
  String duration = '4.000000',
  int width = 1920,
  int height = 1080,
  String fps = '30/1',
  bool video = true,
  bool audio = true,
  String bitRate = '16000000',
}) => probeJson(
  duration: duration,
  width: width,
  height: height,
  avgFrameRate: fps,
  rFrameRate: fps,
  video: video,
  audio: audio,
  bitRate: bitRate,
);

final List<Harness> harnesses = [];

bool get runningAsRoot =>
    Process.runSync('id', ['-u']).stdout.toString().trim() == '0';

Future<void> waitUntil(bool Function() condition) async {
  for (var i = 0; i < 600 && !condition(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  expect(condition(), isTrue, reason: '等太久，條件一直沒成立');
}

Future<void> expectExportError(
  Future<Object?> future,
  List<String> keywords,
) async {
  await expectLater(
    future,
    throwsA(
      isA<ExportException>().having(
        (e) => e.message,
        'message',
        allOf([for (final keyword in keywords) contains(keyword)]),
      ),
    ),
  );
}

/// 硬體編碼失敗（並留下半成品），x264 照常成功的腳本。
Future<MediaResult> hardwareFailsScript(
  List<String> args,
  FakeJobControl control,
) async {
  if (!args.contains('libx264')) {
    File(args.last).writeAsStringSync('half');
    return failedResult(args, output: 'HW boom');
  }
  File(args.last).writeAsStringSync('video data');
  return okResult(args);
}

void main() {
  tearDown(() {
    for (final harness in harnesses) {
      if (harness.root.existsSync()) {
        Process.runSync('chmod', ['-R', 'u+rwx', harness.root.path]);
        harness.root.deleteSync(recursive: true);
      }
    }
    harnesses.clear();
  });

  group('A. 開始前的檢查：不通過就不執行 FFmpeg', () {
    test('1. 原片不存在：報錯，附路徑', () async {
      final h = Harness();
      File(h.src).deleteSync();
      await expectExportError(h.export(), [h.src, '不存在']);
      expect(h.runner.ffmpegCalls, isEmpty);
      expect(h.runner.probeCalls, isEmpty);
    });

    test('2. 原片其實是資料夾：報錯', () async {
      final h = Harness();
      File(h.src).deleteSync();
      Directory(h.src).createSync();
      await expectExportError(h.export(), [h.src, '資料夾']);
      expect(h.runner.ffmpegCalls, isEmpty);
    });

    test('3. 上層資料夾不存在：報錯，也不會一路往上建', () async {
      final h = Harness();
      Directory(h.base).deleteSync();
      await expectExportError(h.export(), [h.base, '不存在']);
      expect(Directory(h.base).existsSync(), isFalse);
      expect(h.runner.ffmpegCalls, isEmpty);
    });

    test('4. 上層資料夾其實是檔案：報錯', () async {
      final h = Harness();
      Directory(h.base).deleteSync();
      File(h.base).writeAsStringSync('x');
      await expectExportError(h.export(), [h.base]);
      expect(h.runner.ffmpegCalls, isEmpty);
    });

    test('5. cutlog 資料夾不存在：自動建立', () async {
      final h = Harness();
      expect(Directory(h.cutlogDir).existsSync(), isFalse);
      await h.export();
      expect(Directory(h.cutlogDir).existsSync(), isTrue);
    });

    test('6. cutlog 資料夾已存在：不報錯，裡面原本的檔案不動', () async {
      final h = Harness();
      Directory(h.cutlogDir).createSync();
      File('${h.cutlogDir}/keep.mp4').writeAsStringSync('mine');
      await h.export();
      expect(File('${h.cutlogDir}/keep.mp4').readAsStringSync(), 'mine');
    });

    test('7. cutlog 的位置被一個檔案佔住：報錯，不動那個檔案', () async {
      final h = Harness();
      File(h.cutlogDir).writeAsStringSync('im a file');
      await expectExportError(h.export(), [h.cutlogDir]);
      expect(File(h.cutlogDir).readAsStringSync(), 'im a file');
      expect(h.runner.ffmpegCalls, isEmpty);
    });

    test('8. 輸出檔已存在：報錯，不執行 FFmpeg，原檔不變', () async {
      final h = Harness();
      Directory(h.cutlogDir).createSync();
      File(h.finalPath).writeAsStringSync('precious');
      await expectExportError(h.export(), [h.finalPath, '已存在']);
      expect(File(h.finalPath).readAsStringSync(), 'precious');
      expect(h.runner.ffmpegCalls, isEmpty);
    });

    test('9. 輸出檔的位置是一個資料夾：報錯', () async {
      final h = Harness();
      Directory(h.finalPath).createSync(recursive: true);
      await expectExportError(h.export(), [h.finalPath]);
      expect(Directory(h.finalPath).existsSync(), isTrue);
      expect(h.runner.ffmpegCalls, isEmpty);
    });

    test('10. 檔名不合法：ArgumentError，什麼都不做', () async {
      final h = Harness();
      final bad = [
        '',
        '  ',
        'a/b.mp4',
        r'a\b.mp4',
        '../a.mp4',
        '..',
        '.mp4',
        'a.txt',
        'a',
        'a\u0000.mp4',
        'a.cutlog-tmp.mp4', // 保留給暫存檔用
      ];
      for (final name in bad) {
        await expectLater(
          h.export(fileName: name),
          throwsA(isA<ArgumentError>()),
          reason: '檔名 "$name"',
        );
      }
      expect(h.runner.ffmpegCalls, isEmpty);
      expect(h.runner.probeCalls, isEmpty);
      expect(Directory(h.cutlogDir).existsSync(), isFalse);
    });

    test('相簿位置：不用「檔案存不存在」檢查，ffprobe、FFmpeg 都拿到相簿位置', () async {
      const uri = 'content://media/picker/1';
      final h = Harness(source: uri);

      await h.export();

      expect(h.events.first, 'probe:source');
      expect(h.runner.probeCalls.first.last, uri);
      final args = h.runner.ffmpegCalls.single;
      expect(args[args.indexOf('-i') + 1], uri);
    });

    test('11. 上層資料夾不是絕對路徑：ArgumentError', () async {
      final h = Harness();
      await expectLater(
        h.exporter.export([h.clip], baseDirectory: 'out', fileName: 'o.mp4'),
        throwsA(isA<ArgumentError>()),
      );
      await expectLater(
        h.exporter.export([h.clip], baseDirectory: '', fileName: 'o.mp4'),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('67. 點開頭的檔名：匯出時就擋掉（相簿看不到），說明原因，什麼都不做', () async {
      final h = Harness();
      for (final name in ['.hidden.mp4', '..a.mp4', '.中文.mp4', '. a.mp4']) {
        await expectLater(
          h.export(fileName: name),
          throwsA(
            isA<ArgumentError>().having(
              (e) => e.message.toString(),
              'message',
              allOf(contains('點開頭'), contains(name)),
            ),
          ),
          reason: '檔名 "$name"',
        );
      }
      expect(h.runner.ffmpegCalls, isEmpty);
      expect(h.runner.probeCalls, isEmpty);
      expect(Directory(h.cutlogDir).existsSync(), isFalse);
    });

    test('69. 副檔名不是小寫（.MP4 存不進相簿）：匯出時就擋掉，說明原因，什麼都不做', () async {
      final h = Harness();
      for (final name in ['a.MP4', 'a.Mp4', 'a.mP4', '影片.MP4']) {
        await expectLater(
          h.export(fileName: name),
          throwsA(
            isA<ArgumentError>().having(
              (e) => e.message.toString(),
              'message',
              allOf(contains('小寫'), contains(name)),
            ),
          ),
          reason: '檔名 "$name"',
        );
      }
      expect(h.runner.ffmpegCalls, isEmpty);
      expect(h.runner.probeCalls, isEmpty);
      expect(Directory(h.cutlogDir).existsSync(), isFalse);
    });

    test('70. 檔名本身有大寫、副檔名小寫：照常匯出', () async {
      final h = Harness();
      final result = await h.export(fileName: 'OUT.mp4');
      expect(File(result.outputPath).existsSync(), isTrue);
    });

    test('68. 點在中間、或開頭是空白再接點：照常匯出', () async {
      for (final name in ['我的.影片.mp4', 'a..b.mp4', ' .a.mp4']) {
        final h = Harness();
        final result = await h.export(fileName: name);
        expect(result.outputPath, '${h.cutlogDir}/$name', reason: name);
        expect(File(result.outputPath).existsSync(), isTrue, reason: name);
      }
    });

    test('12. 剪點超過影片長度：ClipException，不執行 FFmpeg', () async {
      final h = Harness(); // 影片 864 格
      await expectLater(
        h.export(clip: Clip(file: h.src, start: 0, end: 865)),
        throwsA(isA<ClipException>()),
      );
      expect(h.runner.ffmpegCalls, isEmpty);
    });

    test('13. 讀原片資訊失敗（位元率 N/A）：說是第幾段，附完整原因', () async {
      final h = Harness(sourceJson: probeJson(bitRate: 'N/A'));
      await expectExportError(h.export(), ['第 1 段', 'N/A', h.src]);
      expect(h.runner.ffmpegCalls, isEmpty);
    });

    test('71. 好幾段打不開：全部列出第幾段，不匯出', () async {
      final h = Harness();
      final gone = '${h.root.path}/src/gone.mp4';
      final bad = h.addSource('bad.mp4', probeJson(video: false));
      Object? error;
      try {
        await h.export(
          clips: [
            h.clip,
            Clip(file: gone, start: 0, end: 60),
            h.clip,
            Clip(file: bad, start: 0, end: 60),
            Clip(file: gone, start: 60, end: 120),
          ],
        );
      } on ExportException catch (e) {
        error = e;
      }
      final message = '$error';
      expect(message, contains('第 2 段'));
      expect(message, contains('第 4 段'));
      expect(message, contains('第 5 段'));
      expect(message, isNot(contains('第 1 段')));
      expect(message, isNot(contains('第 3 段')));
      expect(message, contains(gone));
      expect(message, contains('影像串流'));
      expect(h.runner.ffmpegCalls, isEmpty);
    });

    test('72. 時間軸沒有片段：報錯', () async {
      final h = Harness();
      await expectExportError(h.export(clips: []), ['沒有片段']);
      expect(h.runner.ffmpegCalls, isEmpty);
    });

    test('73. 讀資訊途中取消：不執行 FFmpeg', () async {
      final h = Harness();
      final done = expectLater(
        h.export(),
        throwsA(isA<ExportCancelledException>()),
      );
      await h.exporter.cancel();
      await done;
      expect(h.runner.ffmpegCalls, isEmpty);
    });

    test('14. 前置檢查失敗後，cutlog 裡不會留下任何暫存檔', () async {
      final h = Harness();
      await expectLater(
        h.export(clip: Clip(file: h.src, start: 0, end: 9999)),
        throwsA(isA<ClipException>()),
      );
      final dir = Directory(h.cutlogDir);
      if (dir.existsSync()) expect(dir.listSync(), isEmpty);
    });
  });

  group('B. 正常匯出（硬體編碼）', () {
    test('15. 成功：回傳正式路徑和硬體編碼，暫存檔不見了', () async {
      final h = Harness();
      final result = await h.export();
      expect(result.outputPath, h.finalPath);
      expect(result.encoderUsed, Encoder.hardware);
      expect(result.hardwareFailure, isNull);
      expect(File(h.finalPath).existsSync(), isTrue);
      expect(File(h.tmpPath).existsSync(), isFalse);
      expect(File(h.finalPath).readAsStringSync(), 'video data');
    });

    test('16. 步驟順序：先讀原片，再匯出，再驗證輸出', () async {
      final h = Harness();
      await h.export();
      expect(h.events, ['probe:source', 'ffmpeg', 'probe:output']);
    });

    test('17. FFmpeg 寫的是暫存檔，指令跟邏輯層組出來的一樣，位元率用原片的', () async {
      final h = Harness();
      await h.export();
      expect(h.runner.ffmpegCalls, hasLength(1));
      expect(
        h.runner.ffmpegCalls.single,
        buildExportArguments(
          [ExportSource(clip: h.clip, videoLength: 864, hasAudio: true)],
          canvas: const ExportCanvas(1920, 1080),
          bitrate: 16000000,
          outputPath: h.tmpPath,
          encoder: Encoder.hardware,
        ),
      );
      expect(h.tmpPath, endsWith('.cutlog-tmp.mp4'));
      expect(h.runner.ffmpegCalls.single.last, h.tmpPath);
    });

    test('74. 多段混合：每支原片只讀一次；方向跟第一段、位元率用最大的、'
        '沒聲音的段標記出來', () async {
      final h = Harness(
        sourceJson: probeJson(displayMatrixRotation: -90), // 直拍
        outputJson: (_) =>
            outJson(duration: '9.000000', width: 1080, height: 1920),
      );
      final silent = h.addSource(
        'silent.mp4',
        probeJson(audio: false, bitRate: '20000000', width: 1280, height: 720),
      );
      final clips = [
        h.clip, // 4 秒
        Clip(file: silent, start: 0, end: 180), // 3 秒
        Clip(file: h.src, start: 0, end: 120), // 2 秒
      ];

      final result = await h.export(clips: clips);

      expect(result.encoderUsed, Encoder.hardware);
      expect(h.events.where((e) => e == 'probe:source'), hasLength(2));
      expect(
        h.runner.ffmpegCalls.single,
        buildExportArguments(
          [
            ExportSource(clip: clips[0], videoLength: 864, hasAudio: true),
            ExportSource(clip: clips[1], videoLength: 864, hasAudio: false),
            ExportSource(clip: clips[2], videoLength: 864, hasAudio: true),
          ],
          canvas: const ExportCanvas(1080, 1920),
          bitrate: 20000000,
          outputPath: h.tmpPath,
        ),
      );
    });

    test('GIF 沒有位元率：整條只有 GIF 用預設值；沒有聲音那段放靜音', () async {
      final h = Harness(
        sourceJson: gifProbeJson(),
        outputJson: (_) =>
            outJson(duration: '0.700000', width: 320, height: 240),
      );
      final clip = Clip(file: h.src, start: 0, end: 42);

      final result = await h.export(clip: clip);

      expect(result.encoderUsed, Encoder.hardware);
      expect(
        h.runner.ffmpegCalls.single,
        buildExportArguments(
          [
            ExportSource(
              clip: clip,
              videoLength: 42,
              hasAudio: false,
              flattenOnBlack: true, // GIF：透明處疊黑底
            ),
          ],
          canvas: const ExportCanvas(320, 240),
          bitrate: defaultBitrate,
          outputPath: h.tmpPath,
        ),
      );
    });

    test('GIF 接在影片後面：位元率只看有位元率的影片，GIF 不拉低也不拉高', () async {
      final h = Harness(
        outputJson: (_) =>
            outJson(duration: '4.700000', width: 1920, height: 1080), // 4 + 0.7
      );
      final gif = h.addSource('b.gif', gifProbeJson());
      final clips = [
        h.clip, // 4 秒，16 Mbps
        Clip(file: gif, start: 0, end: 42),
      ];

      await h.export(clips: clips);

      final args = h.runner.ffmpegCalls.single;
      expect(args[args.indexOf('-b:v') + 1], '16000000');
    });

    test('18. 驗證輸出時，暫存檔在、正式檔還不在', () async {
      late bool tmpExists;
      late bool finalExists;
      late Harness h;
      h = Harness(
        onOutputProbe: (path) {
          expect(path, h.tmpPath, reason: '驗證的是暫存檔');
          tmpExists = File(h.tmpPath).existsSync();
          finalExists = File(h.finalPath).existsSync();
        },
      );
      await h.export();
      expect(tmpExists, isTrue);
      expect(finalExists, isFalse);
    });

    test('19. 檔名有中文、空格、引號：照常匯出', () async {
      final h = Harness();
      const name = '我的 "影片" 1.mp4';
      final result = await h.export(fileName: name);
      expect(result.outputPath, '${h.cutlogDir}/$name');
      expect(File(result.outputPath).existsSync(), isTrue);
      expect(
        h.runner.ffmpegCalls.single.last,
        Exporter.tempPathFor(result.outputPath),
      );
    });

    test('20. 原片不被改動', () async {
      final h = Harness();
      await h.export();
      expect(File(h.src).readAsStringSync(), 'source video');
    });

    test('21. 殘留的同名暫存檔：開始前先刪掉', () async {
      late bool leftoverGoneAtStart;
      late Harness h;
      h = Harness(
        ffmpeg: (args, control) async {
          leftoverGoneAtStart = !File(args.last).existsSync();
          File(args.last).writeAsStringSync('video data');
          return okResult(args);
        },
      );
      Directory(h.cutlogDir).createSync();
      File(h.tmpPath).writeAsStringSync('from last crash');
      await h.export();
      expect(leftoverGoneAtStart, isTrue);
      expect(File(h.finalPath).readAsStringSync(), 'video data');
    });

    test('22. 結束後可以再匯出另一個檔名', () async {
      final h = Harness();
      await h.export(fileName: 'one.mp4');
      await h.export(fileName: 'two.mp4');
      expect(File('${h.cutlogDir}/one.mp4').existsSync(), isTrue);
      expect(File('${h.cutlogDir}/two.mp4').existsSync(), isTrue);
    });

    test('23. FFmpeg 套件自己丟例外：包成 ExportException，不改用 x264，暫存檔清掉', () async {
      final h = Harness(
        ffmpeg: (args, control) async {
          File(args.last).writeAsStringSync('half');
          throw StateError('套件壞了');
        },
      );
      await expectExportError(h.export(), ['套件壞了']);
      expect(h.runner.ffmpegCalls, hasLength(1));
      expect(File(h.tmpPath).existsSync(), isFalse);
      expect(File(h.finalPath).existsSync(), isFalse);
    });
  });

  group('C. 硬體編碼失敗：改用 x264', () {
    test('24. 硬體失敗、x264 成功：回傳 x264，附硬體失敗的完整錯誤', () async {
      final h = Harness(ffmpeg: hardwareFailsScript);
      final result = await h.export();
      expect(result.encoderUsed, Encoder.software);
      expect(result.hardwareFailure, contains('HW boom'));
      expect(result.hardwareFailure, contains('h264_mediacodec'));
      expect(File(h.finalPath).readAsStringSync(), 'video data');
      expect(File(h.tmpPath).existsSync(), isFalse);
    });

    test('25. 第二次用 x264 指令，輸出路徑還是同一個暫存檔', () async {
      final h = Harness(ffmpeg: hardwareFailsScript);
      await h.export();
      expect(h.runner.ffmpegCalls, hasLength(2));
      expect(
        h.runner.ffmpegCalls[1],
        buildExportArguments(
          [ExportSource(clip: h.clip, videoLength: 864, hasAudio: true)],
          canvas: const ExportCanvas(1920, 1080),
          bitrate: 16000000,
          outputPath: h.tmpPath,
          encoder: Encoder.software,
        ),
      );
    });

    test('26. 重跑之前，硬體留下的半成品已經刪掉', () async {
      var halfFileGoneAtRetry = false;
      final h = Harness(
        ffmpeg: (args, control) async {
          if (args.contains('libx264')) {
            halfFileGoneAtRetry = !File(args.last).existsSync();
            File(args.last).writeAsStringSync('video data');
            return okResult(args);
          }
          File(args.last).writeAsStringSync('half');
          return failedResult(args, output: 'HW boom');
        },
      );
      await h.export();
      expect(halfFileGoneAtRetry, isTrue);
    });

    test('27. 硬體失敗但根本沒留下檔案：照樣改用 x264，不因為刪不到檔案而出錯', () async {
      final h = Harness(
        ffmpeg: (args, control) async {
          if (args.contains('libx264')) {
            File(args.last).writeAsStringSync('video data');
            return okResult(args);
          }
          return failedResult(args, output: 'HW boom');
        },
      );
      final result = await h.export();
      expect(result.encoderUsed, Encoder.software);
    });

    test('28. 兩次都失敗：ExportException 有兩份完整錯誤，沒有任何殘留', () async {
      final h = Harness(
        ffmpeg: (args, control) async {
          File(args.last).writeAsStringSync('half');
          return failedResult(
            args,
            output: args.contains('libx264') ? 'SW boom' : 'HW boom',
          );
        },
      );
      await expectExportError(h.export(), [
        'HW boom',
        'SW boom',
        'h264_mediacodec',
        'libx264',
      ]);
      expect(File(h.tmpPath).existsSync(), isFalse);
      expect(File(h.finalPath).existsSync(), isFalse);
      expect(h.runner.ffmpegCalls, hasLength(2));
    });

    test('29. 只失敗一次就不會重跑第三次', () async {
      final h = Harness(ffmpeg: hardwareFailsScript);
      await h.export();
      expect(h.runner.ffmpegCalls, hasLength(2));
    });

    test('30. 硬體失敗時，其他不相干的檔案（含別的暫存檔）不被刪', () async {
      final h = Harness(ffmpeg: hardwareFailsScript);
      Directory(h.cutlogDir).createSync();
      File('${h.cutlogDir}/keep.mp4').writeAsStringSync('mine');
      File('${h.cutlogDir}/other.cutlog-tmp.mp4').writeAsStringSync('other');
      await h.export();
      expect(File('${h.cutlogDir}/keep.mp4').readAsStringSync(), 'mine');
      expect(
        File('${h.cutlogDir}/other.cutlog-tmp.mp4').readAsStringSync(),
        'other',
      );
    });

    test('31. 刪不掉半成品：兩個錯誤都報，不再重跑', () async {
      late Harness h;
      h = Harness(
        ffmpeg: (args, control) async {
          File(args.last).writeAsStringSync('half');
          // 讓 cutlog 資料夾變成唯讀，這樣就刪不掉裡面的檔案
          Process.runSync('chmod', ['u-w', h.cutlogDir]);
          return failedResult(args, output: 'HW boom');
        },
      );
      await expectExportError(h.export(), ['HW boom', '刪', h.tmpPath]);
      expect(h.runner.ffmpegCalls, hasLength(1));
    }, skip: runningAsRoot ? 'root 不受唯讀限制' : false);
  });

  group('D. 驗證輸出檔：沒通過就當失敗', () {
    /// 硬體那輪的輸出有問題、x264 那輪正常。
    Harness badHardwareOutput({
      String? hardwareJson,
      String? softwareJson, // x264 那輪的輸出
      String? sourceJson,
      bool createFile = true,
      String fileContent = 'video data',
    }) {
      return Harness(
        sourceJson: sourceJson,
        ffmpeg: (args, control) async {
          if (args.contains('libx264') || createFile) {
            File(args.last).writeAsStringSync(
              args.contains('libx264') ? 'video data' : fileContent,
            );
          }
          return okResult(args);
        },
        outputJson: (software) => software
            ? (softwareJson ?? outJson())
            : (hardwareJson ?? outJson()),
      );
    }

    test('32. FFmpeg 說成功但沒產生檔案：視為失敗，改用 x264', () async {
      final h = badHardwareOutput(createFile: false);
      final result = await h.export();
      expect(result.encoderUsed, Encoder.software);
      expect(result.hardwareFailure, contains('沒有產生'));
    });

    test('33. 輸出檔是空的（0 位元組）：視為失敗，改用 x264', () async {
      final h = badHardwareOutput(fileContent: '');
      final result = await h.export();
      expect(result.encoderUsed, Encoder.software);
      expect(result.hardwareFailure, contains('空'));
    });

    test('34. 輸出檔沒有影像串流：視為失敗，改用 x264', () async {
      final h = badHardwareOutput(hardwareJson: outJson(video: false));
      final result = await h.export();
      expect(result.encoderUsed, Encoder.software);
      expect(result.hardwareFailure, contains('影像串流'));
    });

    test('35. 長度差太多（要 4 秒，得到 5 秒）：視為失敗', () async {
      final h = badHardwareOutput(hardwareJson: outJson(duration: '5.000000'));
      final result = await h.export();
      expect(result.encoderUsed, Encoder.software);
      expect(result.hardwareFailure, contains('長度'));
    });

    test('36. 長度誤差在 1 格（1/30 秒）內通過、超過就失敗', () async {
      final within = badHardwareOutput(
        hardwareJson: outJson(duration: '4.033333'),
      );
      expect((await within.export()).encoderUsed, Encoder.hardware);

      final beyond = badHardwareOutput(
        hardwareJson: outJson(duration: '4.066667'), // 2 格
      );
      expect((await beyond.export()).encoderUsed, Encoder.software);
    });

    test('36b. 多段的長度是各段相加：只做出第一段會被擋下', () async {
      final h = badHardwareOutput(
        hardwareJson: outJson(), // 4 秒
        softwareJson: outJson(duration: '6.000000'),
      );
      final result = await h.export(
        clips: [
          h.clip,
          Clip(file: h.src, start: 0, end: 120),
        ],
      );
      expect(result.encoderUsed, Encoder.software);
      expect(result.hardwareFailure, contains('長度'));
    });

    test('37. 解析度不是預定的大小：視為失敗', () async {
      final h = badHardwareOutput(
        hardwareJson: outJson(width: 1280, height: 720),
      );
      final result = await h.export();
      expect(result.encoderUsed, Encoder.software);
      expect(result.hardwareFailure, contains('解析度'));
    });

    test('38. 直拍：輸出把畫面轉正（1080×1920、旋轉 0）算通過', () async {
      final h = badHardwareOutput(
        sourceJson: probeJson(displayMatrixRotation: -90),
        hardwareJson: outJson(width: 1080, height: 1920),
      );
      expect((await h.export()).encoderUsed, Encoder.hardware);
    });

    test('39. 直拍：輸出的畫面方向沒轉正（1920×1080、旋轉 0）：視為失敗', () async {
      final h = badHardwareOutput(
        sourceJson: probeJson(displayMatrixRotation: -90),
        softwareJson: outJson(width: 1080, height: 1920),
        hardwareJson: outJson(),
      );
      final result = await h.export();
      expect(result.encoderUsed, Encoder.software);
      expect(result.hardwareFailure, contains('解析度'));
    });

    test('40. 幀率不是 30：視為失敗', () async {
      final h = badHardwareOutput(hardwareJson: outJson(fps: '60/1'));
      final result = await h.export();
      expect(result.encoderUsed, Encoder.software);
      expect(result.hardwareFailure, contains('幀率'));
    });

    test('41. 輸出沒有音軌：視為失敗', () async {
      final h = badHardwareOutput(hardwareJson: outJson(audio: false));
      final result = await h.export();
      expect(result.encoderUsed, Encoder.software);
      expect(result.hardwareFailure, contains('音軌'));
    });

    test('42. 原片沒有聲音：輸出仍然要有（靜音的）音軌', () async {
      final h = badHardwareOutput(
        sourceJson: probeJson(audio: false),
        hardwareJson: outJson(audio: false),
        softwareJson: outJson(),
      );
      expect((await h.export()).encoderUsed, Encoder.software);
    });

    test('43. x264 的輸出也沒通過：ExportException 兩份原因都有，沒有殘留', () async {
      final h = Harness(
        outputJson: (software) =>
            software ? outJson(duration: '9.000000') : outJson(video: false),
      );
      await expectExportError(h.export(), ['影像串流', '長度', 'libx264']);
      expect(File(h.tmpPath).existsSync(), isFalse);
      expect(File(h.finalPath).existsSync(), isFalse);
    });

    test('44. 輸出的位元率跟原片不同：不檢查（只比長度、解析度、幀率、音軌）', () async {
      final h = Harness(outputJson: (_) => outJson(bitRate: '12345678'));
      expect((await h.export()).encoderUsed, Encoder.hardware);
    });
  });

  group('E. 取消', () {
    test('45. 硬體編碼途中取消：丟 ExportCancelledException，不改用 x264，暫存檔清掉', () async {
      final h = Harness(
        ffmpeg: (args, control) async {
          File(args.last).writeAsStringSync('half');
          await control.cancelSignal;
          return cancelledResult(args);
        },
      );
      final future = h.export();
      final expectation = expectLater(
        future,
        throwsA(isA<ExportCancelledException>()),
      );
      await waitUntil(() => h.runner.ffmpegCalls.isNotEmpty);
      await h.exporter.cancel();
      await expectation;
      expect(h.runner.ffmpegCalls, hasLength(1));
      expect(h.runner.cancelCalls, 1);
      expect(File(h.tmpPath).existsSync(), isFalse);
      expect(File(h.finalPath).existsSync(), isFalse);
    });

    test('46. x264 那一輪取消：一樣丟取消，暫存檔清掉', () async {
      final h = Harness(
        ffmpeg: (args, control) async {
          File(args.last).writeAsStringSync('half');
          if (!args.contains('libx264')) {
            return failedResult(args, output: 'HW boom');
          }
          await control.cancelSignal;
          return cancelledResult(args);
        },
      );
      final future = h.export();
      final expectation = expectLater(
        future,
        throwsA(isA<ExportCancelledException>()),
      );
      await waitUntil(() => h.runner.ffmpegCalls.length == 2);
      await h.exporter.cancel();
      await expectation;
      expect(File(h.tmpPath).existsSync(), isFalse);
    });

    test('47. 取消後，原本在 cutlog 的其他檔案不動', () async {
      final h = Harness(
        ffmpeg: (args, control) async {
          File(args.last).writeAsStringSync('half');
          await control.cancelSignal;
          return cancelledResult(args);
        },
      );
      Directory(h.cutlogDir).createSync();
      File('${h.cutlogDir}/keep.mp4').writeAsStringSync('mine');
      final expectation = expectLater(
        h.export(),
        throwsA(isA<ExportCancelledException>()),
      );
      await waitUntil(() => h.runner.ffmpegCalls.isNotEmpty);
      await h.exporter.cancel();
      await expectation;
      expect(File('${h.cutlogDir}/keep.mp4').readAsStringSync(), 'mine');
    });

    test('48. 沒有匯出時取消、連按兩次取消：都不出錯', () async {
      final h = Harness();
      await h.exporter.cancel();
      await h.exporter.cancel();
      expect(h.runner.cancelCalls, 0);
    });

    test('49. 匯出已經完成後才取消：不出錯，檔案保留', () async {
      final h = Harness();
      await h.export();
      await h.exporter.cancel();
      expect(File(h.finalPath).readAsStringSync(), 'video data');
    });

    test('50. 取消來得太晚（FFmpeg 其實已完成）：照常成功，檔案不刪', () async {
      final h = Harness(
        ffmpeg: (args, control) async {
          await control.cancelSignal;
          File(args.last).writeAsStringSync('video data');
          return okResult(args);
        },
      );
      final future = h.export();
      await waitUntil(() => h.runner.ffmpegCalls.isNotEmpty);
      await h.exporter.cancel();
      final result = await future;
      expect(result.encoderUsed, Encoder.hardware);
      expect(File(h.finalPath).existsSync(), isTrue);
    });

    test('51. 取消之後可以再匯出', () async {
      var first = true;
      final h = Harness(
        ffmpeg: (args, control) async {
          if (first) {
            first = false;
            await control.cancelSignal;
            return cancelledResult(args);
          }
          File(args.last).writeAsStringSync('video data');
          return okResult(args);
        },
      );
      final expectation = expectLater(
        h.export(),
        throwsA(isA<ExportCancelledException>()),
      );
      await waitUntil(() => h.runner.ffmpegCalls.isNotEmpty);
      await h.exporter.cancel();
      await expectation;
      final result = await h.export();
      expect(File(result.outputPath).existsSync(), isTrue);
    });
  });

  group('E2. 改用 x264 之後出事：硬體的錯誤不能不見', () {
    Future<ExportCancelledException> cancelledFrom(
      Future<ExportResult> future,
    ) async {
      try {
        await future;
      } on ExportCancelledException catch (e) {
        return e;
      }
      fail('應該要丟 ExportCancelledException');
    }

    /// 硬體失敗，x264 照 [software] 做。
    FfmpegScript hardwareThen(FfmpegScript software) => (args, control) async {
      if (!args.contains('libx264')) {
        return failedResult(args, output: 'HW boom');
      }
      return software(args, control);
    };

    test('x264 途中取消：取消例外帶著硬體失敗原因', () async {
      final h = Harness(
        ffmpeg: hardwareThen((args, control) async {
          await control.cancelSignal;
          return cancelledResult(args);
        }),
      );
      final cancelled = cancelledFrom(h.export());
      await waitUntil(() => h.runner.ffmpegCalls.length == 2);
      await h.exporter.cancel();
      expect((await cancelled).hardwareFailure, contains('HW boom'));
    });

    test('硬體失敗後、x264 開始前取消：一樣帶著', () async {
      late Harness h;
      h = Harness(
        ffmpeg: (args, control) async {
          await control.cancelSignal;
          // 取消的同時硬體自己失敗了（不是回報取消）
          return failedResult(args, output: 'HW boom');
        },
      );
      final cancelled = cancelledFrom(h.export());
      await waitUntil(() => h.runner.ffmpegCalls.isNotEmpty);
      await h.exporter.cancel();
      // 取消要求之後的失敗算取消：沒有「硬體失敗原因」可帶
      expect((await cancelled).hardwareFailure, isNull);
    });

    test('硬體途中取消：沒有硬體失敗原因', () async {
      final h = Harness(
        ffmpeg: (args, control) async {
          await control.cancelSignal;
          return cancelledResult(args);
        },
      );
      final cancelled = cancelledFrom(h.export());
      await waitUntil(() => h.runner.ffmpegCalls.isNotEmpty);
      await h.exporter.cancel();
      expect((await cancelled).hardwareFailure, isNull);
    });

    test('x264 那輪 FFmpeg 丟例外：訊息兩邊都有', () async {
      final h = Harness(
        ffmpeg: hardwareThen((args, control) async => throw StateError('SW 炸')),
      );
      await expectExportError(h.export(), ['HW boom', 'SW 炸']);
    });

    test('x264 做完、改名前正式檔名被佔走：訊息有硬體原因', () async {
      late Harness h;
      h = Harness(
        ffmpeg: hardwareFailsScript,
        onOutputProbe: (_) => File(h.finalPath).writeAsStringSync('someone'),
      );
      await expectExportError(h.export(), ['HW boom', '已存在']);
      expect(File(h.finalPath).readAsStringSync(), 'someone');
    });

    test('硬體就成功、改名失敗：訊息沒有多出「硬體編碼」段落', () async {
      late Harness h;
      h = Harness(
        onOutputProbe: (_) => File(h.finalPath).writeAsStringSync('someone'),
      );
      await expectLater(
        h.export(),
        throwsA(
          isA<ExportException>().having(
            (e) => e.message,
            'message',
            isNot(contains('【硬體編碼】')),
          ),
        ),
      );
    });
  });

  group('F. 同時只能一個匯出', () {
    test('52. 第一個還在跑時，第二個直接報錯，不執行 FFmpeg', () async {
      final gate = Completer<void>();
      final h = Harness(
        ffmpeg: (args, control) async {
          await gate.future;
          File(args.last).writeAsStringSync('video data');
          return okResult(args);
        },
      );
      final first = h.export(fileName: 'one.mp4');
      await waitUntil(() => h.runner.ffmpegCalls.isNotEmpty);
      await expectExportError(h.export(fileName: 'two.mp4'), ['已經有匯出']);
      expect(h.runner.ffmpegCalls, hasLength(1));
      gate.complete();
      expect((await first).outputPath, endsWith('one.mp4'));
      expect(File('${h.cutlogDir}/two.mp4').existsSync(), isFalse);
    });

    test('53. 前置檢查失敗後，可以再匯出（鎖有放開）', () async {
      final h = Harness();
      // 前置檢查失敗：檔名不合法
      await expectLater(
        h.export(fileName: 'a.txt'),
        throwsA(isA<ArgumentError>()),
      );
      await h.export();
      expect(File(h.finalPath).existsSync(), isTrue);
    });

    test('54. 兩次都失敗的匯出之後，可以再匯出', () async {
      var fail = true;
      final h = Harness(
        ffmpeg: (args, control) async {
          if (fail) return failedResult(args, output: 'boom');
          File(args.last).writeAsStringSync('video data');
          return okResult(args);
        },
      );
      await expectExportError(h.export(), ['boom']);
      fail = false;
      await h.export();
      expect(File(h.finalPath).existsSync(), isTrue);
    });
  });

  group('G. 改名成正式檔的最後一步', () {
    test('55. 驗證完、改名前正式檔名被別人佔走：報錯，不覆蓋，暫存檔清掉', () async {
      late Harness h;
      h = Harness(
        onOutputProbe: (_) => File(h.finalPath).writeAsStringSync('someone'),
      );
      await expectExportError(h.export(), [h.finalPath, '已存在']);
      expect(File(h.finalPath).readAsStringSync(), 'someone');
      expect(File(h.tmpPath).existsSync(), isFalse);
    });

    test('56. 暫存檔在驗證和改名之間不見了：報錯', () async {
      late Harness h;
      h = Harness(onOutputProbe: (_) => File(h.tmpPath).deleteSync());
      await expectExportError(h.export(), [h.tmpPath]);
      expect(File(h.finalPath).existsSync(), isFalse);
    });
  });

  group('H. 暫存檔名', () {
    test('57. /a/b.mp4 變成 /a/b.cutlog-tmp.mp4', () {
      expect(Exporter.tempPathFor('/a/b.mp4'), '/a/b.cutlog-tmp.mp4');
    });

    test('58. 檔名有多個點、空格、中文', () {
      expect(Exporter.tempPathFor('/a/b.c.mp4'), '/a/b.c.cutlog-tmp.mp4');
      expect(Exporter.tempPathFor('/a b/我的.mp4'), '/a b/我的.cutlog-tmp.mp4');
    });

    test('59. 副檔名不是小寫：ArgumentError', () {
      expect(() => Exporter.tempPathFor('/a/B.MP4'), throwsArgumentError);
      expect(() => Exporter.tempPathFor('/a/b.Mp4'), throwsArgumentError);
    });

    test('60. 不是 .mp4、或本來就是暫存檔名：ArgumentError', () {
      expect(() => Exporter.tempPathFor('/a/b.txt'), throwsArgumentError);
      expect(() => Exporter.tempPathFor('/a/b'), throwsArgumentError);
      expect(
        () => Exporter.tempPathFor('/a/b.cutlog-tmp.mp4'),
        throwsArgumentError,
      );
    });

    test('61. 轉出來的暫存檔名，一定能通過邏輯層的輸出路徑檢查', () {
      final args = buildExportArguments(
        [
          const ExportSource(
            clip: Clip(file: '/a/in.mp4', start: 0, end: 60),
            videoLength: 600,
            hasAudio: true,
          ),
        ],
        canvas: const ExportCanvas(1920, 1080),
        bitrate: 1000,
        outputPath: Exporter.tempPathFor('/a/b.mp4'),
      );
      expect(args.last, '/a/b.cutlog-tmp.mp4');
    });
  });

  group('I. 開 app 時清掉殘留的暫存檔', () {
    Directory makeDir() {
      final dir = Directory.systemTemp.createTempSync('cutlog_cleanup_');
      addTearDown(() {
        Process.runSync('chmod', ['-R', 'u+rwx', dir.path]);
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      });
      return dir;
    }

    test('62. 只刪結尾是 .cutlog-tmp.mp4 的檔案', () async {
      final dir = makeDir();
      File('${dir.path}/a.cutlog-tmp.mp4').writeAsStringSync('x');
      File('${dir.path}/我的 b.cutlog-tmp.mp4').writeAsStringSync('x');
      File('${dir.path}/keep.mp4').writeAsStringSync('x');
      File('${dir.path}/notes.txt').writeAsStringSync('x');
      File('${dir.path}/c.cutlog-tmp.mp4.bak').writeAsStringSync('x');
      File('${dir.path}/cutlog-tmp.mp4').writeAsStringSync('x');
      final report = await Exporter.deleteLeftoverTempFiles(dir);
      expect(report.deleted, hasLength(2));
      expect(report.failures, isEmpty);
      final left = dir.listSync().map((e) => e.path.split('/').last).toSet();
      expect(left, {
        'keep.mp4',
        'notes.txt',
        'c.cutlog-tmp.mp4.bak',
        'cutlog-tmp.mp4',
      });
    });

    test('63. 名字像暫存檔的資料夾：不刪', () async {
      final dir = makeDir();
      Directory('${dir.path}/d.cutlog-tmp.mp4').createSync();
      final report = await Exporter.deleteLeftoverTempFiles(dir);
      expect(report.deleted, isEmpty);
      expect(Directory('${dir.path}/d.cutlog-tmp.mp4').existsSync(), isTrue);
    });

    test('64. 不進子資料夾', () async {
      final dir = makeDir();
      Directory('${dir.path}/sub').createSync();
      File('${dir.path}/sub/x.cutlog-tmp.mp4').writeAsStringSync('x');
      await Exporter.deleteLeftoverTempFiles(dir);
      expect(File('${dir.path}/sub/x.cutlog-tmp.mp4').existsSync(), isTrue);
    });

    test('65. 資料夾不存在、是空的：正常結束，什麼都沒刪', () async {
      final dir = makeDir();
      final missing = Directory('${dir.path}/nope');
      final a = await Exporter.deleteLeftoverTempFiles(missing);
      expect(a.deleted, isEmpty);
      expect(a.failures, isEmpty);
      final b = await Exporter.deleteLeftoverTempFiles(dir);
      expect(b.deleted, isEmpty);
      expect(missing.existsSync(), isFalse);
    });

    test('66. 刪不掉：不丟例外，記在 failures（含路徑）', () async {
      final dir = makeDir();
      File('${dir.path}/a.cutlog-tmp.mp4').writeAsStringSync('x');
      Process.runSync('chmod', ['u-w', dir.path]);
      final report = await Exporter.deleteLeftoverTempFiles(dir);
      expect(report.deleted, isEmpty);
      expect(report.failures, hasLength(1));
      expect(report.failures.single, contains('a.cutlog-tmp.mp4'));
    }, skip: runningAsRoot ? 'root 不受唯讀限制' : false);
  });
}
