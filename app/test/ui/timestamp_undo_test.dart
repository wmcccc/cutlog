// 時間戳設定的存檔、復原、重開 app（真的記憶體資料庫＋真的控制器）。
import 'package:app/data/app_database.dart';
import 'package:app/data/timeline_store.dart';
import 'package:app/logic/clip.dart';
import 'package:app/logic/text_item.dart';
import 'package:app/logic/timestamp.dart';
import 'package:app/ui/import_controller.dart';
import 'package:app/ui/timeline_controller.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../media/fake_content_videos.dart';
import '../media/fake_media_runner.dart';
import 'fake_trim.dart';

const recA = Clip(file: '/videos/rec_1.mp4', start: 0, end: 862);
const recB = Clip(file: '/videos/rec_2.mp4', start: 0, end: 240);

const off = TimestampSettings(enabled: false);
final big = TimestampSettings(look: defaultTimestampLook.copyWith(size: 90));

void main() {
  late AppDatabase db;
  late TimelineStore store;
  late ProviderContainer container;

  TimelineState state() => container.read(timelineControllerProvider);
  TimelineController controller() =>
      container.read(timelineControllerProvider.notifier);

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

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    store = TimelineStore(db);
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  test('開 app 沒有存過：預設（開著、預設樣式）', () async {
    await openApp();
    expect(state().timestamp, const TimestampSettings());
    expect(state().data.timestamp, const TimestampSettings());
  });

  test('舊存檔（只有片段）打開：片段都在，時間戳是預設值', () async {
    await store.save([recA, recB]);
    await openApp();
    expect(state().clips, hasLength(2));
    expect(state().timestamp, const TimestampSettings());
  });

  test('改設定：畫面馬上變、存進資料庫、算一步可以復原', () async {
    await openApp();
    await controller().append(recA);
    await controller().setTimestamp(off);
    expect(state().timestamp, off);
    expect((await store.loadData())!.timestamp, off);
    expect(state().canUndo, isTrue);

    await controller().undo();
    expect(state().timestamp, const TimestampSettings());
    expect((await store.loadData())!.timestamp, const TimestampSettings());

    await controller().redo();
    expect(state().timestamp, off);
  });

  test('設定沒變：不留復原紀錄', () async {
    await openApp();
    await controller().append(recA);
    await controller().undo();
    await controller().redo();
    await controller().setTimestamp(const TimestampSettings());
    await controller().undo(); // 復原的是 append，不是設定
    expect(state().clips, isEmpty);
  });

  test('重開 app：設定還在', () async {
    await openApp();
    await controller().append(recA);
    await controller().setTimestamp(big);
    container.dispose();
    await openApp();
    expect(state().timestamp, big);
    expect(state().clips, hasLength(1));
  });

  test('跟片段、文字操作交錯 5 步：一路復原到底、一路重做回來，每一步都對', () async {
    await openApp();
    final steps = <String>[];
    String now() =>
        '${state().clips.length}|${state().texts.length}|'
        '${state().timestamp.enabled}|${state().timestamp.look.size}';

    steps.add(now());
    await controller().append(recA);
    steps.add(now());
    await controller().setTimestamp(big);
    steps.add(now());
    await controller().addText(0, text: '字');
    steps.add(now());
    await controller().setTimestamp(big.copyWith(enabled: false));
    steps.add(now());
    await controller().append(recB);
    steps.add(now());
    expect(steps.toSet().length, steps.length, reason: '每一步都不一樣');

    for (var i = steps.length - 2; i >= 0; i--) {
      await controller().undo();
      expect(now(), steps[i], reason: '復原到第 $i 步');
    }
    expect(state().canUndo, isFalse);
    for (var i = 1; i < steps.length; i++) {
      await controller().redo();
      expect(now(), steps[i], reason: '重做到第 $i 步');
    }
    expect(state().canRedo, isFalse);
  });

  test('清空時間軸：設定回預設、復原紀錄清掉', () async {
    await openApp();
    await controller().append(recA);
    await controller().setTimestamp(big);
    await controller().clear();
    expect(state().timestamp, const TimestampSettings());
    expect(state().canUndo, isFalse);
    expect((await store.loadData())!.timestamp, const TimestampSettings());
  });

  test('存檔寫失敗：丟錯、畫面和紀錄都不變', () async {
    final fake = FakeTimelineStore();
    container = ProviderContainer.test(
      overrides: trimOverrides(store: fake, readyTimeline: false),
    );
    await controller().startup();
    await controller().append(recA);
    fake.saveError = StateError('磁碟滿了');
    await expectLater(controller().setTimestamp(off), throwsStateError);
    expect(state().timestamp, const TimestampSettings());
    fake.saveError = null;
    await controller().undo();
    expect(state().clips, isEmpty, reason: '紀錄裡沒有失敗的那一步');
  });

  group('存檔壞掉', () {
    Future<void> breakRow() => db
        .into(db.timelines)
        .insertOnConflictUpdate(
          TimelinesCompanion.insert(id: const Value(6), json: '{"size":9999}'),
        );

    test('顯示完整錯誤，不當成預設值', () async {
      await store.save([recA]);
      await breakRow();
      await openApp();
      expect(state().error, allOf(contains('時間戳'), contains('size')));
      expect(state().clips, isEmpty);
    });

    test('清空時間軸可以修好', () async {
      await store.save([recA]);
      await breakRow();
      await openApp();
      await controller().clear();
      expect(state().error, isNull);
      await controller().append(recA);
      expect(state().timestamp, const TimestampSettings());
    });
  });

  test('文字還是文字：設定不會影響文字數量', () async {
    await openApp();
    await controller().append(recA);
    await controller().addText(0, text: '字', look: const TextLook());
    await controller().setTimestamp(off);
    expect(state().texts, hasLength(1));
  });
}
