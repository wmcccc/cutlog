import 'dart:async';

import 'package:app/media/media_runner.dart';
import 'package:app/media/video_picker.dart';
import 'package:app/ui/import_controller.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import '../media/fake_media_runner.dart';
import 'fake_video_picker.dart';
import 'slow_probe_runner.dart';
import 'fake_trim.dart';

const pathA = '/data/a.mp4';
const pathB = '/data/b.mp4';

FakeMediaRunner probeRunner(MediaResult Function(List<String>) respond) =>
    FakeMediaRunner(
      onFfmpeg: (args, control) async => throw StateError('不該執行 FFmpeg'),
      onProbe: respond,
    );

/// ffprobe 一律回傳 [json]。
FakeMediaRunner okRunner([String? json]) =>
    probeRunner((args) => okResult(args, json ?? probeJson()));

List<Override> overridesFor(VideoPicker picker, MediaRunner runner) => [
  ...trimOverrides(),
  videoPickerProvider.overrideWithValue(picker),
  mediaRunnerProvider.overrideWithValue(runner),
];

ProviderContainer makeContainer(VideoPicker picker, MediaRunner runner) =>
    ProviderContainer.test(overrides: overridesFor(picker, runner));

ImportState stateOf(ProviderContainer c) => c.read(importControllerProvider);

Future<void> pick(ProviderContainer c) =>
    c.read(importControllerProvider.notifier).pick();

/// 狀態必須是失敗，而且訊息包含每一個 [keywords]。
void expectFailed(ImportState state, List<String> keywords) {
  expect(
    state,
    isA<ImportFailed>().having(
      (s) => s.message,
      'message',
      allOf([for (final keyword in keywords) contains(keyword)]),
    ),
  );
}

