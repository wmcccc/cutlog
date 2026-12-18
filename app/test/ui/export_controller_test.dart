import 'dart:async';
import 'dart:io';

import 'package:app/logic/capture_time.dart';
import 'package:app/logic/clip.dart';
import 'package:app/logic/timestamp.dart';
import 'package:app/media/exporter.dart';
import 'package:app/media/video_info.dart';
import 'package:app/ui/export_controller.dart';
import 'package:app/ui/import_controller.dart';
import 'package:app/ui/timeline_controller.dart';
import 'package:app/ui/sequence_controller.dart';
import 'package:app/ui/thumbs_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../media/fake_media_runner.dart';
import 'fake_export.dart';
import 'fake_preview_player.dart';
import 'fake_thumbs.dart';
import 'fake_trim.dart';
import 'fake_video_picker.dart';

const pathA = '/data/a.mp4';

/// 等到 [condition] 成立（檔案操作是真的，要等它跑完）。
Future<void> waitFor(bool Function() condition) async {
  final watch = Stopwatch()..start();
  while (!condition()) {
    if (watch.elapsed > const Duration(seconds: 5)) {
      throw StateError('等了 5 秒條件還不成立');
    }
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
}

class Env {
  Env({bool pauseThumbs = true}) {
    root = Directory.systemTemp.createTempSync('cutlog_export_ui_');
    addTearDown(() {
      Process.runSync('chmod', ['-R', 'u+rwx', root.path]);
      root.deleteSync(recursive: true);
    });
    container = ProviderContainer.test(
      overrides: [
        ...trimOverrides(captureTimes: reader),
        videoPickerProvider.overrideWithValue(
          FakeVideoPicker(() async => picked),
        ),
        mediaRunnerProvider.overrideWithValue(
          FakeMediaRunner(
            onFfmpeg: (a, c) async => throw StateError('不該執行 FFmpeg'),
            onProbe: (args) => okResult(args, probeJson()),
          ),
        ),
        thumbStoreProvider.overrideWithValue(FakeThumbStore()),
        thumbStarterProvider.overrideWithValue(thumbs.call),
        appDirectoryProvider.overrideWithValue(() async {
          await directoryGate?.future;
          if (directoryError case final e?) throw e;
          return root.path;
        }),
        exporterProvider.overrideWithValue(exporter),
        galleryWriterProvider.overrideWithValue(gallery),
        galleryCleanerProvider.overrideWithValue(() async {
          cleanerCalls++;
          await cleanerGate?.future;
          if (cleanerError case final e?) throw e;
          return 0;
        }),
        exportClockProvider.overrideWithValue(() => DateTime(2026, 12, 8, 9)),
        pauseThumbsOnExportProvider.overrideWithValue(pauseThumbs),
      ],
    );
    container.listen(exportControllerProvider, (_, _) {});
    container.listen(sequenceControllerProvider, (_, _) {});
    container.listen(thumbsControllerProvider, (_, _) {});
  }

  late final Directory root;
  late final ProviderContainer container;
  final players = FakePlayerFactory();
  final thumbs = FakeThumbStarter();
  final exporter = FakeExporter();
  final reader = FakeCaptureReader();
  final gallery = FakeGalleryWriter();
  String? picked = pathA;
  Object? directoryError;
  Completer<void>? directoryGate;
  int cleanerCalls = 0;
  Object? cleanerError;
  Completer<void>? cleanerGate;

  String get outDir => '${root.path}/cutlog';
  String get defaultOutput => '$outDir/cutlog_20261208_090000.mp4';
  ExportState get state => container.read(exportControllerProvider);
  ExportController get controller =>
      container.read(exportControllerProvider.notifier);
  List<String> get notes => container.read(startupNotesProvider);
  String get problems => state.problems.join('\n');

  File write(String path, [String content = 'x']) => File(path)
    ..createSync(recursive: true)
    ..writeAsStringSync(content);

  /// 做完開 app 檢查、匯入一段、回到整條畫面。
  Future<void> ready() async {
    await controller.startupCheck();
    await container.read(importControllerProvider.notifier).pick();
    await pumpEventQueue();
    container.read(importControllerProvider.notifier).reset();
    await pumpEventQueue();
  }

  /// 按匯出，等到假匯出器收到。`run.done` 是整個流程的 Future。
  Future<({Future<void> done})> start() async {
    final count = exporter.calls.length;
    final done = controller.export();
    await waitFor(() => exporter.calls.length > count);
    return (done: done);
  }
}

void main() {
  group('開 app 檢查', () {
    test('做完之前不能匯出', () async {
      final env = Env();
      await env.container.read(importControllerProvider.notifier).pick();
      await pumpEventQueue();
      expect(env.state.checked, isFalse);

      await env.controller.export();

      expect(env.exporter.calls, isEmpty);
    });

    test('清上次殘留的文字暫存圖片，別的檔案不動', () async {
      final env = Env();
      final old = env.write('${env.root.path}/text-tmp/t0.png');
      final keep = env.write('${env.outDir}/keep.mp4');

      await env.controller.startupCheck();

      expect(old.existsSync(), isFalse);
      expect(Directory('${env.root.path}/text-tmp').existsSync(), isFalse);
      expect(keep.existsSync(), isTrue);
      expect(env.notes, isEmpty);
    });

    test('建匯出資料夾、清暫存檔、清相簿半成品、列出還沒存的', () async {
      final env = Env();
      final temp = env.write('${env.outDir}/a.cutlog-tmp.mp4');
      env.write('${env.outDir}/b.mp4');
      env.write('${env.outDir}/a.mp4');
      env.write('${env.outDir}/note.txt');

      await env.controller.startupCheck();

      expect(env.state.checked, isTrue);
      expect(temp.existsSync(), isFalse);
      expect(env.cleanerCalls, 1);
      expect(env.state.unsaved, ['${env.outDir}/a.mp4', '${env.outDir}/b.mp4']);
      expect(env.notes, isEmpty);
      expect(env.gallery.saved, isEmpty); // 不自動存
    });

    test('匯出資料夾不存在 → 建立', () async {
      final env = Env();
      await env.controller.startupCheck();
      expect(Directory(env.outDir).existsSync(), isTrue);
    });

    test('找不到 app 資料夾 → 記下錯誤，相簿半成品照清', () async {
      final env = Env()..directoryError = StateError('dir boom');
      await env.controller.startupCheck();
      expect(env.notes.join(), contains('dir boom'));
      expect(env.cleanerCalls, 1);
      expect(env.state.checked, isTrue);
    });

    test('建不出匯出資料夾 → 記下錯誤，其他照做', () async {
      final env = Env();
      env.write(env.outDir); // 同名的是檔案
      await env.controller.startupCheck();
      expect(env.notes.join(), contains(env.outDir));
      expect(env.cleanerCalls, 1);
      expect(env.state.checked, isTrue);
    });

    test('清相簿半成品失敗 → 記下錯誤，暫存檔照清、照列', () async {
      final env = Env()..cleanerError = StateError('cleaner boom');
      final temp = env.write('${env.outDir}/a.cutlog-tmp.mp4');
      env.write('${env.outDir}/a.mp4');
      await env.controller.startupCheck();
      expect(env.notes.join(), contains('cleaner boom'));
      expect(temp.existsSync(), isFalse);
      expect(env.state.unsaved, ['${env.outDir}/a.mp4']);
    });

    test('暫存檔刪不掉 → 記下錯誤，其他照做', () async {
      final env = Env();
      env.write('${env.outDir}/a.cutlog-tmp.mp4');
      env.write('${env.outDir}/a.mp4');
      Process.runSync('chmod', ['500', env.outDir]);

      await env.controller.startupCheck();

      expect(env.notes.join(), contains('a.cutlog-tmp.mp4'));
      expect(env.state.unsaved, ['${env.outDir}/a.mp4']);
      expect(env.state.checked, isTrue);
    });

    test('叫兩次只做一次', () async {
      final env = Env();
      final first = env.controller.startupCheck();
      final second = env.controller.startupCheck();
      await Future.wait([first, second]);
      await env.controller.startupCheck();
      expect(env.cleanerCalls, 1);
    });

    test('做到一半被關掉：不丟例外', () async {
      final env = Env()..cleanerGate = Completer<void>();
      final done = env.controller.startupCheck();
      await waitFor(() => env.cleanerCalls == 1);
      env.container.dispose();
      env.cleanerGate!.complete();
      await done;
    });
  });

  group('匯出成功', () {
    test('用目前的剪點、時間產生的檔名，存進相簿、刪掉 app 那份', () async {
      final env = Env();
      await env.controller.startupCheck();
      await env.container.read(importControllerProvider.notifier).pick();
      await pumpEventQueue();
      await env.container
          .read(timelineControllerProvider.notifier)
          .replaceAt(0, const Clip(file: pathA, start: 120, end: 864));
      env.container.read(importControllerProvider.notifier).reset();
      await pumpEventQueue();

      final done = await env.start();
      expect(env.state.phase, ExportPhase.exporting);
      env.exporter.succeed();
      await done.done;

      expect(env.exporter.calls, [
        '${env.root.path} cutlog_20261208_090000.mp4',
      ]);
      final clip = env.exporter.clips.single;
      expect((clip.file, clip.start, clip.end), (pathA, 120, 864));
      expect(env.gallery.saved, [env.defaultOutput]);
      expect(File(env.defaultOutput).existsSync(), isFalse);
      expect(env.state.phase, ExportPhase.idle);
      expect(env.state.message, contains('content://media/1'));
      expect(env.state.message, contains('cutlog_20261208_090000.mp4'));
      expect(env.state.problems, isEmpty);
      expect(env.state.unsaved, isEmpty);
    });

    test('匯出整條：時間軸上的每一段照順序交給匯出器', () async {
      final env = Env();
      await env.ready();
      env.picked = '/data/b.mp4';
      await env.container.read(importControllerProvider.notifier).pick();
      await pumpEventQueue();
      env.container.read(importControllerProvider.notifier).reset();

      final done = await env.start();
      env.exporter.succeed();
      await done.done;

      expect(env.exporter.clips.map((c) => c.file), [pathA, '/data/b.mp4']);
    });

    test('時間軸上的文字一起交給匯出器（漏接的話影片會沒有字、也不報錯）', () async {
      final env = Env();
      await env.ready();
      await env.container
          .read(timelineControllerProvider.notifier)
          .addText(0, text: '哈囉');
      await env.container
          .read(timelineControllerProvider.notifier)
          .addText(30, text: '再見');

      final done = await env.start();
      env.exporter.succeed();
      await done.done;

      expect(env.exporter.texts.map((t) => t.text), ['哈囉', '再見']);
    });

    test('沒有文字：交給匯出器的文字是空的', () async {
      final env = Env();
      await env.ready();
      final done = await env.start();
      env.exporter.succeed();
      await done.done;
      expect(env.exporter.texts, isEmpty);
    });

    group('時間戳', () {
      final label = CaptureAt(DateTime.utc(2026, 12, 20, 9, 41)).label;

      Future<Env> readyWithTime() async {
        final env = Env();
        env.reader.results[pathA] = CaptureAt(
          DateTime.utc(2026, 12, 20, 9, 41),
        );
        await env.ready();
        return env;
      }

      test('開著：每段的時間（相鄰同時間合成一個）和樣式交給匯出器', () async {
        final env = await readyWithTime();
        final done = await env.start();
        env.exporter.succeed();
        await done.done;
        expect(env.exporter.stamps.length, 1);
        expect(env.exporter.stamps.single.label, label);
        expect(env.exporter.stamps.single.start, 0);
        expect(env.exporter.stampLook, defaultTimestampLook);
      });

      test('樣式改過：用改過的樣式', () async {
        final env = await readyWithTime();
        final custom = defaultTimestampLook.copyWith(size: 99, color: 0xFF0000);
        await env.container
            .read(timelineControllerProvider.notifier)
            .setTimestamp(TimestampSettings(look: custom));
        final done = await env.start();
        env.exporter.succeed();
        await done.done;
        expect(env.exporter.stampLook, custom);
      });

      test('關掉：不交給匯出器任何時間戳', () async {
        final env = await readyWithTime();
        await env.container
            .read(timelineControllerProvider.notifier)
            .setTimestamp(const TimestampSettings(enabled: false));
        final done = await env.start();
        env.exporter.succeed();
        await done.done;
        expect(env.exporter.stamps, isEmpty);
      });

      test('沒記時間的檔案：沒有時間戳，也不報錯', () async {
        final env = Env();
        await env.ready();
        final done = await env.start();
        env.exporter.succeed();
        await done.done;
        expect(env.exporter.stamps, isEmpty);
        expect(env.problems, isEmpty);
      });

      test('時間還沒讀完：等讀完才開始匯出（不然會漏掉時間戳）', () async {
        final env = Env();
        env.reader
          ..results[pathA] = CaptureAt(DateTime.utc(2026, 12, 20, 9, 41))
          ..gate = Completer<void>();
        await env.ready();
        final exporting = env.controller.export();
        await pumpEventQueue();
        expect(env.exporter.calls, isEmpty, reason: '還在等時間');
        env.reader.gate!.complete();
        await waitFor(() => env.exporter.calls.isNotEmpty);
        env.exporter.succeed();
        await exporting;
        expect(env.exporter.stamps.single.label, label);
      });

      test('關掉時不用等讀時間', () async {
        final env = Env();
        env.reader.gate = Completer<void>();
        await env.ready();
        await env.container
            .read(timelineControllerProvider.notifier)
            .setTimestamp(const TimestampSettings(enabled: false));
        final done = await env.start();
        env.exporter.succeed();
        await done.done;
        expect(env.exporter.stamps, isEmpty);
      });

      test('有段讀時間出錯：那段沒有時間戳，影片照做，結束後顯示完整原因', () async {
        final env = Env();
        env.reader.results[pathA] = const CaptureError('權限沒了\n第二行');
        await env.ready();
        final done = await env.start();
        env.exporter.succeed();
        await done.done;
        expect(env.exporter.stamps, isEmpty);
        expect(env.problems, contains('讀不到拍攝時間'));
        expect(env.problems, contains('權限沒了'));
        expect(env.problems, contains(pathA));
        expect(env.state.message, contains('content://media/1'));
      });

      test('時間戳是在等讀時間的時候按取消：不開始匯出', () async {
        final env = Env();
        env.reader.gate = Completer<void>();
        await env.ready();
        final exporting = env.controller.export();
        await pumpEventQueue();
        await env.controller.cancel();
        env.reader.gate!.complete();
        await exporting;
        expect(env.exporter.calls, isEmpty);
        expect(env.state.message, contains('取消'));
      });
    });

    test('影片做好了但文字暫存圖片刪不掉：顯示完整原因，匯出仍算成功', () async {
      final env = Env();
      await env.ready();
      final done = await env.start();
      env.exporter.succeed(textCleanupFailure: '刪不掉文字暫存資料夾 /x/text-tmp：boom');
      await done.done;
      expect(env.problems, contains('/x/text-tmp'));
      expect(env.problems, contains('boom'));
      expect(env.state.message, contains('content://media/1'));
    });

    test('按下去：整條預覽暫停、縮圖暫停；做完縮圖繼續、不自動接著播', () async {
      final env = Env();
      await env.ready();
      final sequence = env.container.read(sequenceControllerProvider.notifier);
      await sequence.toggle();
      await waitFor(
        () => env.container.read(sequenceControllerProvider).playing,
      );

      final done = await env.start();
      await waitFor(
        () => !env.container.read(sequenceControllerProvider).playing,
      );
      expect(env.thumbs.single.pauseCalls, 1);
      expect(env.thumbs.single.resumeCalls, 0);

      env.exporter.succeed();
      await done.done;
      expect(env.thumbs.single.resumeCalls, 1);
      expect(env.container.read(sequenceControllerProvider).playing, isFalse);
    });

    test('設定成不暫停縮圖（手機上量差多少用）', () async {
      final env = Env(pauseThumbs: false);
      await env.ready();
      final done = await env.start();
      env.exporter.succeed();
      await done.done;
      expect(env.thumbs.single.pauseCalls, 0);
    });

    test('同一秒的檔名已經有了 → 加 _2', () async {
      final env = Env();
      await env.ready();
      env.write(env.defaultOutput);

      final done = await env.start();
      env.exporter.succeed();
      await done.done;

      expect(env.exporter.calls.single, endsWith('_090000_2.mp4'));
    });

    test('改用 x264 成功 → 顯示硬體失敗的完整原因（存相簿中就看得到）', () async {
      final env = Env();
      await env.ready();
      env.gallery.gate = Completer<void>();

      final done = await env.start();
      env.exporter.succeed(hardwareFailure: 'HW boom 全文');
      await waitFor(() => env.state.phase == ExportPhase.saving);
      expect(env.problems, contains('HW boom 全文'));

      env.gallery.gate!.complete();
      await done.done;
      expect(env.problems, contains('HW boom 全文'));
      expect(env.problems, contains('x264'));
      expect(env.state.message, contains('content://media/1'));
    });

    test('再匯出一次：上一次的訊息清掉', () async {
      final env = Env();
      await env.ready();
      var done = await env.start();
      env.exporter.succeed(hardwareFailure: 'HW boom');
      await done.done;

      done = await env.start();
      expect(env.state.message, isNull);
      expect(env.state.problems, isEmpty);
      env.exporter.succeed();
      await done.done;
    });
  });

  group('匯出失敗', () {
    final failures = <String, (Object, String)>{
      'ExportException': (const ExportException('兩種都失敗 boom'), '兩種都失敗 boom'),
      'ClipException': (ClipException('剪點 boom'), '剪點 boom'),
      'MediaProbeException': (
        const MediaProbeException('probe boom'),
        'probe boom',
      ),
      'ArgumentError': (ArgumentError('參數 boom'), '參數 boom'),
      '非預期例外': (StateError('意外 boom'), '意外 boom'),
    };
    for (final MapEntry(:key, value: (error, text)) in failures.entries) {
      test('$key → 完整錯誤、寫是哪一步；不存相簿、縮圖繼續', () async {
        final env = Env();
        await env.ready();
        final done = await env.start();

        env.exporter.fail(error);
        await done.done;

        expect(env.state.phase, ExportPhase.idle);
        expect(env.problems, contains('匯出失敗'));
        expect(env.problems, contains(text));
        expect(env.state.message, isNull);
        expect(env.gallery.saved, isEmpty);
        expect(env.thumbs.single.resumeCalls, 1);
      });
    }

    test('找不到 app 資料夾 → 完整錯誤，不叫匯出器', () async {
      final env = Env();
      await env.ready();
      env.directoryError = StateError('dir boom');

      await env.controller.export();

      expect(env.problems, contains('dir boom'));
      expect(env.exporter.calls, isEmpty);
      expect(env.state.phase, ExportPhase.idle);
    });
  });

  group('什麼時候不能匯出', () {
    test('連按兩次只匯出一次', () async {
      final env = Env();
      await env.ready();
      final first = await env.start();
      await env.controller.export();
      env.exporter.succeed();
      await first.done;
      expect(env.exporter.calls, hasLength(1));
    });

    test('時間軸沒有片段 → 不能匯出', () async {
      final env = Env();
      await env.controller.startupCheck();
      expect(env.container.read(exportableClipsProvider), isNull);
      await env.controller.export();
      expect(env.exporter.calls, isEmpty);
    });

    test('選了某一段時 → 照樣匯出整條', () async {
      final env = Env();
      await env.controller.startupCheck();
      await env.container.read(importControllerProvider.notifier).pick();
      await pumpEventQueue();
      expect(env.container.read(exportableClipsProvider), isNotNull);
      final done = await env.start();
      env.exporter.succeed();
      await done.done;
      expect(env.exporter.calls, isNotEmpty);
    });

    test('正在選新影片 → 不能匯出；按取消回來又可以', () async {
      final env = Env();
      await env.ready();
      env.picked = null;
      expect(env.container.read(exportableClipsProvider), isNotNull);
      final picking = env.container
          .read(importControllerProvider.notifier)
          .pick();
      expect(env.container.read(exportableClipsProvider), isNull);
      await picking;
      expect(env.container.read(exportableClipsProvider), isNotNull);
    });
  });

  group('取消', () {
    test('匯出中取消 → 叫匯出器取消，結果顯示「已取消」不算錯誤', () async {
      final env = Env();
      await env.ready();
      final done = await env.start();

      await env.controller.cancel();
      await env.controller.cancel(); // 連按
      expect(env.exporter.cancelCalls, 1);
      expect(env.state.cancelling, isTrue);

      env.exporter.fail(const ExportCancelledException());
      await done.done;

      expect(env.state.message, contains('已取消'));
      expect(env.state.problems, isEmpty);
      expect(env.state.cancelling, isFalse);
      expect(env.state.phase, ExportPhase.idle);
      expect(env.thumbs.single.resumeCalls, 1);
    });

    test('取消前硬體已經失敗 → 硬體原因還是顯示', () async {
      final env = Env();
      await env.ready();
      final done = await env.start();
      await env.controller.cancel();
      env.exporter.fail(
        const ExportCancelledException(hardwareFailure: 'HW boom'),
      );
      await done.done;
      expect(env.state.message, contains('已取消'));
      expect(env.problems, contains('HW boom'));
    });

    test('取消得太晚（影片已經做好）→ 刪掉、不存相簿', () async {
      final env = Env();
      await env.ready();
      final done = await env.start();

      await env.controller.cancel();
      env.exporter.succeed();
      await done.done;

      expect(File(env.exporter.output).existsSync(), isFalse);
      expect(env.gallery.saved, isEmpty);
      expect(env.state.message, contains('刪掉'));
      expect(env.state.problems, isEmpty);
      expect(env.state.unsaved, isEmpty);
    });

    test('取消得太晚又刪不掉 → 完整錯誤，列在還沒存的清單', () async {
      final env = Env();
      await env.ready();
      final done = await env.start();
      await env.controller.cancel();
      env.exporter.succeed();
      Process.runSync('chmod', ['500', env.outDir]);

      await done.done;

      expect(env.problems, contains(env.exporter.output));
      expect(env.state.unsaved, [env.exporter.output]);
      expect(env.gallery.saved, isEmpty);
    });

    test('還在找資料夾時就取消 → 不叫匯出器', () async {
      final env = Env();
      await env.ready();
      env.directoryGate = Completer<void>();

      final done = env.controller.export();
      await env.controller.cancel();
      env.directoryGate!.complete();
      await done;

      expect(env.exporter.calls, isEmpty);
      expect(env.state.message, contains('已取消'));
      expect(env.state.phase, ExportPhase.idle);
    });

    test('叫取消本身失敗 → 完整錯誤，可以再按；之後做完照常存', () async {
      final env = Env();
      await env.ready();
      final done = await env.start();
      env.exporter.cancelError = StateError('cancel boom');

      await env.controller.cancel();
      expect(env.problems, contains('cancel boom'));
      expect(env.state.cancelling, isFalse);

      env.exporter.succeed();
      await done.done;
      expect(env.gallery.saved, [env.exporter.output]);
      expect(env.problems, contains('cancel boom'));
    });

    test('沒在匯出、存相簿中按取消 → 沒作用', () async {
      final env = Env();
      await env.ready();
      await env.controller.cancel();
      env.gallery.gate = Completer<void>();
      final done = await env.start();
      env.exporter.succeed();
      await waitFor(() => env.state.phase == ExportPhase.saving);

      await env.controller.cancel();
      env.gallery.gate!.complete();
      await done.done;

      expect(env.exporter.cancelCalls, 0);
      expect(env.gallery.saved, [env.exporter.output]);
    });

    test('取消過一次後，下一次匯出不受影響', () async {
      final env = Env();
      await env.ready();
      var done = await env.start();
      await env.controller.cancel();
      env.exporter.fail(const ExportCancelledException());
      await done.done;

      done = await env.start();
      env.exporter.succeed();
      await done.done;
      expect(env.gallery.saved, hasLength(1));
    });
  });

  group('存相簿', () {
    test('失敗 → 保留 app 那份，完整錯誤，可以再存一次', () async {
      final env = Env();
      await env.ready();
      env.gallery.error = StateError('gallery boom');
      final done = await env.start();
      env.exporter.succeed();
      await done.done;

      final output = env.exporter.output;
      expect(File(output).existsSync(), isTrue);
      expect(env.problems, contains('gallery boom'));
      expect(env.state.unsaved, [output]);
      expect(env.state.retry, output);
      expect(env.state.message, isNull);

      env.gallery.error = null;
      await env.controller.saveUnsaved(output);
      expect(env.state.unsaved, isEmpty);
      expect(env.state.retry, isNull);
      expect(env.state.problems, isEmpty);
      expect(env.state.message, contains('content://media/1'));
    });

    test('存好了但 app 那份刪不掉 → 警告，不列在還沒存的', () async {
      final env = Env();
      await env.ready();
      env.gallery.gate = Completer<void>();
      final done = await env.start();
      env.exporter.succeed();
      await waitFor(() => env.state.phase == ExportPhase.saving);
      Process.runSync('chmod', ['500', env.outDir]);
      env.gallery.gate!.complete();
      await done.done;

      expect(env.state.message, contains('content://media/1'));
      expect(env.problems, contains('刪不掉'));
      expect(env.state.unsaved, isEmpty);
    });

    test('開 app 時列出的影片可以一支一支存', () async {
      final env = Env();
      env.write('${env.outDir}/a.mp4');
      env.write('${env.outDir}/b.mp4');
      await env.controller.startupCheck();

      await env.controller.saveUnsaved('${env.outDir}/a.mp4');

      expect(env.gallery.saved, ['${env.outDir}/a.mp4']);
      expect(env.state.unsaved, ['${env.outDir}/b.mp4']);
    });

    test('清單裡的檔案已經不見 → 完整錯誤，從清單拿掉', () async {
      final env = Env();
      final file = env.write('${env.outDir}/a.mp4');
      await env.controller.startupCheck();
      file.deleteSync();

      await env.controller.saveUnsaved(file.path);

      expect(env.problems, contains('檔案不存在'));
      expect(env.state.unsaved, isEmpty);
      expect(env.state.retry, isNull);
    });

    test('不在清單裡的路徑 → 不理', () async {
      final env = Env();
      await env.ready();
      await env.controller.saveUnsaved('${env.outDir}/x.mp4');
      expect(env.gallery.saved, isEmpty);
      expect(env.state.problems, isEmpty);
    });

    test('存相簿中不能匯出、不能再存另一支；匯出中也不能存', () async {
      final env = Env();
      env.write('${env.outDir}/a.mp4');
      env.write('${env.outDir}/b.mp4');
      await env.ready();
      env.gallery.gate = Completer<void>();

      final saving = env.controller.saveUnsaved('${env.outDir}/a.mp4');
      expect(env.state.busy, isTrue);
      await env.controller.export();
      await env.controller.saveUnsaved('${env.outDir}/b.mp4');
      env.gallery.gate!.complete();
      await saving;
      expect(env.exporter.calls, isEmpty);
      expect(env.gallery.saved, hasLength(1));

      final done = await env.start();
      await env.controller.saveUnsaved('${env.outDir}/b.mp4');
      expect(env.gallery.saved, hasLength(1));
      env.exporter.succeed();
      await done.done;
    });
  });

  group('途中被關掉', () {
    test('匯出途中 → 不丟例外、不存相簿（下次開 app 會列出來）', () async {
      final env = Env();
      await env.ready();
      final done = await env.start();

      env.container.dispose();
      env.exporter.succeed();
      await done.done;

      expect(env.gallery.saved, isEmpty);
      expect(File(env.exporter.output).existsSync(), isTrue);
    });

    test('存相簿途中 → 不丟例外', () async {
      final env = Env();
      await env.ready();
      env.gallery.gate = Completer<void>();
      final done = await env.start();
      env.exporter.succeed();
      await waitFor(() => env.state.phase == ExportPhase.saving);

      env.container.dispose();
      env.gallery.gate!.complete();
      await done.done;
    });
  });
}
