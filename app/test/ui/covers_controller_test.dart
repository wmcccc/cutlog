/// 封面控制器：照順序一次做一張、錄影／匯出中先等、失敗留記號（案例 63、67～70）。
library;

import 'package:app/logic/clip.dart';
import 'package:app/media/cover_maker.dart';
import 'package:app/ui/covers_controller.dart';
import 'package:app/ui/export_controller.dart';
import 'package:app/ui/import_controller.dart';
import 'package:app/ui/timeline_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_export.dart';
import 'fake_trim.dart';

Clip rec(int n, {int start = 0}) =>
    Clip(file: '/videos/rec_$n.mp4', start: start, end: start + 100);

late FakeTimelineStore store;
late FakeCoverMaker maker;

ProviderContainer make({FakeExportController? export}) {
  final c = ProviderContainer.test(
    overrides: [
      ...trimOverrides(store: store, covers: maker, readyTimeline: false),
      fakeExport(export),
    ],
  );
  c.listen(coversControllerProvider, (_, _) {});
  return c;
}

Future<void> load(ProviderContainer c) async {
  await c.read(timelineControllerProvider.notifier).load();
  await pumpEventQueue();
}

CoversState covers(ProviderContainer c) => c.read(coversControllerProvider);

void main() {
  setUp(() {
    store = FakeTimelineStore();
    maker = FakeCoverMaker();
  });

  test('67. 20 段：每段做一張，照時間軸順序、一次一張', () async {
    store.stored = [for (var i = 0; i < 20; i++) rec(i)];
    final c = make();
    await load(c);

    expect(maker.made, [for (var i = 0; i < 20; i++) 'rec_$i@0.jpg']);
    expect(covers(c).ready, hasLength(20));
    expect(covers(c).errors, isEmpty);
  });

  test('原檔讀不到：不用舊封面，記下錯誤和檔案，其他段照做', () async {
    store.stored = [rec(1), rec(2), rec(2, start: 30), rec(3)];
    final c = ProviderContainer.test(
      overrides: [
        ...trimOverrides(
          store: store,
          covers: maker,
          readyTimeline: false,
          missing: {rec(2).file},
        ),
        fakeExport(),
      ],
    );
    c.listen(coversControllerProvider, (_, _) {});
    await load(c);

    expect(maker.made, ['rec_1@0.jpg', 'rec_3@0.jpg']);
    expect(covers(c).ready.keys, ['rec_1@0.jpg', 'rec_3@0.jpg']);
    // errors 會整段顯示在頁面上；讀不到原檔只要格子上的圖示
    expect(covers(c).errors, isEmpty);
    expect(covers(c).unreadable, {rec(2).file});
  });

  test('黑白：不做封面、不檢查原檔，永遠不會變成壞片段；照片原檔不見會標壞', () async {
    store.stored = [
      Clip.black(frames: 60),
      Clip.white(frames: 60),
      Clip.photo('/p/gone.jpg', frames: 180),
      rec(1),
    ];
    final c = ProviderContainer.test(
      overrides: [
        ...trimOverrides(
          store: store,
          covers: maker,
          readyTimeline: false,
          // 就算空檔名被當成不存在，黑白也不該受影響
          missing: {'', '/p/gone.jpg'},
        ),
        fakeExport(),
      ],
    );
    c.listen(coversControllerProvider, (_, _) {});
    await load(c);

    expect(maker.made, ['rec_1@0.jpg']);
    expect(covers(c).unreadable, {'/p/gone.jpg'});
    expect(covers(c).errors, isEmpty);
  });

  test('63. 封面對應的是剪點開頭；同一支改了開頭會再做一張', () async {
    store.stored = [rec(1, start: 12)];
    final c = make();
    await load(c);
    expect(maker.made, ['rec_1@12.jpg']);

    await c
        .read(timelineControllerProvider.notifier)
        .replaceAt(
          0,
          const Clip(file: '/videos/rec_1.mp4', start: 30, end: 200),
        );
    await pumpEventQueue();
    expect(maker.made, ['rec_1@12.jpg', 'rec_1@30.jpg']);
  });

  test('64. 只改結尾：不重做', () async {
    store.stored = [rec(1, start: 12)];
    final c = make();
    await load(c);

    await c
        .read(timelineControllerProvider.notifier)
        .replaceAt(
          0,
          const Clip(file: '/videos/rec_1.mp4', start: 12, end: 80),
        );
    await pumpEventQueue();
    expect(maker.made, ['rec_1@12.jpg']);
  });

  test('新錄一段：只做新的那段', () async {
    store.stored = [rec(1)];
    final c = make();
    await load(c);

    await c.read(timelineControllerProvider.notifier).append(rec(2));
    await pumpEventQueue();

    expect(maker.made, ['rec_1@0.jpg', 'rec_2@0.jpg']);
  });

  test('68. 匯出中先等；結束後做完', () async {
    store.stored = [rec(1), rec(2)];
    final export = FakeExportController(
      const ExportState(checked: true, phase: ExportPhase.exporting),
    );
    final c = make(export: export);
    await load(c);
    expect(maker.made, isEmpty);

    export.show(const ExportState(checked: true));
    await pumpEventQueue();
    expect(maker.made, ['rec_1@0.jpg', 'rec_2@0.jpg']);
  });

  test('69. 失敗：該格留下完整錯誤，其他照做，不重試', () async {
    store.stored = [rec(1), rec(2), rec(3)];
    maker.errors['rec_2@0.jpg'] = const CoverException('FFmpeg 輸出 QQQ');
    final c = make();
    await load(c);

    expect(covers(c).ready.keys, ['rec_1@0.jpg', 'rec_3@0.jpg']);
    expect(covers(c).errors['rec_2@0.jpg'], contains('FFmpeg 輸出 QQQ'));
    expect(maker.made.where((n) => n == 'rec_2@0.jpg'), hasLength(1));
  });

  test('69b. 丟出的不是 CoverException：照樣記下完整例外', () async {
    store.stored = [rec(1)];
    maker.errors['rec_1@0.jpg'] = StateError('怪錯誤');
    final c = make();
    await load(c);
    expect(covers(c).errors['rec_1@0.jpg'], contains('怪錯誤'));
  });

  test('70. 開 app 整理好後清一次沒用到的封面；清不掉的顯示出來', () async {
    store.stored = [rec(1), rec(2)];
    maker.removeFailures = ['刪不掉沒用到的封面 /covers/old.jpg'];
    final c = make();
    await load(c);

    expect(maker.removedFor, [
      ['rec_1@0.jpg', 'rec_2@0.jpg'],
    ]);
    expect(c.read(startupNotesProvider), contains('刪不掉沒用到的封面 /covers/old.jpg'));
  });

  test('時間軸壞掉：不做封面、不清封面', () async {
    store.loadError = StateError('壞');
    final c = make();
    await load(c);
    expect(maker.made, isEmpty);
    expect(maker.removedFor, isEmpty);
  });

  test('畫面關掉後才做完：不丟例外', () async {
    store.stored = [rec(1)];
    final c = make();
    await load(c);
    c.dispose();
  });
}
