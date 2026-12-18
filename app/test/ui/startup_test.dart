/// 開 app 整理：讀時間軸、列沒用到的匯入影片、找回 rec_ 錄影、清空（案例 51～53、72～79、83～88）。
library;

import 'dart:async';

import 'package:app/logic/clip.dart';
import 'package:app/logic/text_font.dart';
import 'package:app/logic/timeline_json.dart';
import 'package:app/ui/gif_previews.dart';
import 'package:app/ui/import_controller.dart';
import 'package:app/ui/timeline_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../media/fake_content_videos.dart';
import '../media/fake_gif_preview_maker.dart';
import '../media/fake_media_runner.dart';
import 'fake_trim.dart';

const used = Clip(file: '/videos/video_1.mp4', start: 0, end: 100);
const rec1 = '/videos/rec_1000000.mp4';
const rec2 = '/videos/rec_2000000.mp4';
const rec3 = '/videos/rec_3000000.mp4';

late FakeTimelineStore store;
late FakeVideoKeeper keeper;
late FakeContentVideos content;
late FakeGifPreviewMaker gifs;
late FakeFontStore fontStore;
final probed = <String>[];

/// 路徑 → ffprobe 回的 JSON（沒列的當作打不開）。
final fileJson = <String, String>{};

ProviderContainer make({Duration timeout = const Duration(seconds: 60)}) {
  final runner = FakeMediaRunner(
    onFfmpeg: (a, c) async => throw StateError('不該執行 FFmpeg'),
    onProbe: (args) {
      final path = args.firstWhere((a) => a.startsWith('/'), orElse: () => '');
      probed.add(path);
      final json = fileJson[path];
      return json == null
          ? failedResult(args, output: '打不開 $path')
          : okResult(args, json);
    },
  );
  return ProviderContainer.test(
    overrides: [
      // 這裡要測真的開 app 流程，所以不用 trimOverrides（它換成「已經讀完」的假控制器）
      timelineStoreProvider.overrideWithValue(store),
      videoKeeperProvider.overrideWithValue(keeper),
      contentVideosProvider.overrideWithValue(content),
      gifPreviewMakerProvider.overrideWithValue(gifs),
      fontStoreProvider.overrideWithValue(fontStore),
      mediaRunnerProvider.overrideWithValue(runner),
      recoveryTimeoutProvider.overrideWithValue(timeout),
    ],
  );
}

TimelineState state(ProviderContainer c) => c.read(timelineControllerProvider);
TimelineController controller(ProviderContainer c) =>
    c.read(timelineControllerProvider.notifier);
List<String> notes(ProviderContainer c) => c.read(startupNotesProvider);
List<String> files(ProviderContainer c) => [
  for (final clip in state(c).clips) clip.file,
];

String secs(double s) => probeJson(duration: s.toStringAsFixed(6));

