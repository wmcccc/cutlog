import 'dart:async';

import 'package:app/data/font_store.dart';
import 'package:app/data/template_store.dart';
import 'package:app/data/timeline_store.dart';
import 'package:app/logic/capture_time.dart';
import 'package:app/logic/clip.dart';
import 'package:app/logic/text_font.dart';
import 'package:app/logic/text_item.dart';
import 'package:app/logic/text_template.dart';
import 'package:app/logic/timeline.dart';
import 'package:app/logic/timeline_data.dart';
import 'package:app/logic/timestamp.dart';
import 'package:app/media/capture_time_reader.dart';
import 'package:app/media/cover_maker.dart';
import 'package:app/media/media_runner.dart';
import 'package:app/media/video_keeper.dart';
import 'package:app/ui/capture_times.dart';
import 'package:app/ui/covers_controller.dart';
import 'package:app/ui/gif_previews.dart';
import 'package:app/ui/import_controller.dart';
import 'package:app/ui/phone_orientation.dart';
import 'package:app/ui/sequence_controller.dart';
import 'package:app/ui/timeline_controller.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import '../media/fake_content_videos.dart';
import '../media/fake_media_runner.dart';
import '../media/fake_gif_preview_maker.dart';
import '../media/fake_phone_orientation.dart';
import 'fake_audio_focus.dart';
import 'fake_preview_player.dart';

/// 假的模板儲存：記在記憶體裡；可以讓讀、存失敗。
class FakeTemplateStore implements TemplateStore {
  TemplateData stored = const TemplateData();
  Object? loadError;
  Object? saveError;
  int saves = 0;

  @override
  Future<TemplateData> load() async {
    if (loadError case final e?) throw e;
    return stored;
  }

  @override
  Future<TemplateData> change(TemplateData Function(TemplateData) edit) async {
    final changed = edit(await load());
    if (saveError case final e?) throw e;
    stored = changed;
    saves++;
    return changed;
  }

  @override
  Future<void> clear() async {
    stored = const TemplateData();
    loadError = null;
  }
}

/// 假的字型清單儲存：記在記憶體裡；可以讓讀、存失敗。
class FakeFontStore implements FontStore {
  List<ImportedFont> stored = const [];
  Object? loadError;
  Object? saveError;
  int saves = 0;

  @override
  Future<List<ImportedFont>> load() async {
    if (loadError case final e?) throw e;
    return stored;
  }

  @override
  Future<List<ImportedFont>> change(
    List<ImportedFont> Function(List<ImportedFont>) edit,
  ) async {
    final changed = edit(await load());
    if (saveError case final e?) throw e;
    stored = changed;
    saves++;
    return changed;
  }

  @override
  Future<void> clear() async {
    stored = const [];
    loadError = null;
  }
}

/// 假的時間軸儲存：記下存過什麼；可以讓某次存檔卡住或失敗。
class FakeTimelineStore implements TimelineStore {
  /// 目前「資料庫裡」的內容；null 是從來沒存過。
  List<Clip>? stored;

  /// 每次真的存成功的內容，例：`/a.mp4 0-862`。
  final saved = <String>[];

  Object? loadError;
  Object? saveError;

  /// 不是 null 時，下一次 [save] 要等它放行。
  Completer<void>? saveGate;

  /// 目前「資料庫裡」的文字。
  List<TextItem> storedTexts = const [];

  /// 目前「資料庫裡」的時間戳設定。
  TimestampSettings storedTimestamp = const TimestampSettings();

  @override
  Future<void> save(List<Clip> clips) => saveData(TimelineData(clips: clips));

  @override
  Future<void> saveData(TimelineData data) async {
    final gate = saveGate;
    saveGate = null;
    final error = saveError;
    if (gate != null) await gate.future;
    if (error != null) throw error;
    stored = data.clips;
    storedTexts = data.texts;
    storedTimestamp = data.timestamp;
    saved.add(data.clips.map((c) => '${c.file} ${c.start}-${c.end}').join(','));
  }

  @override
  Future<List<Clip>?> load() async {
    if (loadError case final e?) throw e;
    return stored;
  }

