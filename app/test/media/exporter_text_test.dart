// 匯出流程裡的文字（`docs/archive/04-text.md` 小項 3「流程」）：假 FFmpeg、假畫圖。
import 'dart:async';
import 'dart:io';

import 'package:app/logic/export_text.dart' show maxExportTexts;
import 'package:app/logic/text_item.dart';
import 'package:app/logic/timestamp.dart';
import 'package:app/media/exporter.dart';
import 'package:flutter_test/flutter_test.dart';

import 'exporter_test.dart'
    show Harness, expectExportError, harnesses, runningAsRoot, waitUntil;
import 'fake_media_runner.dart';

/// Harness 的片段是原片第 60～300 格（4 秒）：文字從那段的第 [offset] 格開始，長 [length] 格。
TextItem item(
  String text,
  int offset,
  int length, {
  TextLook look = const TextLook(),
  int track = 0,
}) => TextItem(
  text: text,
  clip: 0,
  from: 6000 + offset * 100,
  to: 6000 + (offset + length) * 100,
  track: track,
  look: look,
);

String textDir(Harness h) => '${h.base}/text-tmp';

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

  test('有文字：每句畫一張圖（照匯出畫面寬算大小），指令疊上去，結束後圖片和資料夾都刪掉', () async {
    final seenAtRun = <bool>[];
    late Harness h;
    h = Harness(
      ffmpeg: (args, control) async {
        seenAtRun.addAll([
          for (final w in h.written) File(w.path).existsSync(),
        ]);
        return h.writeFileAndSucceed(args);
      },
    );
    await h.export(texts: [item('第一句', 0, 60), item('第二句', 30, 60)]);

    expect([for (final w in h.written) w.text], ['第一句', '第二句']);
    // Harness 的原片是 1920×1080，匯出畫面寬 1920
    expect(h.written.first.scale, closeTo(1920 / 600, 1e-9));
    for (final w in h.written) {
      expect(w.path, startsWith('${textDir(h)}/'));
      expect(w.path, endsWith('.png'));
      expect(h.runner.ffmpegCalls.single, contains(w.path));
    }
    expect(seenAtRun, [true, true], reason: 'FFmpeg 跑的時候圖片都在');
    expect(Directory(textDir(h)).existsSync(), isFalse);
    expect(File(h.finalPath).existsSync(), isTrue);
  });

  test('沒有文字：不建暫存資料夾，指令裡沒有文字圖片', () async {
    final h = Harness();
    await h.export();
    expect(h.written, isEmpty);
    expect(Directory(textDir(h)).existsSync(), isFalse);
    expect(h.runner.ffmpegCalls.single.join(' '), isNot(contains('text-tmp')));
  });

  test('片尾之後、整張在畫面外的文字：不畫圖、不放進指令', () async {
    final h = Harness();
    await h.export(
      texts: [
        item('片尾後', 240, 60), // 片段 240 格長，從片尾開始
        item('畫面外', 0, 60, look: const TextLook(x: -1, y: 0.5)),
        item('看得到', 0, 60),
      ],
    );
    expect([for (final w in h.written) w.text], ['看得到']);
    expect(
      h.runner.ffmpegCalls.single.where((a) => a.endsWith('.png')).length,
      1,
    );
  });

  test('文字超過上限：畫圖前就擋下，不跑 FFmpeg（太多會讓 app 閃退）', () async {
    final h = Harness();
    // 12 條軌、每條每 6 格一句，都在片段內且同軌不重疊
    final tooMany = [
      for (var i = 0; i <= maxExportTexts; i++)
        item('字$i', (i ~/ 12) * 6, 6, track: i % 12),
    ];
    await expectExportError(h.export(texts: tooMany), [
      '${maxExportTexts + 1} 句',
      '$maxExportTexts 句',
    ]);
    expect(h.written, isEmpty);
    expect(h.runner.ffmpegCalls, isEmpty);
    expect(Directory(textDir(h)).existsSync(), isFalse);
  });

  test('剛好到上限：照常匯出', () async {
    final h = Harness();
    await h.export(
      texts: [
        for (var i = 0; i < maxExportTexts; i++)
          item('字$i', (i ~/ 12) * 6, 6, track: i % 12),
      ],
    );
    expect(h.written.length, maxExportTexts);
  });

  group('出錯：停下來、顯示完整錯誤、不能「沒有文字照樣匯出」', () {
    test('畫圖失敗', () async {
      final h = Harness(
        textWriter: (text, look, {required scale, required path}) async =>
            throw StateError('disk boom'),
      );
      await expectExportError(h.export(texts: [item('這句', 0, 60)]), [
        '第 1 句',
        '這句',
        'disk boom',
      ]);
      expect(h.runner.ffmpegCalls, isEmpty);
      expect(Directory(textDir(h)).existsSync(), isFalse);
      expect(File(h.finalPath).existsSync(), isFalse);
    });

    test('存檔被改壞：字型不認得', () async {
      final h = Harness();
      await expectExportError(
        h.export(
          texts: [item('壞字型', 0, 60, look: const TextLook(font: 'nope'))],
        ),
        ['第 1 句', '壞字型', '不認得的字型'],
      );
      expect(h.runner.ffmpegCalls, isEmpty);
      expect(h.written, isEmpty);
      expect(Directory(textDir(h)).existsSync(), isFalse);
    });

    test('存檔被改壞：文字指到不存在的段', () async {
      final h = Harness();
      final bad = TextItem(text: '迷路', clip: 3, from: 0, to: 600);
      await expectExportError(h.export(texts: [bad]), ['第 1 句', '迷路', '第 4 段']);
      expect(h.runner.ffmpegCalls, isEmpty);
    });

    test('FFmpeg 兩次都失敗：暫存圖片仍然刪掉', () async {
      final h = Harness(
        ffmpeg: (args, control) async => failedResult(args, output: 'boom'),
      );
      await expectExportError(h.export(texts: [item('字', 0, 60)]), ['boom']);
      expect(Directory(textDir(h)).existsSync(), isFalse);
    });

    test('畫圖到一半按取消：停下來、不開始 FFmpeg、已畫的圖片刪掉', () async {
      final gate = Completer<void>();
      late Harness h;
      h = Harness(
        textWriter: (text, look, {required scale, required path}) async {
          h.written.add((text: text, scale: scale, path: path));
          File(path).writeAsBytesSync([1]);
          await gate.future;
        },
      );
      final future = h.export(
        texts: [item('一', 0, 60), item('二', 0, 60, track: 1)],
      );
      final expectation = expectLater(
        future,
        throwsA(isA<ExportCancelledException>()),
      );
      await waitUntil(() => h.written.length == 1);
      await h.exporter.cancel();
      gate.complete();
      await expectation;
      expect(h.written.length, 1, reason: '取消後不再畫下一張');
      expect(h.runner.ffmpegCalls, isEmpty);
      expect(Directory(textDir(h)).existsSync(), isFalse);
    });

    test('FFmpeg 跑的時候按取消：暫存圖片刪掉', () async {
      late Harness h;
      h = Harness(
        ffmpeg: (args, control) async {
          await control.cancelSignal;
          return cancelledResult(args);
        },
      );
      final future = h.export(texts: [item('字', 0, 60)]);
      final expectation = expectLater(
        future,
        throwsA(isA<ExportCancelledException>()),
      );
      await waitUntil(() => h.runner.ffmpegCalls.isNotEmpty);
      await h.exporter.cancel();
      await expectation;
      expect(Directory(textDir(h)).existsSync(), isFalse);
    });
  });

  test('硬體編碼失敗改 x264 重跑：兩次都用同一批圖片，圖片到最後才刪', () async {
    late Harness h;
    final existedAtRun = <List<bool>>[];
    h = Harness(
      ffmpeg: (args, control) async {
        existedAtRun.add([
          for (final w in h.written) File(w.path).existsSync(),
        ]);
        if (!args.contains('libx264')) {
          File(args.last).writeAsStringSync('half');
          return failedResult(args, output: 'HW boom');
        }
        return h.writeFileAndSucceed(args);
      },
    );
    final result = await h.export(texts: [item('字', 0, 60)]);
    expect(result.encoderUsed.name, 'software');
    expect(h.runner.ffmpegCalls.length, 2);
    expect(existedAtRun, [
      [true],
      [true],
    ]);
    expect(h.written.length, 1, reason: '重跑不重畫');
    expect(Directory(textDir(h)).existsSync(), isFalse);
  });

  test('上次殘留的暫存圖片：下一次匯出開始時清掉', () async {
    final h = Harness();
    Directory(textDir(h)).createSync();
    File('${textDir(h)}/old.png').writeAsBytesSync([1]);
    await h.export();
    expect(Directory(textDir(h)).existsSync(), isFalse);
  });

  test('成功但刪不掉暫存圖片：影片照樣做好，ExportResult 帶完整原因', () async {
    if (runningAsRoot) return; // root 不受權限限制
    late Harness h;
    h = Harness(
      ffmpeg: (args, control) async {
        // 讓 base 不能再刪東西（輸出在 base/cutlog 裡不受影響）
        Process.runSync('chmod', ['500', h.base]);
        return h.writeFileAndSucceed(args);
      },
    );
    final result = await h.export(texts: [item('字', 0, 60)]);
    expect(File(h.finalPath).existsSync(), isTrue);
    expect(result.textCleanupFailure, allOf(contains('text-tmp'), isNotEmpty));
  });

  group('時間戳（`docs/archive/04-text.md` 小項 5）', () {
    // Harness 的片段 240 格（4 秒）
    TimestampCue stamp(
      int start,
      int end, [
      String label = '2026.12.20 09:41',
    ]) => TimestampCue(
      clip: 0,
      start: start,
      end: end,
      status: StampStatus.shown,
      label: label,
    );

    test('每個時間戳一張圖：字是那段的時間、樣式是時間戳的；疊在所有文字後面（最上面）', () async {
      final h = Harness();
      const look = TextLook(color: 0xFF0000, size: 30);
      await h.export(
        texts: [item('字', 0, 60)],
        stamps: [stamp(0, 120, 'A'), stamp(120, 240, 'B')],
        stampLook: look,
      );
      expect([for (final w in h.written) w.text], ['字', 'A', 'B']);
      final args = h.runner.ffmpegCalls.single;
      final png = args.where((a) => a.endsWith('.png')).toList();
      expect(png.length, 3);
      expect(png[0], h.written[0].path, reason: '文字先、時間戳後 → 時間戳疊在最上面');
      expect(png[2], h.written[2].path);
    });

    test('畫時間戳用的樣式和匯出畫面比例（跟文字同一個縮放）', () async {
      TextLook? seen;
      final h = Harness(
        textWriter: (text, look, {required scale, required path}) async {
          if (text == 'A') seen = look;
          File(path).writeAsBytesSync([1]);
        },
      );
      const look = TextLook(color: 0x00FF00, size: 30, x: 0.7);
      await h.export(stamps: [stamp(0, 240, 'A')], stampLook: look);
      expect(seen, look);
    });

    test('沒有時間戳：指令跟沒傳時間戳一個字都不差，不建暫存資料夾', () async {
      final a = Harness();
      await a.export();
      final b = Harness();
      await b.export(stamps: const []);
      expect(
        b.runner.ffmpegCalls.single.map((x) => x.replaceAll(b.root.path, '')),
        a.runner.ffmpegCalls.single.map((x) => x.replaceAll(a.root.path, '')),
      );
      expect(Directory(textDir(b)).existsSync(), isFalse);
    });

    test('結束後暫存圖片都刪掉（成功）', () async {
      final h = Harness();
      await h.export(stamps: [stamp(0, 240)]);
      expect(h.written.length, 1);
      expect(Directory(textDir(h)).existsSync(), isFalse);
    });

    test('FFmpeg 兩次都失敗：暫存圖片仍然刪掉', () async {
      final h = Harness(
        ffmpeg: (args, control) async => failedResult(args, output: 'boom'),
      );
      await expectLater(
        h.export(stamps: [stamp(0, 240)]),
        throwsA(isA<ExportException>()),
      );
      expect(Directory(textDir(h)).existsSync(), isFalse);
    });

    test('硬體失敗改 x264：兩次用同一批圖，圖片到最後才刪', () async {
      late Harness h;
      var calls = 0;
      final existed = <bool>[];
      h = Harness(
        ffmpeg: (args, control) async {
          existed.addAll([
            for (final w in h.written) File(w.path).existsSync(),
          ]);
          calls++;
          if (calls == 1) return failedResult(args, output: 'hw');
          return h.writeFileAndSucceed(args);
        },
      );
      await h.export(stamps: [stamp(0, 240)]);
      expect(calls, 2);
      expect(h.written.length, 1, reason: '圖只畫一次');
      expect(existed, [true, true]);
      expect(Directory(textDir(h)).existsSync(), isFalse);
    });

    test('畫圖失敗：訊息寫「時間戳」和時間字，不是「第 N 句文字」，匯出停下來', () async {
      final h = Harness(
        textWriter: (text, look, {required scale, required path}) async =>
            throw StateError('disk boom'),
      );
      await expectExportError(
        h.export(stamps: [stamp(0, 240, '2026.12.20 09:41')]),
        ['時間戳', '2026.12.20 09:41', 'disk boom'],
      );
      expect(h.runner.ffmpegCalls, isEmpty);
      expect(Directory(textDir(h)).existsSync(), isFalse);
    });

    test('整張在畫面外的時間戳：不畫、不放進指令', () async {
      final h = Harness();
      await h.export(
        stamps: [stamp(0, 240)],
        stampLook: const TextLook(x: -1, y: 0.5),
      );
      expect(h.written, isEmpty);
      expect(
        h.runner.ffmpegCalls.single.where((a) => a.endsWith('.png')),
        isEmpty,
      );
    });

    test('時間戳換成輸出格：跟文字同一套（整段 240 格 → 輸出 0～120）', () async {
      final h = Harness();
      await h.export(stamps: [stamp(0, 240)]);
      final filter = h.runner.ffmpegCalls.single.join(' ');
      expect(filter, contains('between(n,0,119)'));
    });

    test('文字加時間戳合計超過上限：畫圖前就擋下，訊息分開寫兩個數字並建議關掉時間戳', () async {
      final h = Harness();
      final texts = [
        for (var i = 0; i < maxExportTexts; i++)
          item('字$i', (i ~/ 12) * 6, 6, track: i % 12),
      ];
      await expectExportError(
        h.export(texts: texts, stamps: [stamp(0, 100), stamp(100, 240, 'B')]),
        ['文字 $maxExportTexts 句', '時間戳 2 段', '關掉時間戳', '$maxExportTexts'],
      );
      expect(h.written, isEmpty);
      expect(h.runner.ffmpegCalls, isEmpty);
      expect(Directory(textDir(h)).existsSync(), isFalse);
    });

    test('剛好 300 張（299 句文字＋1 個時間戳）：照常匯出；301 張被拒絕', () async {
      final ok = Harness();
      final texts = [
        for (var i = 0; i < maxExportTexts - 1; i++)
          item('字$i', (i ~/ 12) * 6, 6, track: i % 12),
      ];
      await ok.export(texts: texts, stamps: [stamp(0, 240)]);
      expect(ok.written.length, maxExportTexts);

      final bad = Harness();
      await expectExportError(
        bad.export(
          texts: [...texts, item('多', 120, 6)],
          stamps: [stamp(0, 100), stamp(100, 240, 'B')],
        ),
        ['時間戳'],
      );
    });

    test('只有文字超過上限：訊息還是原本那句（不提時間戳）', () async {
      final h = Harness();
      final tooMany = [
        for (var i = 0; i <= maxExportTexts; i++)
          item('字$i', (i ~/ 12) * 6, 6, track: i % 12),
      ];
      await expectLater(
        h.export(texts: tooMany),
        throwsA(
          isA<ExportException>().having(
            (e) => e.message,
            'message',
            allOf(contains('${maxExportTexts + 1} 句'), isNot(contains('時間戳'))),
          ),
        ),
      );
    });

    test('取消：畫圖到一半按取消，時間戳暫存圖片也刪掉', () async {
      late Harness h;
      h = Harness(
        textWriter: (text, look, {required scale, required path}) async {
          File(path).writeAsBytesSync([1]);
          unawaited(h.exporter.cancel());
        },
      );
      await expectLater(
        h.export(stamps: [stamp(0, 100), stamp(100, 240, 'B')]),
        throwsA(isA<ExportCancelledException>()),
      );
      expect(Directory(textDir(h)).existsSync(), isFalse);
      expect(h.runner.ffmpegCalls, isEmpty);
    });
  });

  group('開 app 清殘留', () {
    test('只刪文字暫存資料夾，別的檔案不動', () async {
      final h = Harness();
      Directory(textDir(h)).createSync();
      File('${textDir(h)}/a.png').writeAsBytesSync([1]);
      Directory('${h.base}/cutlog').createSync();
      File('${h.base}/cutlog/keep.mp4').writeAsStringSync('v');
      File('${h.base}/other.txt').writeAsStringSync('x');

      final report = await Exporter.deleteLeftoverTextImages(h.base);
      expect(report.failures, isEmpty);
      expect(report.deleted, isNotEmpty);
      expect(Directory(textDir(h)).existsSync(), isFalse);
      expect(File('${h.base}/cutlog/keep.mp4').existsSync(), isTrue);
      expect(File('${h.base}/other.txt').existsSync(), isTrue);
    });

    test('沒有殘留：什麼都不做、沒有錯誤', () async {
      final h = Harness();
      final report = await Exporter.deleteLeftoverTextImages(h.base);
      expect(report.deleted, isEmpty);
      expect(report.failures, isEmpty);
    });

    test('刪不掉：錯誤記在 failures，不丟例外', () async {
      if (runningAsRoot) return;
      final h = Harness();
      Directory(textDir(h)).createSync();
      File('${textDir(h)}/a.png').writeAsBytesSync([1]);
      Process.runSync('chmod', ['500', h.base]);
      final report = await Exporter.deleteLeftoverTextImages(h.base);
      expect(report.failures, isNotEmpty);
      expect(report.failures.join(), contains('text-tmp'));
    });
  });
}
