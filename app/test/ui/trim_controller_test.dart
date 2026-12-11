/// 打開時間軸上的一段（docs/archive/02-recording.md 6c 的案例 33～50）和剪點只存回那一段。
library;

import 'dart:async';

import 'package:app/logic/clip.dart';
import 'package:app/media/media_runner.dart';
import 'package:app/ui/export_controller.dart';
import 'package:app/ui/import_controller.dart';
import 'package:app/ui/timeline_controller.dart';
import 'package:app/ui/trim_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import '../media/fake_content_videos.dart';
import '../media/fake_media_runner.dart';
import 'fake_export.dart';
import 'fake_trim.dart';
import 'fake_video_picker.dart';

const pathA = '/data/a.mp4';
const pathB = '/data/b.mp4';

/// probeJson 預設 14.400 秒 = 864 格。
const length = 864;

const clipA = Clip(file: pathA, start: 0, end: length);
const clipB = Clip(file: pathB, start: 60, end: 600);

late FakeTimelineStore store;
late FakeVideoKeeper keeper;
late FakeVideoPicker picker;
late FakeContentVideos content;

/// 每支影片各自回報的 ffprobe 結果（沒列的用預設 14.4 秒）；
/// [gates] 有放東西的路徑，ffprobe 要等放行才回。
final probes = <String, MediaResult Function(List<String>)>{};
final gates = <String, Completer<void>>{};

class PathRunner implements MediaRunner {
  @override
  FfmpegJob startFfmpeg(List<String> arguments) =>
      throw StateError('不該執行 FFmpeg');

  @override
  Future<MediaResult> runFfprobe(List<String> arguments) async {
    final path = arguments.firstWhere(
      (a) =>
          probes.containsKey(a) ||
          gates.containsKey(a) ||
          a.startsWith('/') ||
          a.startsWith('content:'),
      orElse: () => '',
    );
    if (gates[path] case final gate?) await gate.future;
    return probes[path]?.call(arguments) ?? okResult(arguments, probeJson());
  }
}

ProviderContainer make({List<Override> extra = const []}) {
  final c = ProviderContainer.test(
    overrides: [
      videoPickerProvider.overrideWithValue(picker),
      mediaRunnerProvider.overrideWithValue(PathRunner()),
      ...trimOverrides(store: store, keeper: keeper, content: content),
      ...extra,
    ],
  );
  // 跟畫面一樣一直看著，剪點控制器才會存在
  c.listen(trimControllerProvider, (_, _) {});
  return c;
}

ImportState opened(ProviderContainer c) => c.read(importControllerProvider);
TrimState trim(ProviderContainer c) => c.read(trimControllerProvider);
TrimReady ready(ProviderContainer c) => trim(c) as TrimReady;
TrimController trimmer(ProviderContainer c) =>
    c.read(trimControllerProvider.notifier);
List<Clip> clips(ProviderContainer c) =>
    c.read(timelineControllerProvider).clips;

Future<void> load(ProviderContainer c) async {
  await c.read(timelineControllerProvider.notifier).load();
}

Future<void> open(ProviderContainer c, int index) async {
  await c.read(importControllerProvider.notifier).open(index);
  await pumpEventQueue();
}

Future<void> pick(ProviderContainer c, [String? path]) async {
  if (path != null) picker.respond = () async => path;
  await c.read(importControllerProvider.notifier).pick();
  await pumpEventQueue();
}

Duration seconds(int s) => Duration(seconds: s);

List<String> describe(List<Clip>? list) => [
  for (final c in list ?? const <Clip>[]) '${c.file} ${c.start}-${c.end}',
];

void expectFailed(ProviderContainer c, List<String> keywords) {
  expect(
    opened(c),
    isA<ImportFailed>().having(
      (s) => s.message,
      'message',
      allOf([for (final k in keywords) contains(k)]),
    ),
  );
}