  @override
  Future<TimelineData?> loadData() async {
    final clips = await load();
    if (clips == null) return null;
    return TimelineData(
      clips: clips,
      texts: storedTexts,
      timestamp: storedTimestamp,
    );
  }

  @override
  Future<List<Clip>> append(Clip clip) =>
      change((clips) => appendClip(clips, clip));

  @override
  Future<List<Clip>> appendAll(List<Clip> added) =>
      change((clips) => [...clips, ...added]);

  @override
  Future<List<Clip>> replaceAt(int index, Clip clip) =>
      change((clips) => replaceClip(clips, index, clip));

  @override
  Future<List<Clip>> change(List<Clip> Function(List<Clip>) edit) async =>
      (await changeData(
        (d) => TimelineData(
          clips: edit(d.clips),
          texts: d.texts,
          timestamp: d.timestamp,
        ),
      )).clips;

  @override
  Future<TimelineData> changeData(
    TimelineData Function(TimelineData) edit,
  ) async {
    final current = await loadData() ?? const TimelineData();
    final before = current.clips;
    final changedData = edit(current);
    final changed = changedData.clips;
    await saveData(changedData);
    final used = {for (final c in changed) c.file};
    pending = {
      ...pending,
      for (final c in before)
        if (!c.file.startsWith('content://')) c.file,
    }.difference(used);
    return changedData;
  }

  Set<String> pending = {};

  @override
  Future<Set<String>> pendingDeletes() async => pending;

  @override
  Future<void> setPendingDeletes(Set<String> files) async => pending = files;
}

/// 假的收檔器：預設原路徑照用。
class FakeVideoKeeper implements VideoKeeper {
  final kept = <String>[];
  final released = <String>[];
  String Function(String picked) rename = (p) => p;
  Object? keepError;
  String? releaseProblem;
  List<String> leftoverFiles = const [];
  Object? leftoverError;
  String? askedInUse;
  List<String> orphans = const [];
  Object? orphanError;
  Set<String>? orphanAsked;

  /// 不是 null 時，列錄影要等它放行（測「卡住」）。
  Completer<void>? orphanGate;

  @override
  Future<String> keepRecording(String recorded) async {
    if (keepError case final e?) throw e;
    kept.add(recorded);
    return rename(recorded);
  }

  @override
  Future<List<String>> orphanRecordings(Set<String> inUse) async {
    orphanAsked = inUse;
    if (orphanError case final e?) throw e;
    if (orphanGate case final gate?) await gate.future;
    return [
      for (final file in orphans)
        if (!inUse.contains(file)) file,
    ];
  }

  @override
  Future<String?> release(String source) async {
    released.add(source);
    return releaseProblem;
  }

  @override
  Future<List<String>> leftovers(String? inUse) async {
    askedInUse = inUse;
    if (leftoverError case final e?) throw e;
    return leftoverFiles;
  }
}

/// 假的封面製作：記下做了哪些，不碰檔案和 FFmpeg。
class FakeCoverMaker implements CoverMaker {
  final made = <String>[];
  final removedFor = <List<String>>[];

  /// 檔名（[CoverMaker.nameFor]）→ 要丟的錯誤。
  final errors = <String, Object>{};
  List<String> removeFailures = const [];

  @override
  MediaRunner get runner => throw UnimplementedError();

  @override
  Future<String> Function() get baseDirectory => throw UnimplementedError();

  @override
  String get folder => 'covers';

  @override
  String get scale => throw UnimplementedError();

  @override
  String Function(String file) get inputFor => throw UnimplementedError();

  @override
  Future<String> pathFor(Clip clip) async =>
      '/covers/${CoverMaker.nameFor(clip)}';

  @override
  Future<CoverResult> make(Clip clip) async {
    final name = CoverMaker.nameFor(clip);
    made.add(name);
    if (errors[name] case final e?) throw e;
    return CoverResult('/covers/$name');
  }

  @override
  Future<List<String>> removeUnused(Iterable<Clip> clips) async {
    removedFor.add([for (final c in clips) CoverMaker.nameFor(c)]);
    return removeFailures;
  }
}