void main() {
  setUp(() {
    store = FakeTimelineStore();
    fontStore = FakeFontStore();
    keeper = FakeVideoKeeper();
    content = FakeContentVideos();
    gifs = FakeGifPreviewMaker();
    probed.clear();
    fileJson.clear();
  });

  group('找回錄影', () {
    test('72. 沒有找不到的錄影：不提示、不讀影片', () async {
      store.stored = [used];
      final c = make();
      await controller(c).startup();
      expect(notes(c), isEmpty);
      expect(probed, isEmpty);
      expect(state(c).ready, isTrue);
    });

    test('73. 3 支能讀且 ≥10 格：照錄影先後加到最後、提示找回 3 段', () async {
      store.stored = [used];
      keeper.orphans = [rec3, rec1, rec2]; // 故意亂序
      fileJson[rec1] = secs(1.5);
      fileJson[rec2] = secs(2.5);
      fileJson[rec3] = secs(3.5);
      final c = make();

      await controller(c).startup();

      expect(files(c), ['/videos/video_1.mp4', rec1, rec2, rec3]);
      expect(notes(c), ['找回 3 段上次錄的影片，已加到時間軸最後面']);
      expect(keeper.orphanAsked, {'/videos/video_1.mp4'});
      expect(store.stored!.length, 4);
    });

    test('74. 讀不了／太短：完整錯誤、不刪不加，下次再試', () async {
      keeper.orphans = [rec1, rec2, '/videos/rec_abc.mp4'];
      // rec1 打不開；rec2 只有 5 格；檔名看不出時間
      fileJson[rec2] = secs(0.08);
      fileJson['/videos/rec_abc.mp4'] = secs(2);
      final c = make();

      await controller(c).startup();

      expect(files(c), isEmpty);
      final text = notes(c).join('\n');
      expect(text, contains(rec1));
      expect(text, contains('打不開 $rec1'));
      expect(text, contains('太短'));
      expect(text, contains('檔名看不出錄影時間'));
      expect(keeper.released, isEmpty);
    });

    test('75. 已經在時間軸上的不重複加（用 inUse 排除）', () async {
      store.stored = [const Clip(file: rec1, start: 0, end: 90)];
      keeper.orphans = []; // 真的收檔器會排除 inUse
      final c = make();
      await controller(c).startup();
      expect(keeper.orphanAsked, {rec1});
      expect(files(c), [rec1]);
    });

    test('76. 時間軸讀不懂：不找回、只顯示錯誤', () async {
      store.loadError = const TimelineFormatException('壞掉的 JSON');
      keeper.orphans = [rec1];
      fileJson[rec1] = secs(2);
      final c = make();

      await controller(c).startup();

      expect(state(c).error, contains('讀不懂'));
      expect(state(c).ready, isFalse);
      expect(keeper.orphanAsked, isNull);
      expect(store.saved, isEmpty);
    });

    test('77. 找回時寫入失敗：顯示錯誤、檔案不刪、不當掉', () async {
      keeper.orphans = [rec1];
      fileJson[rec1] = secs(2);
      store.saveError = StateError('磁碟滿了');
      final c = make();

      await controller(c).startup();

      expect(notes(c).join('\n'), allOf(contains('磁碟滿了'), contains('沒刪')));
      expect(keeper.released, isEmpty);
      expect(state(c).ready, isTrue);
    });

    test('78. 找回的幾段一次加完（全成功或全不加）', () async {
      keeper.orphans = [rec1, rec2];
      fileJson[rec1] = secs(1);
      fileJson[rec2] = secs(2);
      final c = make();

      await controller(c).startup();

      expect(store.saved, hasLength(1), reason: '只寫一次');
    });

    test('79. 開 app 流程被叫兩次：不重複加', () async {
      keeper.orphans = [rec1];
      fileJson[rec1] = secs(2);
      final c = make();

      await Future.wait([controller(c).startup(), controller(c).startup()]);

      expect(files(c), [rec1]);
      expect(probed, [rec1]);
    });

    test('88. 找回途中卡住：超時後顯示錯誤、錄影鈕能恢復', () async {
      keeper.orphanGate = Completer<void>();
      keeper.orphans = [rec1];
      final c = make(timeout: const Duration(milliseconds: 50));

      await controller(c).startup();

      expect(state(c).organizing, isFalse);
      expect(state(c).ready, isTrue);
      expect(notes(c).join('\n'), contains('還沒做完'));
    });

    test('88b. 列錄影失敗：顯示錯誤，不卡在整理中', () async {
      keeper.orphanError = StateError('資料夾讀不到');
      final c = make();
      await controller(c).startup();
      expect(state(c).ready, isTrue);
      expect(notes(c).join('\n'), contains('資料夾讀不到'));
    });
  });

  group('整理中（87）', () {
    test('87. 還沒讀完、整理中：不能錄影／匯入（ready 是 false）', () async {
      keeper.orphanGate = Completer<void>();
      keeper.orphans = [rec1];
      fileJson[rec1] = secs(2);
      final c = make();
      expect(state(c).ready, isFalse, reason: '還沒讀');

      final done = controller(c).startup();
      expect(state(c).organizing, isTrue);
      await pumpEventQueue();
      expect(state(c).loaded, isTrue);
      expect(state(c).ready, isFalse, reason: '讀完了但還在整理');

      keeper.orphanGate!.complete();
      await done;
      expect(state(c).ready, isTrue);
    });
  });

  group('沒用到的匯入影片（51～53）', () {
    test('51. 只列 video_ 開頭且不在時間軸的', () async {
      store.stored = [used];
      keeper.leftoverFiles = [
        '/videos/video_1.mp4',
        '/videos/video_old.mp4',
        '/videos/rec_5.mp4',
        '/videos/other.txt',
      ];
      final c = make();
      await controller(c).startup();
      expect(notes(c), hasLength(1));
      expect(notes(c).single, contains('/videos/video_old.mp4'));
      expect(notes(c).single, isNot(contains('rec_5')));
      expect(notes(c).single, isNot(contains('video_1.mp4')));
    });

    test('52. 時間軸讀不懂：不列', () async {
      store.loadError = const FormatException('壞');
      keeper.leftoverFiles = ['/videos/video_old.mp4'];
      final c = make();
      await controller(c).startup();
      expect(notes(c), isEmpty);
    });

    test('53. 列不出來：顯示錯誤，其他照常', () async {
      keeper.leftoverError = StateError('讀不了資料夾');
      keeper.orphans = [rec1];
      fileJson[rec1] = secs(2);
      final c = make();
      await controller(c).startup();
      expect(notes(c).join('\n'), contains('讀不了資料夾'));
      expect(files(c), [rec1], reason: '找回錄影照常做');
    });
  });

  group('清空時間軸（83～85）', () {
    test('83. 清空：存空時間軸、錯誤消失、影片檔不刪', () async {
      store.loadError = const FormatException('壞');
      final c = make();
      await controller(c).startup();
      expect(state(c).error, isNotNull);

      store.loadError = null;
      await controller(c).clear();

      expect(store.stored, isEmpty);
      expect(state(c).error, isNull);
      expect(state(c).ready, isTrue);
      expect(keeper.released, isEmpty);
    });

    test('84. 清空後馬上找回 rec_ 錄影', () async {
      store.stored = [used];
      final c = make();
      await controller(c).startup();
      keeper.orphans = [rec1];
      fileJson[rec1] = secs(2);

      await controller(c).clear();

      expect(files(c), [rec1]);
    });

    test('85. 清空失敗：丟出完整錯誤、畫面不變', () async {
      store.stored = [used];
      final c = make();
      await controller(c).startup();
      store.saveError = StateError('寫不進去');

      await expectLater(controller(c).clear(), throwsA(isA<StateError>()));

      expect(files(c), ['/videos/video_1.mp4']);
      expect(state(c).organizing, isFalse);
    });
  });

  group('GIF 預覽小檔的收尾', () {
    const a = 'content://media/picker/gif/a';
    const b = 'content://media/picker/gif/b';
    const stale = 'content://media/picker/gif/stale';
    Clip of(String file) => Clip(file: file, start: 0, end: 60);
    Map<String, String> index(ProviderContainer c) =>
        c.read(gifPreviewsProvider);

    test('開 app：時間軸用到的留著並載進索引；沒用到的請製作器刪', () async {
      store.stored = [of(a), of(a), of(b), Clip.black(frames: 60)];
      gifs.existing = [
        FakeGifPreviewMaker.pathOf(a),
        FakeGifPreviewMaker.pathOf(stale),
      ];
      final c = make();

      await controller(c).startup();

      expect(gifs.keepAsked, containsAll([a, b]));
      expect(gifs.keepAsked, isNot(contains(stale)));
      expect(index(c), {a: FakeGifPreviewMaker.pathOf(a)});
      expect(notes(c), isEmpty);
    });

    test('清空時間軸：全部不留，索引清空', () async {
      store.stored = [of(a)];
      gifs.existing = [FakeGifPreviewMaker.pathOf(a)];
      final c = make();
      await controller(c).startup();
      expect(index(c), isNotEmpty);

      gifs.existing = [];
      await controller(c).clear();

      expect(gifs.keepAsked, isEmpty);
      expect(index(c), isEmpty);
    });

    test('時間軸讀不懂：不知道哪些還在用，一個都不刪', () async {
      store.loadError = StateError('壞掉');
      final c = make();

      await controller(c).startup();

      expect(gifs.keepAsked, isNull);
    });

    test('刪不掉：原因寫進提示，其他照做', () async {
      store.stored = [of(a)];
      gifs.existing = [FakeGifPreviewMaker.pathOf(a)];
      gifs.removeFailures = ['刪不掉沒用到的 GIF 預覽小檔 /x：Permission denied'];
      keeper.orphans = [rec1];
      fileJson[rec1] = secs(2);
      final c = make();

      await controller(c).startup();

      expect(notes(c).join('\n'), contains('Permission denied'));
      expect(index(c), {a: FakeGifPreviewMaker.pathOf(a)});
      expect(files(c), contains(rec1), reason: '找回錄影照常做');
      expect(state(c).ready, isTrue);
    });

    test('整理丟例外：完整錯誤寫進提示，不卡在整理中', () async {
      store.stored = [of(a)];
      gifs.removeError = StateError('讀不了資料夾 QQ');
      final c = make();

      await controller(c).startup();

      expect(notes(c).join('\n'), contains('讀不了資料夾 QQ'));
      expect(state(c).ready, isTrue);
    });
  });

  group('相簿讀取權限的收尾（116～119、127）', () {
    const a = 'content://media/picker/a';
    const b = 'content://media/picker/b';
    const lost = 'content://media/picker/lost';
    Clip of(String file) => Clip(file: file, start: 0, end: 60);

    test('117. 開 app：放掉時間軸沒用到的，用到的留著（127 好幾段同一支）', () async {
      store.stored = [of(a), of(a), of(b)];
      content.held.addAll([a, b, lost]);
      final c = make();

      await controller(c).startup();

      expect(content.released, [lost]);
      expect(content.held, {a, b});
      expect(notes(c), isEmpty);
    });

    test('116／127. 清空：全部放掉，同一支只放一次', () async {
      store.stored = [of(a), of(a), of(b)];
      content.held.addAll([a, b]);
      final c = make();
      await controller(c).startup();

      await controller(c).clear();

      expect(content.released..sort(), [a, b]);
      expect(content.held, isEmpty);
    });

    test('118. 讀權限清單失敗：寫進提示、不當掉、照樣找回錄影', () async {
      store.stored = [used];
      content.persistedError = StateError('清單讀不到 QQ');
      keeper.orphans = [rec1];
      fileJson[rec1] = secs(2);
      final c = make();

      await controller(c).startup();

      expect(notes(c).join('\n'), contains('清單讀不到 QQ'));
      expect(files(c), ['/videos/video_1.mp4', rec1]);
      expect(state(c).ready, isTrue);
    });

    test('118. 放權限失敗：寫進提示（含相簿位置），其他照樣放', () async {
      content.held.addAll([a, b]);
      content.releaseError = StateError('放不掉 ZZ');
      final c = make();

      await controller(c).startup();

      final text = notes(c).join('\n');
      expect(text, allOf(contains(a), contains(b), contains('放不掉 ZZ')));
      expect(state(c).ready, isTrue);
    });

    test('119. 時間軸讀不懂：一個權限都不放', () async {
      store.loadError = StateError('壞掉');
      content.held.add(a);
      final c = make();

      await controller(c).startup();

      expect(content.released, isEmpty);
      expect(content.held, {a});
    });

    test('匯入的字型檔的權限不放：開 app、清空都一樣', () async {
      const font = 'content://docs/font';
      store.stored = [of(a)];
      fontStore.stored = [
        ImportedFont(id: 'u_1', name: '手寫', uri: font, size: 1),
      ];
      content.held.addAll([a, lost, font]);
      final c = make();

      await controller(c).startup();

      expect(content.released, [lost]);
      expect(content.held, {a, font});

      await controller(c).clear();

      expect(content.held, {font}, reason: '清空時間軸只放影片的權限');
    });

    test('字型清單讀不到：一個權限都不放（不知道哪些是字型），寫進提示', () async {
      fontStore.loadError = StateError('字型清單壞 QQ');
      content.held.addAll([a, lost]);
      final c = make();

      await controller(c).startup();

      expect(content.released, isEmpty);
      expect(content.held, {a, lost});
      expect(notes(c).join('\n'), contains('字型清單壞 QQ'));
      expect(state(c).ready, isTrue);
    });

    test('照片、定格的來源算有在用：權限留著；黑白的空檔名不影響', () async {
      store.stored = [
        Clip.photo(a, frames: 180),
        Clip.freeze(b, at: 30, frames: 180),
        Clip.black(frames: 60),
      ];
      content.held.addAll([a, b, lost]);
      final c = make();

      await controller(c).startup();

      expect(content.released, [lost]);
      expect(content.held, {a, b});
      expect(notes(c), isEmpty);
    });

    test('影片段刪掉、只剩定格用到那支錄影：不當成沒存進時間軸的錄影找回', () async {
      store.stored = [Clip.freeze(rec1, at: 30, frames: 180)];
      keeper.orphans = [rec1];
      fileJson[rec1] = secs(2);
      final c = make();

      await controller(c).startup();

      expect(files(c), [rec1], reason: '沒有多加一段影片');
      expect(state(c).clips.single.type, ClipType.freeze);
      expect(probed, isEmpty);
    });

    test('錄影排在刪除清單、但定格還用到：不刪', () async {
      store.stored = [Clip.freeze(rec1, at: 30, frames: 180)];
      store.pending = {rec1};
      keeper.orphans = [rec1];
      final c = make();

      await controller(c).startup();

      expect(keeper.released, isEmpty);
      expect(store.pending, isEmpty, reason: '又被用到，不用再記');
    });

    test('放權限卡住超過時間：結束整理，晚回來後不再繼續放', () async {
      content.held.addAll([a, b]);
      final gate = content.releaseGate = Completer<void>();
      final c = make(timeout: const Duration(milliseconds: 20));

      await controller(c).startup();
      expect(state(c).ready, isTrue);
      expect(notes(c).join('\n'), contains('超過'));

      gate.complete();
      await pumpEventQueue();
      expect(content.released, [a]);
      expect(content.held, {b});
    });
  });
}