void main() {
  setUp(() {
    store = FakeTimelineStore();
    keeper = FakeVideoKeeper();
    content = FakeContentVideos();
    picker = FakeVideoPicker(() async => pathA);
    probes.clear();
    gates.clear();
  });

  group('打開一段（33～43）', () {
    test('33. 打開第 2 段：ffprobe 讀那段，剪點是那段存的', () async {
      store.stored = [clipA, clipB];
      final c = make();
      await load(c);

      await open(c, 1);

      final state = opened(c) as ImportLoaded;
      expect((state.path, state.index), (pathB, 1));
      expect((ready(c).clip.start, ready(c).clip.end), (60, 600));
      expect(ready(c).index, 1);
    });

    test('34. 讀取中：狀態是「讀取中」而且知道是第幾段', () async {
      store.stored = [clipA];
      final c = make();
      await load(c);
      final gate = gates[pathA] = Completer<void>();

      final done = c.read(importControllerProvider.notifier).open(0);
      expect(
        opened(c),
        isA<ImportLoading>().having((s) => s.index, 'index', 0),
      );
      gate.complete();
      await done;
      expect(opened(c), isA<ImportLoaded>());
    });

    test('35. 檔案打不開：完整錯誤含路徑；不刪檔、不改資料庫', () async {
      store.stored = [clipA];
      probes[pathA] = (args) => failedResult(args, output: '找不到檔案 XYZ');
      final c = make();
      await load(c);

      await open(c, 0);

      expectFailed(c, [pathA, '找不到檔案 XYZ']);
      expect((opened(c) as ImportFailed).index, 0);
      expect(keeper.released, isEmpty);
      expect(store.saved, isEmpty);
      expect(trim(c), isA<TrimNone>());
    });

    test('36. 剪點超過長度、路徑空白：完整錯誤，不偷偷修', () async {
      store.stored = [
        const Clip(file: pathA, start: 0, end: 9999),
        const Clip(file: '  ', start: 0, end: 10),
      ];
      final c = make();
      await load(c);

      await open(c, 0);
      expectFailed(c, ['9999', pathA]);

      await open(c, 1);
      expectFailed(c, ['路徑是空的']);
      expect(store.saved, isEmpty);
    });

    test('37. A 還在讀又點 B：最後是 B；A 晚回來不蓋掉', () async {
      store.stored = [clipA, clipB];
      final c = make();
      await load(c);
      final gate = gates[pathA] = Completer<void>();

      final first = c.read(importControllerProvider.notifier).open(0);
      await open(c, 1);
      expect((opened(c) as ImportLoaded).index, 1);

      gate.complete();
      await first;
      await pumpEventQueue();
      expect((opened(c) as ImportLoaded).index, 1);
      expect(ready(c).path, pathB);
    });

    test('38. 點已經打開的同一段：不重做；讀取中再點同一段也不重做', () async {
      store.stored = [clipA];
      final c = make();
      await load(c);
      await open(c, 0);
      final first = opened(c);

      await open(c, 0);
      expect(identical(opened(c), first), isTrue);

      final other = make();
      await load(other);
      final gate = gates[pathA] = Completer<void>();
      final a = other.read(importControllerProvider.notifier).open(0);
      final b = other.read(importControllerProvider.notifier).open(0);
      gate.complete();
      await Future.wait([a, b]);
      expect(opened(other), isA<ImportLoaded>());
    });

    test('39. B 失敗：顯示 B 的錯誤，不殘留 A', () async {
      store.stored = [clipA, clipB];
      probes[pathB] = (args) => failedResult(args, output: 'B 壞掉了');
      final c = make();
      await load(c);
      await open(c, 0);

      await open(c, 1);

      expectFailed(c, ['B 壞掉了']);
      expect(trim(c), isA<TrimNone>());
    });

    test('40. 匯出中叫打開：忽略', () async {
      store.stored = [clipA];
      final c = make(
        extra: [
          fakeExport(
            FakeExportController(
              const ExportState(checked: true, phase: ExportPhase.exporting),
            ),
          ),
        ],
      );
      await load(c);

      await open(c, 0);

      expect(opened(c), isA<ImportIdle>());
    });

    test('41. 打開途中畫面關掉：不丟例外', () async {
      store.stored = [clipA];
      final c = make();
      await load(c);
      final gate = gates[pathA] = Completer<void>();
      final done = c.read(importControllerProvider.notifier).open(0);

      c.dispose();
      gate.complete();
      await done;
    });

    test('42. 幀率 60.024、長度不是整格：格數照 ffprobe 算', () async {
      store.stored = [const Clip(file: pathA, start: 0, end: 100)];
      probes[pathA] = (args) => okResult(
        args,
        probeJson(
          duration: '1.700000',
          rFrameRate: '60024/1000',
          avgFrameRate: '60024/1000',
        ),
      );
      final c = make();
      await load(c);

      await open(c, 0);

      // 1.7 秒 × 60 = 102 格
      expect((opened(c) as ImportLoaded).info.lengthInFrames, 102);
    });

    test('43. 開 app 讀完時間軸：不自動打開任何一段、不讀影片', () async {
      store.stored = [clipA, clipB];
      final c = make();

      await load(c);

      expect(opened(c), isA<ImportIdle>());
      expect(trim(c), isA<TrimNone>());
    });
  });

  group('剪點只存回那一段（44～50）', () {
    test('44. 改剪點只改打開的那段，其他段不變', () async {
      store.stored = [clipA, clipB];
      final c = make();
      await load(c);
      await open(c, 1);

      await trimmer(c).setStart(seconds(2)); // 120 格

      expect(describe(store.stored), ['$pathA 0-$length', '$pathB 120-600']);
      expect(describe(clips(c)), describe(store.stored));
    });

    test('45. 打開時不重存', () async {
      store.stored = [clipA, clipB];
      final c = make();
      await load(c);
      await open(c, 0);
      await open(c, 1);
      expect(store.saved, isEmpty);
    });

    test('46. 換段不刪任何影片', () async {
      store.stored = [clipA, clipB];
      final c = make();
      await load(c);
      await open(c, 0);
      await open(c, 1);
      await open(c, 0);
      expect(keeper.released, isEmpty);
    });

    test('47. 連改：最後存的是最新的', () async {
      store.stored = [clipA];
      final c = make();
      await load(c);
      await open(c, 0);

      final first = trimmer(c).setStart(seconds(1));
      final second = trimmer(c).setStart(seconds(2));
      await Future.wait([first, second]);

      expect(store.stored!.single.start, 120);
      expect(clips(c).single.start, 120);
    });

    test('48. 改完馬上換段：存在原段，存檔失敗的訊息不出現在新段', () async {
      store.stored = [clipA, clipB];
      final c = make();
      await load(c);
      await open(c, 0);
      final gate = store.saveGate = Completer<void>();
      store.saveError = StateError('慢慢才失敗');
      final saving = trimmer(c).setStart(seconds(1));
      await pumpEventQueue();

      await open(c, 1);
      gate.complete();
      await saving;
      await pumpEventQueue();

      expect(ready(c).index, 1);
      expect(ready(c).saveError, isNull);
    });

    test('48b. 改完馬上換段（存成功）：資料庫改的是原段', () async {
      store.stored = [clipA, clipB];
      final c = make();
      await load(c);
      await open(c, 0);
      final gate = store.saveGate = Completer<void>();
      final saving = trimmer(c).setStart(seconds(1));
      await pumpEventQueue();

      await open(c, 1);
      gate.complete();
      await saving;

      expect(describe(store.stored), ['$pathA 60-$length', '$pathB 60-600']);
      expect(ready(c).clip.start, 60); // 新段（B）的剪點不被影響
      expect(ready(c).path, pathB);
    });

    test('49. 存失敗：完整錯誤＋「還沒存」，下次改再試、成功就清掉', () async {
      store.stored = [clipA];
      final c = make();
      await load(c);
      await open(c, 0);
      store.saveError = StateError('磁碟滿了');

      await trimmer(c).setStart(seconds(1));
      expect(ready(c).saveError, allOf(contains('還沒存'), contains('磁碟滿了')));
      expect(ready(c).clip.start, 60, reason: '畫面上的剪點留著');

      store.saveError = null;
      await trimmer(c).setStart(seconds(2));
      expect(ready(c).saveError, isNull);
      expect(store.stored!.single.start, 120);
    });

    test('50. 那段已不是同一支影片：完整錯誤、不改到別段', () async {
      store.stored = [clipA, clipB];
      final c = make();
      await load(c);
      await open(c, 0);
      // 打開之後，存檔被別處改掉（第 1 段換成別支影片）
      store.stored = [clipB, clipB];

      await trimmer(c).setStart(seconds(1));

      expect(ready(c).saveError, contains('別支影片'));
      expect(describe(store.stored), ['$pathB 60-600', '$pathB 60-600']);
    });
  });

  group('設剪點的規則', () {
    test('開頭 ≥ 結尾 → 顯示原因，剪點不變、不存；下一次成功就清掉訊息', () async {
      store.stored = [clipA];
      final c = make();
      await load(c);
      await open(c, 0);
      await trimmer(c).setEnd(seconds(5));
      store.saved.clear();

      await trimmer(c).setStart(seconds(6));
      expect(ready(c).message, isNotNull);
      expect(store.saved, isEmpty);

      await trimmer(c).setStart(seconds(1));
      expect(ready(c).message, isNull);
    });

    test('超過影片結尾 → 對齊並寫「已對齊影片結尾」', () async {
      store.stored = [clipA];
      final c = make();
      await load(c);
      await open(c, 0);

      await trimmer(c).setEnd(seconds(15));

      expect(ready(c).message, '已對齊影片結尾');
      expect(ready(c).clip.end, length);
    });

    test('還沒打開任何一段時按 → 什麼都不做', () async {
      final c = make();
      await trimmer(c).setStart(seconds(1));
      expect(trim(c), isA<TrimNone>());
      expect(store.saved, isEmpty);
    });

    test('時間軸被清空 → 打開的那段關掉，剪點不寫回（90）', () async {
      store.stored = [clipA];
      final c = make();
      await load(c);
      await open(c, 0);

      await c.read(timelineControllerProvider.notifier).clear();
      await pumpEventQueue();

      expect(opened(c), isA<ImportIdle>());
      expect(trim(c), isA<TrimNone>());
      expect(store.stored, isEmpty);
    });

    test('還在讀某段時被清空：讀完丟掉不打開（91）', () async {
      store.stored = [clipA];
      final c = make();
      await load(c);
      final gate = gates[pathA] = Completer<void>();
      final opening = c.read(importControllerProvider.notifier).open(0);

      await c.read(timelineControllerProvider.notifier).clear();
      gate.complete();
      await opening;
      await pumpEventQueue();

      expect(opened(c), isA<ImportIdle>());
    });

    test('畫面關掉後存檔才回來 → 不丟例外，資料照樣寫完', () async {
      store.stored = [clipA];
      final c = make();
      await load(c);
      await open(c, 0);
      final gate = store.saveGate = Completer<void>();
      final done = trimmer(c).setStart(seconds(1));
      await pumpEventQueue();

      c.dispose();
      gate.complete();
      await done;

      expect(store.stored!.single.start, 60);
    });
  });

  group('匯入加到最後面（54～61、102～107）', () {
    const uri = 'content://media/picker/0/p/media/1000';

    setUp(() => picker.respond = () async => uri);

    test('54／106. 要權限 → 加到最後 → 自動打開；不複製任何檔案', () async {
      store.stored = [clipB];
      final c = make();
      await load(c);

      await pick(c);

      expect(describe(clips(c)), ['$pathB 60-600', '$uri 0-$length']);
      expect(describe(store.stored), describe(clips(c)));
      final state = opened(c) as ImportLoaded;
      expect((state.index, state.path), (1, uri));
      expect(ready(c).index, 1);
      expect(content.held, {uri});
      expect(keeper.kept, isEmpty);
    });

    test('55／98. 按取消：時間軸與已打開的段不變', () async {
      store.stored = [clipA];
      final c = make();
      await load(c);
      await open(c, 0);
      final before = opened(c);

      picker.respond = () async => null;
      await pick(c);

      expect(opened(c), same(before));
      expect(describe(clips(c)), ['$pathA 0-$length']);
      expect(content.taken, isEmpty);
    });

    test('56／102／125. 讀不到、不到 1 格、是照片：不要權限、不加段、完整錯誤', () async {
      final c = make();
      await load(c);
      probes[uri] = (args) => failedResult(args, output: '壞檔 QQ');
      await pick(c);
      expectFailed(c, ['壞檔 QQ', uri]);

      probes[uri] = (args) => okResult(args, probeJson(duration: '0.010000'));
      await pick(c);
      expectFailed(c, ['影片太短']);

      // 照片：有「影像串流」但沒有位元率
      probes[uri] = (args) => okResult(
        args,
        '{"streams":[{"codec_type":"video","width":4000,"height":3000,'
        '"avg_frame_rate":"25/1","duration":"0.040000"}]}',
      );
      await pick(c);
      expectFailed(c, ['位元率']);

      expect(content.taken, isEmpty);
      expect(clips(c), isEmpty);
    });

    test('57／103. 要權限失敗：完整錯誤、不加段', () async {
      content.takeError = StateError('系統不給權限');
      final c = make();
      await load(c);

      await pick(c);

      expectFailed(c, ['系統不給權限', uri]);
      expect(clips(c), isEmpty);
      expect(store.saved, isEmpty);
    });

    test('58／104. 加段失敗：放掉權限、顯示錯誤', () async {
      store.saveError = StateError('資料庫滿了');
      final c = make();
      await load(c);

      await pick(c);

      expectFailed(c, ['資料庫滿了', '加不進時間軸']);
      expect(content.released, [uri]);
      expect(clips(c), isEmpty);
    });

    test('104. 放權限也失敗：兩個錯誤都顯示', () async {
      store.saveError = StateError('資料庫滿了');
      content.releaseError = StateError('放不掉 ZZ');
      final c = make();
      await load(c);

      await pick(c);

      expectFailed(c, ['資料庫滿了', '放不掉 ZZ']);
    });

    test('105. 同一支匯入兩次：兩段同一個位置；第二次加段失敗時不放權限', () async {
      final c = make();
      await load(c);

      await pick(c);
      await pick(c);
      expect(clips(c).map((e) => e.file), [uri, uri]);

      store.saveError = StateError('資料庫滿了');
      await pick(c);

      expectFailed(c, ['資料庫滿了']);
      expect(content.released, isEmpty);
      expect(content.held, {uri});
    });

    test('59／99. 匯入中再按：忽略', () async {
      final c = make();
      await load(c);
      final gate = Completer<String?>();
      picker.respond = () => gate.future;
      final first = c.read(importControllerProvider.notifier).pick();
      final second = c.read(importControllerProvider.notifier).pick();
      gate.complete(uri);
      await Future.wait([first, second]);

      expect(clips(c), hasLength(1));
      expect(picker.calls, 1);
    });

    test('60. 匯入中剛好錄好一段：兩段都在，自動打開匯入的', () async {
      final c = make();
      await load(c);
      final gate = Completer<String?>();
      picker.respond = () => gate.future;
      final importing = c.read(importControllerProvider.notifier).pick();
      await pumpEventQueue();

      // 錄影存好一段（走同一個時間軸控制器）
      await c
          .read(timelineControllerProvider.notifier)
          .append(
            const Clip(file: '/files/videos/rec_9.mp4', start: 0, end: 30),
          );
      gate.complete(uri);
      await importing;

      expect(clips(c), hasLength(2));
      final state = opened(c) as ImportLoaded;
      expect(state.path, uri);
      expect(state.index, 1);
    });

    test('115. 時間軸混合錄影、舊的匯入檔、相簿位置：都打得開', () async {
      const files = [
        '/files/videos/rec_1.mp4',
        '/files/videos/video_1.mp4',
        uri,
      ];
      store.stored = [for (final f in files) Clip(file: f, start: 0, end: 60)];
      final c = make();
      await load(c);

      for (var i = 0; i < files.length; i++) {
        await open(c, i);
        expect((opened(c) as ImportLoaded).path, files[i]);
      }
    });

    test('120／128. 原片被刪或權限被收回：完整錯誤，不改資料庫', () async {
      store.stored = [const Clip(file: uri, start: 0, end: 60)];
      probes[uri] = (args) =>
          failedResult(args, output: 'SecurityException 77');
      final c = make();
      await load(c);

      await open(c, 0);

      expectFailed(c, ['打不開第 1 段', uri, 'SecurityException 77']);
      expect(store.saved, isEmpty);
      expect(content.released, isEmpty);
    });
  });
}
