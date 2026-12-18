// 匯出流程裡的文字（`specs/04-text.md` 小項 3「流程」）：假 FFmpeg、假畫圖。
import 'dart:async';
import 'dart:io';

import 'package:app/logic/export_text.dart' show maxExportTexts;
import 'package:app/logic/text_item.dart';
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
