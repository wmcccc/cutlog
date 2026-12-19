import 'package:app/data/app_database.dart';
import 'package:app/data/timeline_store.dart';
import 'package:app/logic/clip.dart';
import 'package:app/ui/export_controller.dart';
import 'package:app/ui/import_controller.dart';
import 'package:app/ui/timeline_controller.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../media/fake_content_videos.dart';
import '../media/fake_media_runner.dart';
import 'fake_trim.dart';

const recA = Clip(file: '/videos/rec_1.mp4', start: 0, end: 862);
const gallery = Clip(file: 'content://media/7', start: 12, end: 301);

List<String> d(List<Clip>? clips) => [
  for (final c in clips ?? const <Clip>[]) '${c.file} ${c.start}-${c.end}',
];

void main() {
  late AppDatabase db;
  late TimelineStore store;
  late FakeVideoKeeper keeper;
  late FakeContentVideos content;
  late ProviderContainer container;

  TimelineState state() => container.read(timelineControllerProvider);
  TimelineController controller() =>
      container.read(timelineControllerProvider.notifier);

  /// 一個新的容器 = 重開 app（資料庫沿用）。
  Future<void> openApp() async {
    container = ProviderContainer.test(
      overrides: [
        timelineStoreProvider.overrideWithValue(store),
        fontStoreProvider.overrideWithValue(FakeFontStore()),
        videoKeeperProvider.overrideWithValue(keeper),
        contentVideosProvider.overrideWithValue(content),
        // 讀得到影片：找回錄影時才真的會加回時間軸
        mediaRunnerProvider.overrideWithValue(
          FakeMediaRunner(
            onFfmpeg: (a, c) async => throw StateError('不該執行 FFmpeg'),
            onProbe: (args) => okResult(args, probeJson()),
          ),
        ),
      ],
    );
    await controller().startup();
  }

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    store = TimelineStore(db);
    keeper = FakeVideoKeeper();
    content = FakeContentVideos();
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  test('分割、刪除、改頭尾、加一段都能連續復原再重做', () async {
    await openApp();
    expect(state().canUndo, isFalse);
    await controller().append(recA);
    await controller().split(0, recA, 100);
    const first = Clip(file: '/videos/rec_1.mp4', start: 0, end: 100);
    await controller().remove(0, first);
    const second = Clip(file: '/videos/rec_1.mp4', start: 100, end: 862);
    await controller().replaceAt(
      0,
      const Clip(file: '/videos/rec_1.mp4', start: 200, end: 862),
    );
    final end = d(state().clips);

    await controller().undo();
    expect(d(state().clips), d([second]));
    await controller().undo();
    expect(d(state().clips), d([first, second]));
    await controller().undo();
    await controller().undo();
    expect(state().clips, isEmpty);
    expect(state().canUndo, isFalse);
    await controller().undo(); // 沒得復原：不出錯

    for (var i = 0; i < 4; i++) {
      await controller().redo();
    }
    expect(d(state().clips), end);
    expect(d(await store.load()), end);
    expect(state().canRedo, isFalse);
  });

  test('換順序：存進資料庫、重開還在；復原重做；原位不動不留復原步驟', () async {
    await store.save([recA, gallery]);
    await openApp();
    await controller().move(0, 1, recA);
    expect(d(state().clips), d([gallery, recA]));
    expect(d(await store.load()), d([gallery, recA]));

    await controller().undo();
    expect(d(state().clips), d([recA, gallery]));
    await controller().redo();
    expect(d(state().clips), d([gallery, recA]));

    container.dispose();
    await openApp();
    expect(d(state().clips), d([gallery, recA]));
    expect(state().canUndo, isFalse, reason: '重開後不能復原');

    await controller().move(1, 1, recA);
    expect(state().canUndo, isFalse, reason: '原位不動不是一步');
  });

  test('換順序：對不上畫面上那段就丟錯，順序和資料庫都不變', () async {
    await store.save([recA, gallery]);
    await openApp();
    await expectLater(
      controller().move(0, 1, gallery),
      throwsA(isA<ClipException>()),
    );
    expect(d(state().clips), d([recA, gallery]));
    expect(d(await store.load()), d([recA, gallery]));
    expect(state().canUndo, isFalse);
  });

  test('換完順序、復原後：匯出用的是復原後的順序', () async {
    await store.save([recA, gallery]);
    await openApp();
    await controller().move(0, 1, recA);
    expect(d(container.read(exportableClipsProvider)), d([gallery, recA]));
    await controller().undo();
    expect(d(container.read(exportableClipsProvider)), d([recA, gallery]));
  });

  test('重開 app：不能復原；刪掉的錄影刪檔、不找回；相簿權限放掉', () async {
    await store.save([recA, gallery]);
    content.held.addAll([gallery.file]);
    await openApp();
    await controller().remove(1, gallery);
    await controller().remove(0, recA);
    expect(keeper.released, isEmpty, reason: '這次開著的期間不能刪');
    expect(content.released, isEmpty);

    container.dispose();
    keeper.orphans = [recA.file];
    keeper.leftoverFiles = [recA.file];
    await openApp();
    expect(state().canUndo, isFalse);
    expect(state().clips, isEmpty);
    expect(keeper.released, [recA.file]);
    expect(content.released, [gallery.file]);
    expect(await store.pendingDeletes(), isEmpty);
  });

  test('刪了又復原：重開後檔案還在、片段還在', () async {
    await store.save([recA]);
    await openApp();
    await controller().remove(0, recA);
    await controller().undo();
    container.dispose();
    keeper.leftoverFiles = [recA.file];
    await openApp();
    expect(keeper.released, isEmpty);
    expect(d(state().clips), d([recA]));
  });

  test('刪不掉：寫進提示、下次再試，也不找回', () async {
    await store.save([recA]);
    await openApp();
    await controller().remove(0, recA);
    container.dispose();
    keeper
      ..orphans = [recA.file]
      ..leftoverFiles = [recA.file]
      ..releaseProblem = '刪不掉';
    await openApp();
    expect(state().clips, isEmpty);
    expect(container.read(startupNotesProvider), contains('刪不掉'));
    expect(await store.pendingDeletes(), {recA.file});
  });

  test('開 app 自動找回的錄影不能復原', () async {
    keeper.orphans = [recA.file];
    container = ProviderContainer.test(
      overrides: [
        timelineStoreProvider.overrideWithValue(store),
        fontStoreProvider.overrideWithValue(FakeFontStore()),
        videoKeeperProvider.overrideWithValue(keeper),
        contentVideosProvider.overrideWithValue(content),
        mediaRunnerProvider.overrideWithValue(
          FakeMediaRunner(
            onFfmpeg: (a, c) async => throw StateError('不該執行 FFmpeg'),
            onProbe: (args) => okResult(args, probeJson()),
          ),
        ),
      ],
    );
    await controller().startup();
    expect(state().clips, hasLength(1));
    expect(state().canUndo, isFalse);
  });

  test('匯出用的是復原後的時間軸', () async {
    await openApp();
    await controller().append(recA);
    await controller().append(gallery);
    await controller().undo();
    expect(d(container.read(exportableClipsProvider)), d([recA]));
  });

  test('同一次開著：刪掉的錄影在清空時間軸後也不找回', () async {
    await store.save([recA]);
    await openApp();
    await controller().remove(0, recA);
    keeper.orphans = [recA.file];
    await controller().clear();
    expect(state().clips, isEmpty);
    expect(state().canUndo, isFalse);
    expect(keeper.released, isEmpty, reason: '下次開 app 才刪');
  });

  test('刪掉的影片紀錄壞了：提示、重設、不刪任何檔，之後還能編輯', () async {
    await store.save([recA]);
    await db.customStatement(
      "INSERT INTO timelines (id, json) VALUES (2, '壞掉')",
    );
    await openApp();
    expect(container.read(startupNotesProvider).join(), contains('刪掉的影片紀錄壞了'));
    expect(keeper.released, isEmpty);
    await controller().remove(0, recA);
    expect(await store.pendingDeletes(), {recA.file});
  });

  test('舊版匯入時複製進來的 video_ 檔：刪掉後下次開 app 也刪', () async {
    const old = Clip(file: '/videos/video_9.mp4', start: 0, end: 60);
    await store.save([old]);
    await openApp();
    await controller().remove(0, old);
    container.dispose();
    keeper.leftoverFiles = [old.file];
    await openApp();
    expect(keeper.released, [old.file]);
  });

  test('改時間軸失敗：不記進復原紀錄', () async {
    final fake = FakeTimelineStore()..stored = [recA];
    container = ProviderContainer.test(
      overrides: [
        timelineStoreProvider.overrideWithValue(fake),
        fontStoreProvider.overrideWithValue(FakeFontStore()),
        videoKeeperProvider.overrideWithValue(keeper),
        contentVideosProvider.overrideWithValue(content),
      ],
    );
    await controller().startup();
    fake.saveError = StateError('寫不進去');
    await expectLater(controller().remove(0, recA), throwsStateError);
    expect(state().canUndo, isFalse);
    expect(d(state().clips), d([recA]));
  });

  test('復原存檔失敗：畫面不變，之後還能再復原', () async {
    final fake = FakeTimelineStore()..stored = [recA];
    container = ProviderContainer.test(
      overrides: [
        timelineStoreProvider.overrideWithValue(fake),
        fontStoreProvider.overrideWithValue(FakeFontStore()),
        videoKeeperProvider.overrideWithValue(keeper),
        contentVideosProvider.overrideWithValue(content),
      ],
    );
    await controller().startup();
    await controller().remove(0, recA);
    fake.saveError = StateError('寫不進去');
    await expectLater(controller().undo(), throwsStateError);
    expect(state().clips, isEmpty);
    expect(state().canUndo, isTrue);
    fake.saveError = null;
    await controller().undo();
    expect(d(state().clips), d([recA]));
  });
}