/// 點長條時間軸上的一段。格子很寬時中心常在畫面外，所以點它的左邊。
Future<void> tapClip(WidgetTester tester, int index) => tester.tapAt(
  tester.getTopLeft(find.byKey(ValueKey('clip-cell-$index'))) +
      const Offset(10, 20),
);

/// 一開始就當作「時間軸已經讀完、沒有片段」的時間軸控制器
/// （正式版開 app 時要先讀完、整理完才能錄影、匯入）。
class ReadyTimelineController extends TimelineController {
  @override
  TimelineState build() => const TimelineState(loaded: true);
}

/// 假的拍攝時間讀取：沒設的檔案當作「沒記時間」（所以預設畫面上沒有時間戳）。
class FakeCaptureReader extends CaptureTimeReader {
  FakeCaptureReader()
    : super(
        runner: FakeMediaRunner(
          onFfmpeg: (a, c) async => throw StateError('不該執行 FFmpeg'),
          onProbe: (a) => okResult(a, probeJson()),
        ),
        content: FakeContentVideos(),
      );

  /// 檔案 → 讀到的結果。
  final results = <String, CaptureInfo>{};
  final reads = <String>[];

  /// 不是 null 時，讀每支檔案前先等它放行。
  Completer<void>? gate;
  Object? throwing;

  @override
  Future<CaptureInfo> read(Clip clip) async {
    reads.add(clip.file);
    running++;
    if (running > maxRunning) maxRunning = running;
    try {
      return await _read(clip);
    } finally {
      running--;
    }
  }

  /// 同時在讀的支數、曾經同時讀過的最大支數。
  int running = 0;
  int maxRunning = 0;

  Future<CaptureInfo> _read(Clip clip) async {
    if (gate case final g?) await g.future;
    if (throwing case final e?) throw e;
    return results[clip.file] ?? const CaptureNone('測試：沒設時間');
  }
}

/// 測試不能開真的資料庫、不能搬真的檔案。
List<Override> trimOverrides({
  FakeTimelineStore? store,
  FakeVideoKeeper? keeper,
  FakeCoverMaker? covers,
  FakeContentVideos? content,
  FakeGifPreviewMaker? gifs,

  /// 錄影控制器一建好就聽手機方向；不給就用一個不會送角度的假感應器。
  FakePhoneOrientation? orientation,

  /// false：用真的時間軸控制器（要自己 load／startup 才算讀完）。
  bool readyTimeline = true,

  /// 整條預覽用的播放器（跟單段預覽的分開）和聲音焦點。
  FakePlayerFactory? sequencePlayers,
  FakeAudioFocus? focus,

  FakeTemplateStore? templates,
  FakeFontStore? fonts,

  /// 每支檔案讀到的拍攝時間；不給就都是「沒記時間」。
  FakeCaptureReader? captureTimes,

  /// 這些影片當作原檔讀不到。
  Set<String> missing = const {},
}) => [
  videoCheckProvider.overrideWithValue((file) async {
    if (missing.contains(file)) throw StateError('原檔不見了：$file');
  }),
  sequencePlayerFactoryProvider.overrideWithValue(
    (sequencePlayers ?? FakePlayerFactory()).call,
  ),
  audioFocusProvider.overrideWithValue(focus ?? FakeAudioFocus()),
  coverMakerProvider.overrideWithValue(covers ?? FakeCoverMaker()),
  contentVideosProvider.overrideWithValue(content ?? FakeContentVideos()),
  gifPreviewMakerProvider.overrideWithValue(gifs ?? FakeGifPreviewMaker()),
  phoneOrientationSourceProvider.overrideWithValue(
    orientation ?? FakePhoneOrientation(),
  ),
  if (readyTimeline)
    timelineControllerProvider.overrideWith(ReadyTimelineController.new),
  timelineStoreProvider.overrideWithValue(store ?? FakeTimelineStore()),
  templateStoreProvider.overrideWithValue(templates ?? FakeTemplateStore()),
  fontStoreProvider.overrideWithValue(fonts ?? FakeFontStore()),
  captureTimeReaderProvider.overrideWithValue(
    captureTimes ?? FakeCaptureReader(),
  ),
  videoKeeperProvider.overrideWithValue(keeper ?? FakeVideoKeeper()),
];