void main() {
  group('A. 正常流程', () {
    test('1. 一開始是「還沒選」', () {
      final c = makeContainer(FakeVideoPicker(() async => pathA), okRunner());
      expect(stateOf(c), isA<ImportIdle>());
    });

    test('2. 選到影片、ffprobe 成功 → 讀到了，路徑和資訊正確', () async {
      final runner = okRunner(probeJson(displayMatrixRotation: -90));
      final c = makeContainer(FakeVideoPicker(() async => pathA), runner);

      await pick(c);

      final state = stateOf(c);
      expect(state, isA<ImportLoaded>());
      state as ImportLoaded;
      expect(state.path, pathA);
      expect(state.info!.displayWidth, 1080);
      expect(state.info!.displayHeight, 1920);
      expect(state.info!.videoSeconds, 14.4);
      expect(runner.probeCalls.single, contains(pathA));
    });

    test('3. 等相簿回來時是「讀取中」', () async {
      final picked = Completer<String?>();
      final c = makeContainer(FakeVideoPicker(() => picked.future), okRunner());

      final done = pick(c);
      expect(stateOf(c), isA<ImportLoading>());

      picked.complete(pathA);
      await done;
      expect(stateOf(c), isA<ImportLoaded>());
    });

    test('22. 等 ffprobe 時也是「讀取中」', () async {
      final probed = Completer<void>();
      final release = Completer<void>();
      final c = makeContainer(
        FakeVideoPicker(() async => pathA),
        SlowProbeRunner(probed, release),
      );

      final done = pick(c);
      await probed.future;
      expect(stateOf(c), isA<ImportLoading>());

      release.complete();
      await done;
      expect(stateOf(c), isA<ImportLoaded>());
    });
  });

  group('B. 按取消', () {
    test('4. 第一次選就按取消 → 還是「還沒選」，ffprobe 沒被叫', () async {
      final runner = okRunner();
      final c = makeContainer(FakeVideoPicker(() async => null), runner);

      await pick(c);

      expect(stateOf(c), isA<ImportIdle>());
      expect(runner.probeCalls, isEmpty);
    });

    test('5. 已經讀到 A，再選時按取消 → 還是顯示 A', () async {
      final picker = FakeVideoPicker(() async => pathA);
      final c = makeContainer(picker, okRunner());
      await pick(c);

      picker.respond = () async => null;
      await pick(c);

      final state = stateOf(c);
      expect(state, isA<ImportLoaded>());
      expect((state as ImportLoaded).path, pathA);
    });

    test('6. 已經失敗，再選時按取消 → 還是顯示同一個錯誤', () async {
      final picker = FakeVideoPicker(() async => pathA);
      final c = makeContainer(
        picker,
        probeRunner((args) => failedResult(args, output: 'probe-boom')),
      );
      await pick(c);

      picker.respond = () async => null;
      await pick(c);

      expectFailed(stateOf(c), ['probe-boom']);
    });
  });

  group('C. 失敗要顯示完整錯誤', () {
    test('7. ffprobe 失敗 → 訊息含檔案路徑和 ffprobe 完整輸出', () async {
      final c = makeContainer(
        FakeVideoPicker(() async => pathA),
        probeRunner(
          (args) => failedResult(args, output: 'line1 probe-boom\nline2 tail'),
        ),
      );

      await pick(c);

      expectFailed(stateOf(c), [pathA, 'line1 probe-boom', 'line2 tail']);
    });

    test('8. 沒有影像串流（例如只有聲音的檔）→ 失敗', () async {
      final c = makeContainer(
        FakeVideoPicker(() async => pathA),
        okRunner(probeJson(video: false)),
      );

      await pick(c);

      expectFailed(stateOf(c), [pathA, '找不到影像串流']);
    });

    test('9. ffprobe 被取消 → 失敗，不當作沒事', () async {
      final c = makeContainer(
        FakeVideoPicker(() async => pathA),
        probeRunner(cancelledResult),
      );

      await pick(c);

      expectFailed(stateOf(c), [pathA, '取消']);
    });

    test('10. 開相簿就丟例外（例如沒權限）→ 失敗，含原本的例外內容', () async {
      final runner = okRunner();
      final c = makeContainer(
        FakeVideoPicker(
          () async => throw PlatformException(
            code: 'no_access',
            message: 'denied-by-user',
            details: 'detail-xyz',
          ),
        ),
        runner,
      );

      await pick(c);

      expectFailed(stateOf(c), ['no_access', 'denied-by-user', 'detail-xyz']);
      expect(runner.probeCalls, isEmpty);
    });

    test('11. 執行器丟出非預期的例外 → 失敗，含例外內容和檔案路徑', () async {
      final c = makeContainer(
        FakeVideoPicker(() async => pathA),
        probeRunner((args) => throw StateError('runner-crash')),
      );

      await pick(c);

      // stack trace 要指到出錯的地方（這個測試檔）
      expectFailed(stateOf(c), [
        pathA,
        'runner-crash',
        'import_controller_test.dart',
      ]);
    });

    test('18. 開相簿丟出的不是系統錯誤（程式錯誤）→ 失敗，含內容和 stack trace', () async {
      final runner = okRunner();
      final c = makeContainer(
        FakeVideoPicker(() async => throw StateError('picker-crash')),
        runner,
      );

      await pick(c);

      expectFailed(stateOf(c), ['picker-crash', 'import_controller_test.dart']);
      expect(runner.probeCalls, isEmpty);
    });

    test('24. 中文、有空白的路徑原封不動交給 ffprobe', () async {
      const chinese = '/storage/emulated/0/Pictures/Gallery/owner/我/影片 01.mp4';
      final runner = okRunner();
      final c = makeContainer(FakeVideoPicker(() async => chinese), runner);

      await pick(c);

      expect(runner.probeCalls.single, contains(chinese));
      final state = stateOf(c);
      expect(state, isA<ImportLoaded>());
      expect((state as ImportLoaded).path, chinese);
    });

    test('12. 相簿回傳空白路徑 → 失敗，不當成取消', () async {
      for (final blank in ['', '   ']) {
        final runner = okRunner();
        final c = makeContainer(FakeVideoPicker(() async => blank), runner);

        await pick(c);

        expectFailed(stateOf(c), ['路徑是空白']);
        expect(runner.probeCalls, isEmpty);
      }
    });
  });

  group('D. 連續選', () {
    test('13. 已經讀到 A，再選 B 失敗 → 顯示失敗，不殘留 A', () async {
      final picker = FakeVideoPicker(() async => pathA);
      final c = makeContainer(
        picker,
        probeRunner(
          (args) => args.contains(pathA)
              ? okResult(args, probeJson())
              : failedResult(args, output: 'b-broken'),
        ),
      );
      await pick(c);
      expect(stateOf(c), isA<ImportLoaded>());

      picker.respond = () async => pathB;
      await pick(c);

      expectFailed(stateOf(c), [pathB, 'b-broken']);
    });

    test('14. 已經失敗，再選成功 → 顯示新的影片', () async {
      final picker = FakeVideoPicker(() async => pathA);
      final c = makeContainer(
        picker,
        probeRunner(
          (args) => args.contains(pathA)
              ? failedResult(args, output: 'a-broken')
              : okResult(args, probeJson()),
        ),
      );
      await pick(c);
      expect(stateOf(c), isA<ImportFailed>());

      picker.respond = () async => pathB;
      await pick(c);

      final state = stateOf(c);
      expect(state, isA<ImportLoaded>());
      expect((state as ImportLoaded).path, pathB);
    });

    test('15. 讀取中又按一次 → 第二次被忽略，相簿只開一次', () async {
      final picked = Completer<String?>();
      final picker = FakeVideoPicker(() => picked.future);
      final runner = okRunner();
      final c = makeContainer(picker, runner);

      final first = pick(c);
      await pick(c);
      expect(picker.calls, 1);

      picked.complete(pathA);
      await first;
      expect(stateOf(c), isA<ImportLoaded>());
      expect(runner.probeCalls, hasLength(1));
    });

    test('20. 開相簿出錯後再選 → 能成功（沒卡在讀取中）', () async {
      final picker = FakeVideoPicker(
        () async => throw PlatformException(code: 'boom'),
      );
      final c = makeContainer(picker, okRunner());
      await pick(c);
      expect(stateOf(c), isA<ImportFailed>());

      picker.respond = () async => pathA;
      await pick(c);

      expect(picker.calls, 2);
      expect(stateOf(c), isA<ImportLoaded>());
    });

    test('21. 按取消後再選 → 能成功（沒卡在讀取中）', () async {
      final picker = FakeVideoPicker(() async => null);
      final c = makeContainer(picker, okRunner());
      await pick(c);
      expect(stateOf(c), isA<ImportIdle>());

      picker.respond = () async => pathA;
      await pick(c);

      expect(picker.calls, 2);
      expect(stateOf(c), isA<ImportLoaded>());
    });

    test('23. 等 ffprobe 時又按一次 → 被忽略', () async {
      final probed = Completer<void>();
      final release = Completer<void>();
      final picker = FakeVideoPicker(() async => pathA);
      final runner = SlowProbeRunner(probed, release);
      final c = makeContainer(picker, runner);

      final first = pick(c);
      await probed.future;
      await pick(c);
      expect(picker.calls, 1);
      expect(runner.calls, 1);

      release.complete();
      await first;
      expect(stateOf(c), isA<ImportLoaded>());
    });

    test('25. 已經讀到 A，再選時開相簿出錯 → 顯示失敗，不殘留 A', () async {
      final picker = FakeVideoPicker(() async => pathA);
      final c = makeContainer(picker, okRunner());
      await pick(c);
      expect(stateOf(c), isA<ImportLoaded>());

      picker.respond = () async => throw PlatformException(code: 'second-boom');
      await pick(c);

      expectFailed(stateOf(c), ['second-boom']);
    });
  });

  group('E. 讀取途中被關掉', () {
    test('16. 等相簿時被丟掉 → 不丟例外，也不叫 ffprobe', () async {
      final picked = Completer<String?>();
      final runner = okRunner();
      final c = ProviderContainer(
        overrides: overridesFor(FakeVideoPicker(() => picked.future), runner),
      );

      final done = pick(c);
      c.dispose();
      picked.complete(pathA);

      await expectLater(done, completes);
      expect(runner.probeCalls, isEmpty);
    });

    test('17. 等 ffprobe 時被丟掉 → 不丟例外', () async {
      final probed = Completer<void>();
      final release = Completer<void>();
      final runner = SlowProbeRunner(probed, release);
      final c = ProviderContainer(
        overrides: overridesFor(FakeVideoPicker(() async => pathA), runner),
      );

      final done = pick(c);
      await probed.future;
      c.dispose();
      release.complete();

      await expectLater(done, completes);
    });

    test('26. 等相簿時被丟掉，之後相簿出錯 → 不丟例外', () async {
      final picked = Completer<String?>();
      final runner = okRunner();
      final c = ProviderContainer(
        overrides: overridesFor(FakeVideoPicker(() => picked.future), runner),
      );

      final done = pick(c);
      c.dispose();
      picked.completeError(PlatformException(code: 'late-boom'));

      await expectLater(done, completes);
      expect(runner.probeCalls, isEmpty);
    });

    test('27. 等相簿時被丟掉，之後按取消 → 不丟例外', () async {
      final picked = Completer<String?>();
      final runner = okRunner();
      final c = ProviderContainer(
        overrides: overridesFor(FakeVideoPicker(() => picked.future), runner),
      );

      final done = pick(c);
      c.dispose();
      picked.complete(null);

      await expectLater(done, completes);
      expect(runner.probeCalls, isEmpty);
    });

    test('28. 等 ffprobe 時被丟掉，之後 ffprobe 失敗 → 不丟例外', () async {
      final probed = Completer<void>();
      final release = Completer<void>();
      final runner = SlowProbeRunner(
        probed,
        release,
        respond: (args) => failedResult(args, output: 'late-fail'),
      );
      final c = ProviderContainer(
        overrides: overridesFor(FakeVideoPicker(() async => pathA), runner),
      );

      final done = pick(c);
      await probed.future;
      c.dispose();
      release.complete();

      await expectLater(done, completes);
    });
  });
}
