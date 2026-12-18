import 'package:app/data/app_database.dart';
import 'package:app/data/timeline_store.dart';
import 'package:app/logic/clip.dart';
import 'package:app/logic/text_item.dart';
import 'package:app/ui/import_controller.dart';
import 'package:app/ui/timeline_controller.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../logic/text_helpers.dart';
import '../media/fake_content_videos.dart';
import '../media/fake_media_runner.dart';
import 'fake_trim.dart';

const recA = Clip(file: '/videos/rec_1.mp4', start: 0, end: 862);
const recB = Clip(file: '/videos/rec_2.mp4', start: 0, end: 240);

void main() {
  late AppDatabase db;
  late TimelineStore store;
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
        videoKeeperProvider.overrideWithValue(FakeVideoKeeper()),
        contentVideosProvider.overrideWithValue(FakeContentVideos()),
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

  /// 這一刻的片段和文字。
  List<String> snapshot() => [
    for (final c in state().clips) '${c.file} ${c.start}-${c.end}',
    ...spans(state().data),
  ];

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    store = TimelineStore(db);
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  test('文字、片段操作交錯：一路復原到底、一路重做回來，每一步都對', () async {
    await openApp();
    final steps = <List<String>>[snapshot()];
    Future<void> step(Future<void> Function() edit) async {
      await edit();
      steps.add(snapshot());
    }

    await step(() => controller().append(recA));
    await step(() => controller().addText(100, text: 'x'));
    await step(() => controller().split(0, recA, 300));
    await step(() => controller().moveText(0, 350));
    await step(() => controller().append(recB));
    await step(
      () => controller().updateText(
        0,
        text: '一次打了很多字\n還換了行',
        look: const TextLook(color: 0xFFD400),
      ),
    );
    await step(
      () => controller().remove(
        0,
        const Clip(file: '/videos/rec_1.mp4', start: 0, end: 300),
      ),
    );
    expect(steps.last, contains('一次打了很多字\n還換了行 50-230 t0'));

    for (var i = steps.length - 2; i >= 0; i--) {
      await controller().undo();
      expect(snapshot(), steps[i], reason: '復原到第 $i 步');
    }
    expect(state().canUndo, isFalse);
    for (var i = 1; i < steps.length; i++) {
      await controller().redo();
      expect(snapshot(), steps[i], reason: '重做到第 $i 步');
    }
    expect(state().canRedo, isFalse);
  });

  test('刪掉有文字的段，復原後文字全部回到原位', () async {
    await openApp();
    await controller().append(recA);
    await controller().append(recB);
    await controller().addText(100, text: 'a');
    await controller().addText(900, text: 'b');
    final before = snapshot();
    await controller().remove(0, recA);
    expect(spans(state().data), ['b 38-218 t0']);
    await controller().undo();
    expect(snapshot(), before);
  });

  test('改一次文字（打很多字＋改樣式）只算一步復原', () async {
    await openApp();
    await controller().append(recA);
    await controller().addText(0, text: 'x');
    await controller().updateText(
      0,
      text: 'xyz 很多字',
      look: const TextLook(size: 80),
    );
    await controller().undo();
    expect(state().texts.single.text, 'x');
    expect(state().texts.single.look.size, const TextLook().size);
  });

  test('加文字、刪文字、拖邊緣都能復原', () async {
    await openApp();
    await controller().append(recA);
    await controller().addText(0, text: 'x');
    await controller().resizeText(0, fromStart: false, frame: 300);
    expect(spans(state().data), ['x 0-300 t0']);
    await controller().removeText(0);
    expect(state().texts, isEmpty);
    await controller().undo();
    expect(spans(state().data), ['x 0-300 t0']);
    await controller().undo();
    expect(spans(state().data), ['x 0-180 t0']);
    await controller().undo();
    expect(state().texts, isEmpty);
  });

  test('沒有片段：加文字丟錯，不留復原步驟', () async {
    await openApp();
    await expectLater(
      controller().addText(0, text: 'x'),
      throwsA(isA<TextException>()),
    );
    expect(state().canUndo, isFalse);
  });

  test('重開 app：文字還在，復原紀錄清掉', () async {
    await openApp();
    await controller().append(recA);
    await controller().addText(100, text: 'x');
    container.dispose();
    await openApp();
    expect(spans(state().data), ['x 100-280 t0']);
    expect(state().canUndo, isFalse);
  });

  test('文字存檔壞掉：開 app 顯示完整錯誤，不覆蓋；清空後可以再用', () async {
    await store.save(const [recA]);
    const bad = '[{"text":"A","clip":0,"from":0,"to":18000,"align":"middle"}]';
    await db
        .into(db.timelines)
        .insertOnConflictUpdate(
          TimelinesCompanion.insert(id: const Value(3), json: bad),
        );
    await openApp();
    expect(state().error, allOf(contains('第 1 句'), contains('align')));
    expect(state().ready, isFalse);
    expect(state().texts, isEmpty);
    // 片段那份沒被動到
    expect(await store.load(), hasLength(1));
    final row = await (db.select(
      db.timelines,
    )..where((t) => t.id.equals(3))).getSingle();
    expect(row.json, bad);

    await controller().clear();
    expect(state().error, isNull);
    expect(state().texts, isEmpty);
    await controller().append(recA);
    await controller().addText(0, text: 'x');
    expect(spans(state().data), ['x 0-180 t0']);
  });
}
