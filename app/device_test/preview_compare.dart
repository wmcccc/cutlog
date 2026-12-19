// 手機測試：預覽畫面 vs 匯出影片同一格，文字外框位置比對（第 4 步小項 8）。
// 打包：flutter build apk --release --target device_test/main.dart
//   --dart-define=PREVIEW_COMPARE=true
// 做法：用記憶體資料庫放測試時間軸（不碰使用者的時間軸），開真的剪輯頁，
// 跳到指定格後把預覽畫面存成圖；再用同一份時間軸走真的匯出，取同一格。
// 兩張圖都用顏色找出每句字的外框，換算成佔畫面寬高的比例比較。
// 結果印在 logcat（CUTLOG_TEST）；最後把幾組並排圖顯示在畫面上，用 adb 截圖看。
// ignore_for_file: avoid_print

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:app/data/app_database.dart';
import 'package:app/logic/capture_time.dart';
import 'package:app/logic/clip.dart';
import 'package:app/logic/text_item.dart';
import 'package:app/logic/timeline_data.dart';
import 'package:app/logic/timestamp.dart';
import 'package:app/media/text_render.dart';
import 'package:app/media/exporter.dart';
import 'package:app/media/app_directory.dart';
import 'package:app/media/content_uri_runner.dart';
import 'package:app/media/content_videos.dart';
import 'package:app/media/gif_preview_maker.dart';
import 'package:app/media/ffmpeg_kit_runner.dart';
import 'package:app/media/media_runner.dart';
import 'package:app/ui/capture_times.dart';
import 'package:app/ui/editor_route.dart';
import 'package:app/ui/font_controller.dart';
import 'package:app/ui/gif_previews.dart';
import 'package:app/ui/import_controller.dart';
import 'package:app/ui/sequence_controller.dart';
import 'package:app/ui/timeline_controller.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

typedef Log = void Function(String message);

/// 測試用影片：開始時先用 FFmpeg 產生（檔名 rec_ 開頭，才會被當成 app 錄的、讀得到拍攝時間）。
String _landscape = '';
String _portrait = '';

/// 一句要比對的字：顏色用純色，好找。
class Probe {
  const Probe(
    this.name,
    this.text,
    this.color, {
    this.look = const TextLook(),
    this.track = 0,
    this.shadowOnly = false,
    this.loose = false,
  });
  final String name;
  final String text;

  /// 0xRRGGBB
  final int color;
  final TextLook look;
  final int track;

  /// 比對影子（灰色）的外框，不比字本身。
  final bool shadowOnly;

  /// 字太小、細筆畫壓縮後顏色變淡：改成找「跟白底不一樣」的像素。
  final bool loose;
}

/// 一個案例 = 一段 60 格的白畫面（或影片段）＋ 這段上同時出現的幾句字。
class Case {
  const Case(this.name, this.probes, {this.clip});
  final String name;
  final List<Probe> probes;

  /// 不是白畫面時用的片段（影片段上的案例，只有時間戳）。
  final Clip? clip;
}

/// 'l' 只跑橫拍時間軸、'p' 只跑直拍時間軸、空的兩個都跑。
/// ffprobe 偶爾亂碼，兩條分開啟動比較穩（見 docs/verified.md）。
const compareRound = String.fromEnvironment('COMPARE_ROUND');

const red = 0xFF0000;
const blue = 0x0000FF;
const green = 0x00A000;

List<Case> get landscapeCases => [
  Case('置左置中置右', [
    Probe(
      '置左',
      '置左 Left\n第二行',
      red,
      look: TextLook(x: 0.15, y: 0.2, align: TextAlignment.left, color: red),
    ),
    Probe('置中', '置中 Center', blue, look: TextLook(x: 0.5, y: 0.5, color: blue)),
    Probe(
      '置右',
      '置右 Right\n第二行',
      green,
      look: TextLook(x: 0.85, y: 0.8, align: TextAlignment.right, color: green),
    ),
  ]),
  Case('長中文自動換行', [
    Probe(
      '長句',
      '這是一句很長很長的中文句子，用來確認預覽跟匯出換行一樣，不會變成一行，也不會多一行，要換成好幾行才對',
      red,
      look: TextLook(y: 0.5, size: 40, color: red),
    ),
  ]),
  Case('手動換行', [
    Probe(
      '三行',
      '第一行\n第二行\n第三行',
      red,
      look: TextLook(y: 0.5, size: 40, color: red),
    ),
  ]),
  Case('中英數混合和 emoji', [
    Probe(
      '混合',
      '中文 English 123 混合',
      green,
      look: TextLook(y: 0.25, size: 40, color: green),
    ),
    Probe(
      'emoji',
      '😀🎉🔥 emoji',
      blue,
      look: TextLook(y: 0.7, size: 40, color: blue),
    ),
  ]),
  Case('最大 300 號', [
    Probe('大字', '大', red, look: TextLook(size: 300, color: red)),
  ]),
  Case('最小 8 號', [
    Probe(
      '小字',
      '小字 small 12345',
      red,
      look: TextLook(size: 8, color: red),
      loose: true,
    ),
  ]),
  Case('一半在畫面外', [
    Probe(
      '右邊出界',
      '半在畫面外',
      red,
      look: TextLook(x: 1.0, y: 0.5, size: 60, color: red),
    ),
    Probe(
      '上面出界',
      '上面出界',
      blue,
      look: TextLook(x: 0.3, y: 0.0, size: 60, color: blue),
    ),
  ]),
  Case('影子 +30 +30', [
    Probe(
      '影子',
      'Shadow 影子',
      red,
      look: TextLook(
        size: 80,
        color: red,
        shadowX: 30,
        shadowY: 30,
        shadowOpacity: 100,
      ),
      shadowOnly: true,
    ),
  ]),
  Case('影子 -30 -30', [
    Probe(
      '影子',
      'Shadow 影子',
      red,
      look: TextLook(
        size: 80,
        color: red,
        shadowX: -30,
        shadowY: -30,
        shadowOpacity: 100,
      ),
      shadowOnly: true,
    ),
  ]),
  Case('兩句疊在一起', [
    Probe(
      '下面（軌 0）',
      '■■■■■■■■',
      red,
      look: TextLook(size: 120, color: red, shadow: false),
    ),
    Probe(
      '上面（軌 1）',
      '■■■■■■■■',
      blue,
      look: TextLook(y: 0.52, size: 120, color: blue, shadow: false),
      track: 1,
    ),
  ]),
  Case('時間戳（橫拍影片）', [], clip: Clip(file: _landscape, start: 0, end: 60)),
  Case('時間戳（直拍影片放橫畫面）', [], clip: Clip(file: _portrait, start: 0, end: 60)),
];

/// 一個比對結果。
class Box {
  const Box(this.l, this.t, this.r, this.b, this.count);
  final double l, t, r, b;
  final int count;
  @override
  String toString() =>
      '[${l.toStringAsFixed(3)} ${t.toStringAsFixed(3)} '
      '${r.toStringAsFixed(3)} ${b.toStringAsFixed(3)} n=$count]';
}

/// 在 RGBA 圖裡找「接近 [color]」的像素外框，座標換成 0..1。
/// [shadow] = true：找灰色（r≈g≈b 且不是白）。
Box? findBox(
  Uint8List rgba,
  int width,
  int height,
  int color, {
  bool shadow = false,
  bool loose = false,
}) {
  final cr = (color >> 16) & 0xFF, cg = (color >> 8) & 0xFF, cb = color & 0xFF;
  var minX = width, minY = height, maxX = -1, maxY = -1, n = 0;
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final i = (y * width + x) * 4;
      final r = rgba[i], g = rgba[i + 1], b = rgba[i + 2];
      final bool hit;
      if (loose) {
        // 只看畫面中央：匯出畫面邊緣有編碼雜訊
        if (x < width * 0.25 ||
            x > width * 0.75 ||
            y < height * 0.35 ||
            y > height * 0.65) {
          continue;
        }
        hit = (255 - r) + (255 - g) + (255 - b) > 120;
      } else if (shadow) {
        final spread =
            [r, g, b].reduce((a, c) => a > c ? a : c) -
            [r, g, b].reduce((a, c) => a < c ? a : c);
        hit = spread < 14 && r < 110;
      } else {
        hit = (r - cr).abs() + (g - cg).abs() + (b - cb).abs() < 90;
      }
      if (!hit) continue;
      n++;
      if (x < minX) minX = x;
      if (x > maxX) maxX = x;
      if (y < minY) minY = y;
      if (y > maxY) maxY = y;
    }
  }
  if (n == 0) return null;
  return Box(
    minX / width,
    minY / height,
    (maxX + 1) / width,
    (maxY + 1) / height,
    n,
  );
}

Future<({Uint8List rgba, int w, int h})> decode(Uint8List png) async {
  final codec = await ui.instantiateImageCodec(png);
  final frame = await codec.getNextFrame();
  final data = await frame.image.toByteData(format: ui.ImageByteFormat.rawRgba);
  final result = (
    rgba: data!.buffer.asUint8List(),
    w: frame.image.width,
    h: frame.image.height,
  );
  frame.image.dispose();
  codec.dispose();
  return result;
}

/// 比對用的時間軸：每個案例一段 60 格，白畫面（或影片段）。
({List<Clip> clips, List<TextItem> texts}) buildTimeline(
  List<Case> cases, {
  Clip? first,
}) {
  final clips = <Clip>[?first];
  final firstOffset = clips.length;
  for (final c in cases) {
    clips.add(c.clip ?? Clip.white(frames: 60));
  }
  final texts = <TextItem>[];
  for (var i = 0; i < cases.length; i++) {
    final index = i + firstOffset;
    for (final (k, p) in cases[i].probes.indexed) {
      texts.add(
        TextItem(
          text: p.text,
          clip: index,
          from: 0,
          to: 6000,
          track: k,
          look: p.look,
        ),
      );
    }
  }
  return (clips: clips, texts: texts);
}

/// 整個比對流程。回傳要顯示在畫面上的圖（預覽｜匯出）。
Future<List<String>> runPreviewCompare({
  required String base,
  required Log log,
  required void Function(String, String) pass,
  required void Function(String, String) fail,
  required ValueNotifier<Widget?> host,
  required Future<void> Function(Duration) settle,
  required MediaRunner unusedRunner,
}) async {
  final shown = <String>[];
  Future<String> makeVideo(String name, String size) async {
    final path = '$base/$name';
    if (File(path).existsSync()) File(path).deleteSync();
    final r = await FfmpegKitRunner().startFfmpeg([
      '-f',
      'lavfi',
      '-i',
      'color=c=0x336699:s=$size:r=30:d=3',
      '-f',
      'lavfi',
      '-i',
      'anullsrc=r=48000:cl=stereo',
      '-t',
      '3',
      '-c:v',
      'libx264',
      '-pix_fmt',
      'yuv420p',
      '-c:a',
      'aac',
      '-metadata',
      'creation_time=2026-12-20T01:41:00Z',
      path,
    ]).result;
    if (!r.success) throw StateError('做不出測試影片 $name：${r.output}');
    return path;
  }

  _landscape = await makeVideo('rec_1700000000000001.mp4', '1920x1080');
  _portrait = await makeVideo('rec_1700000000000002.mp4', '1080x1920');
  for (final landscapeFirst in [
    if (compareRound != 'p') true,
    if (compareRound != 'l') false,
  ]) {
    final label = landscapeFirst ? '橫拍時間軸 1920×1080' : '直拍時間軸 1080×1920';
    final cases = landscapeFirst
        ? landscapeCases
        : <Case>[
            landscapeCases[0],
            landscapeCases[1],
            landscapeCases[3],
            landscapeCases[9],
            Case(
              '時間戳（直拍影片）',
              [],
              clip: Clip(file: _portrait, start: 0, end: 60),
            ),
          ];
    final first = landscapeFirst
        ? null
        : Clip(file: _portrait, start: 0, end: 60);
    final built = buildTimeline(cases, first: first);
    final db = AppDatabase(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        // 防護：這支測試跑在正式 app 的套件名下，相簿權限和 GIF 小檔是真實的。
        // 誰誤呼叫 startup() 之類的整理功能，這裡直接丟錯，不會放掉權限或刪檔
        contentVideosProvider.overrideWithValue(const _GuardedContentVideos()),
        gifPreviewMakerProvider.overrideWith(
          (ref) => _GuardedGifPreviewMaker(
            ref.read(mediaRunnerProvider),
            appSupportDirectory,
          ),
        ),
      ],
    );
    final key = GlobalKey();
    var closed = false;
    try {
      // 時間軸存進記憶體資料庫，再用真的 app 的方式讀回來
      final stampLook = defaultTimestampLook.copyWith(color: red);
      await container
          .read(timelineStoreProvider)
          .saveData(
            TimelineData(
              clips: built.clips,
              texts: built.texts,
              timestamp: TimestampSettings(look: stampLook),
            ),
          );
      host.value = UncontrolledProviderScope(
        container: container,
        // 用很高的虛擬螢幕排版（384×2400，比例跟手機一樣寬）：真的手機上直拍影片的預覽框
        // 比捲動區高，下半部要捲才看得到；這裡要整個畫面框都在，才能量文字位置
        child: FittedBox(
          child: SizedBox(
            width: 384,
            height: 2400,
            child: RepaintBoundary(
              key: key,
              child: const MediaQuery(
                data: MediaQueryData(size: Size(384, 2400)),
                child: MaterialApp(home: EditorRoute()),
              ),
            ),
          ),
        ),
      );
      // 不能用 startup()：它會「整理」——放掉時間軸沒用到的相簿權限、刪 GIF 預覽小檔、
      // 撿回錄影，而相簿權限和 GIF 小檔是手機上真的 app 共用的，不是記憶體資料庫的
      await container.read(timelineControllerProvider.notifier).load();
      await container.read(fontControllerProvider.notifier).ensureLoaded();
      await settle(const Duration(seconds: 3));
      log('INFO $label：${built.clips.length} 段，${built.texts.length} 句文字');

      // 1. 預覽：每個案例跳到那段的第 30 格（偶數，對得到 30fps 的匯出）
      // 時間戳要的拍攝時間先讀完，預覽才有時間戳
      await container.read(captureTimesProvider.notifier).settled();
      final previews = <int, ({Uint8List rgba, int w, int h, Uint8List png})>{};
      final seq = container.read(sequenceControllerProvider.notifier);
      final firstOffset = first == null ? 0 : 1;
      for (var i = 0; i < cases.length; i++) {
        final frame = (i + firstOffset) * 60 + 30;
        await seq.startScrub();
        seq.scrubTo(frame);
        await seq.endScrub();
        // 等預覽真的到了那一格（沒到就記下來，不拿舊畫面比）
        var reached = false;
        for (var wait = 0; wait < 50 && !reached; wait++) {
          await settle(const Duration(milliseconds: 100));
          final st = container.read(sequenceControllerProvider);
          reached = st.frame == frame && st.scrub == null;
        }
        if (!reached) {
          final st = container.read(sequenceControllerProvider);
          fail(
            '預覽跳格 ${cases[i].name}',
            '要跳到第 $frame 格，5 秒後預覽在第 ${st.frame} 格，scrub=${st.scrub}，'
                'player=${st.player != null}，error=${st.error}',
          );
          continue;
        }
        await settle(const Duration(milliseconds: 800));
        final shot = await _capturePreview(key, log);
        if (shot == null) {
          fail('預覽截圖 ${cases[i].name}', '找不到 sequence-canvas');
          continue;
        }
        previews[i] = (rgba: shot.rgba, w: shot.w, h: shot.h, png: shot.png);
      }

      // 2. 匯出：用同一份時間軸、真的匯出程式（含時間戳）
      // 時間戳要的拍攝時間先讀好；接著把編輯頁和背景工作（縮圖、封面）全關掉，
      // 不然它們同時跑 FFmpeg，會讓 ffprobe 的參數變成亂碼（手機上實際發生）
      await container.read(captureTimesProvider.notifier).settled();
      final stamps = mergeCues(
        timestampCues(built.clips, container.read(captureTimesProvider)),
      );
      log(
        'DIAG 拍攝時間 ${container.read(captureTimesProvider).map((k, v) => MapEntry(k.split('/').last, v.runtimeType.toString() + (v is CaptureError ? ': ${v.message}' : '')))}',
      );
      log(
        'DIAG 時間戳 ${stamps.map((c) => '${c.clip}:${c.status.name}:${c.label}:${c.start}-${c.end}').toList()}',
      );
      await seq.pause();
      host.value = null;
      await settle(const Duration(seconds: 1));
      container.dispose();
      await db.close();
      closed = true;
      await settle(const Duration(seconds: 2));
      final runner = ContentUriMediaRunner(
        FfmpegKitRunner(),
        resolve: safParameterForRead,
      );
      for (var t = 0; t < 2; t++) {
        final probe = await runner.runFfprobe([
          '-v',
          'error',
          '-print_format',
          'json',
          '-show_format',
          _landscape,
        ]);
        log(
          'DIAG ffprobe 試跑 $t：success=${probe.success} ${probe.output.length > 80 ? probe.output.substring(0, 80) : probe.output}',
        );
      }
      final out = await Exporter(runner).export(
        built.clips,
        texts: built.texts,
        stamps: stamps,
        stampLook: stampLook,
        baseDirectory: base,
        fileName: 'preview_compare_${landscapeFirst ? 'l' : 'p'}.mp4',
      );
      log('INFO $label 匯出完成，編碼器 ${out.encoderUsed}：${out.outputPath}');

      // 3. 每個案例取匯出的同一格
      for (var i = 0; i < cases.length; i++) {
        final preview = previews[i];
        if (preview == null) continue;
        final timelineFrame = (i + firstOffset) * 60 + 30;
        final exportIndex = timelineFrame ~/ 2;
        final pngPath = '$base/cmp_${landscapeFirst ? 'l' : 'p'}$i.png';
        final args = [
          '-i',
          out.outputPath,
          '-vf',
          'select=eq(n\\,$exportIndex)',
          '-frames:v',
          '1',
          pngPath,
        ];
        var r = await runner.startFfmpeg(args).result;
        if (!r.success && r.output.contains('both -y and -n')) {
          log('DIAG 取格遇到殘留旗標（-y 與 -n），重試一次：$i');
          File(pngPath).existsSync() ? File(pngPath).deleteSync() : null;
          r = await runner.startFfmpeg(args).result;
        }
        if (!r.success) {
          fail('取匯出格 ${cases[i].name}', r.output);
          continue;
        }
        final exp = await decode(File(pngPath).readAsBytesSync());
        _compare(
          '$label：${cases[i].name}',
          cases[i],
          preview,
          exp,
          stampLook,
          log,
          pass,
          fail,
        );
        File('$base/prev_${landscapeFirst ? 'l' : 'p'}$i.png')
            .writeAsBytesSync(preview.png);
        shown
          ..add('$base/prev_${landscapeFirst ? 'l' : 'p'}$i.png')
          ..add(pngPath);
      }
    } finally {
      host.value = null;
      await settle(const Duration(milliseconds: 500));
      if (!closed) {
        container.dispose();
        await db.close();
      }
    }
  }
  return shown;
}

void _compare(
  String name,
  Case c,
  ({Uint8List rgba, int w, int h, Uint8List png}) preview,
  ({Uint8List rgba, int w, int h}) export,
  TextLook stampLook,
  Log log,
  void Function(String, String) pass,
  void Function(String, String) fail,
) {
  final problems = <String>[];
  final details = <String>[];
  final probes = c.probes.isEmpty
      ? [Probe('時間戳', '', red, look: stampLook)]
      : c.probes;
  for (final p in probes) {
    final a = findBox(
      preview.rgba,
      preview.w,
      preview.h,
      p.color,
      shadow: p.shadowOnly,
      loose: p.loose,
    );
    final b = findBox(
      export.rgba,
      export.w,
      export.h,
      p.color,
      shadow: p.shadowOnly,
      loose: p.loose,
    );
    details.add('${p.name} 預覽 $a 匯出 $b');
    if (a == null || b == null) {
      problems.add('${p.name}：${a == null ? '預覽' : '匯出'}找不到外框');
      continue;
    }
    // 出界的字：外框被畫面切掉，兩邊都一樣會被切
    final diff = [
      (a.l - b.l).abs(),
      (a.t - b.t).abs(),
      (a.r - b.r).abs(),
      (a.b - b.b).abs(),
    ].reduce((x, y) => x > y ? x : y);
    if (diff > 0.01) {
      problems.add('${p.name}：外框最大差 ${(diff * 100).toStringAsFixed(2)}%');
    }
    // 疊放順序：兩句疊在一起時，被蓋住的那句看得到的像素數要接近
    if (c.name == '兩句疊在一起') {
      final ra = a.count / (preview.w * preview.h);
      final rb = b.count / (export.w * export.h);
      if ((ra - rb).abs() > 0.15 * (ra > rb ? ra : rb)) {
        problems.add('${p.name}：看得到的面積比例 $ra vs $rb（疊放順序可能不同）');
      }
    }
  }
  log('INFO $name：${details.join('；')}');
  if (problems.isEmpty) {
    pass(name, details.join('；'));
  } else {
    fail(name, '${problems.join('；')}｜${details.join('；')}');
  }
}

/// 把預覽的「畫面」那塊（sequence-canvas）截成圖。
Future<({Uint8List rgba, int w, int h, Uint8List png})?> _capturePreview(
  GlobalKey key,
  Log log,
) async {
  final boundary =
      key.currentContext?.findRenderObject() as RenderRepaintBoundary?;
  if (boundary == null) return null;
  RenderBox? canvas;
  void visit(Element e) {
    if (canvas != null) return;
    final w = e.widget;
    if (w.key == const ValueKey('sequence-canvas')) {
      canvas = e.renderObject as RenderBox?;
      return;
    }
    e.visitChildren(visit);
  }

  key.currentContext!.visitChildElements(visit);
  final box = canvas;
  if (box == null) return null;
  log(
    'DIAG 版面：畫面框 ${box.size.width.toStringAsFixed(0)}x${box.size.height.toStringAsFixed(0)}，'
    '左上 ${box.localToGlobal(Offset.zero, ancestor: boundary).dx.toStringAsFixed(0)},'
    '${box.localToGlobal(Offset.zero, ancestor: boundary).dy.toStringAsFixed(0)}，'
    '整個畫面 ${boundary.size.width.toStringAsFixed(0)}x${boundary.size.height.toStringAsFixed(0)}',
  );
  const ratio = 2.5;
  final image = await boundary.toImage(pixelRatio: ratio);
  final topLeft = box.localToGlobal(Offset.zero, ancestor: boundary);
  final rect = Rect.fromLTWH(
    topLeft.dx * ratio,
    topLeft.dy * ratio,
    box.size.width * ratio,
    box.size.height * ratio,
  );
  final recorder = ui.PictureRecorder();
  final canvasDraw = Canvas(recorder);
  canvasDraw.drawImageRect(
    image,
    rect,
    Rect.fromLTWH(0, 0, rect.width, rect.height),
    Paint()..filterQuality = FilterQuality.none,
  );
  final cropped = await recorder.endRecording().toImage(
    rect.width.round(),
    rect.height.round(),
  );
  image.dispose();
  final raw = await cropped.toByteData(format: ui.ImageByteFormat.rawRgba);
  final png = await cropped.toByteData(format: ui.ImageByteFormat.png);
  final result = (
    rgba: raw!.buffer.asUint8List(),
    w: cropped.width,
    h: cropped.height,
    png: png!.buffer.asUint8List(),
  );
  cropped.dispose();
  return result;
}

// ---------------------------------------------------------------------------
// 畫質：有字 vs 沒字，字的外框（含陰影、外擴 16 像素）挖掉後比 PSNR

/// 用真實橫拍影片＋直拍影片。每種編碼各匯出：沒字兩次（基準）、有字一次。
/// [encoderName]：'hardware' 或 'x264'（x264 = 讓硬體編碼一定失敗的備用路）。
Future<void> runPsnr({
  required String base,
  required String encoderName,
  required MediaRunner Function(MediaRunner) wrap,
  required Log log,
  required void Function(String, String) pass,
  required void Function(String, String) fail,
}) async {
  final inner = ContentUriMediaRunner(
    FfmpegKitRunner(),
    resolve: safParameterForRead,
  );
  final runner = wrap(inner);
  final clips = [
    Clip(file: _landscapeReal, start: 0, end: 300),
    Clip(file: _portraitReal, start: 0, end: 180),
  ];
  TextItem t(String text, int clip, int from, int len, int track, TextLook l) =>
      TextItem(
        text: text,
        clip: clip,
        from: from * 100,
        to: (from + len) * 100,
        track: track,
        look: l,
      );
  final texts = [
    t('開始 PSNR test', 0, 30, 240, 0, const TextLook(y: 0.2)),
    t(
      '這是一句很長很長的中文句子，用來確認有字和沒字的畫質差別，要換成好幾行',
      0,
      60,
      200,
      1,
      const TextLook(y: 0.55, size: 40),
    ),
    t(
      '影子 Shadow',
      0,
      90,
      150,
      2,
      const TextLook(y: 0.8, size: 80, shadowX: 20, shadowY: 20),
    ),
    t('😀🎉🔥 emoji', 1, 10, 150, 0, const TextLook(y: 0.3, size: 60)),
    t(
      '直拍上的字',
      1,
      20,
      100,
      1,
      const TextLook(y: 0.7, size: 50, color: 0xFFE000),
    ),
  ];
  const frame = Size(1920, 1080);
  // 要挖掉的外框（整段時間都挖，稍微多挖沒關係）
  final holes = [
    for (final x in texts)
      () {
        final r = textImageRect(layoutText(x.text, x.look), x.look, frame);
        final x0 = (r.x - 16).clamp(0, 1920);
        final y0 = (r.y - 16).clamp(0, 1080);
        final w = (r.width + 32).clamp(0, 1920 - x0);
        final h = (r.height + 32).clamp(0, 1080 - y0);
        return 'drawbox=x=$x0:y=$y0:w=$w:h=$h:color=black:t=fill';
      }(),
  ].join(',');

  Future<String> export(String name, List<TextItem> withTexts) async {
    final out = await Exporter(runner).export(
      clips,
      texts: withTexts,
      baseDirectory: base,
      fileName: '$name.mp4',
    );
    log('INFO $encoderName 匯出 $name：編碼器 ${out.encoderUsed}');
    return out.outputPath;
  }

  Future<double?> psnr(String a, String b) async {
    final r = await runner.startFfmpeg([
      '-i',
      a,
      '-i',
      b,
      '-filter_complex',
      '[0:v]$holes[a];[1:v]$holes[b];[a][b]psnr',
      '-f',
      'null',
      '-',
    ]).result;
    final m = RegExp(r'average:(\S+)').allMatches(r.output).lastOrNull;
    if (!r.success || m == null) {
      log('DIAG psnr 輸出：${r.output}');
      return null;
    }
    return m.group(1) == 'inf' ? double.infinity : double.parse(m.group(1)!);
  }

  final n1 = await export('psnr_${encoderName}_n1', const []);
  final n2 = await export('psnr_${encoderName}_n2', const []);
  final w = await export('psnr_${encoderName}_text', texts);
  // ffprobe 在這個流程第二次執行會亂碼（見 docs/device-testing.md），改用 ffmpeg 讀檔時印的資訊
  Future<String> probe(String path) async {
    final r = await runner.startFfmpeg([
      '-i',
      path,
      '-map',
      '0:v:0',
      '-c',
      'copy',
      '-f',
      'null',
      '-',
    ]).result;
    if (!r.success) return '失敗 ${r.output}';
    final stream = RegExp(r'Stream #0:\d.*Video: [^\n]*')
        .firstMatch(r.output)
        ?.group(0)
        ?.replaceAll(RegExp(r', \d+ kb/s'), '');
    final duration = RegExp(r'Duration: [\d:.]+')
        .firstMatch(r.output)
        ?.group(0);
    final frames = RegExp(r'frame=\s*(\d+)')
        .allMatches(r.output)
        .lastOrNull
        ?.group(1);
    return '$stream | $duration | 格數 $frames';
  }

  // 沒有字的區域（左上角 200×100），用檔案裡的色彩標記轉成 RGB 的平均色
  Future<String> tint(String path) async {
    final out = '$base/tint_${path.split('/').last}.bin';
    if (File(out).existsSync()) File(out).deleteSync();
    final r = await runner.startFfmpeg([
      '-i',
      path,
      '-vf',
      'select=eq(n\\,15),crop=200:100:0:0,scale=1:1:flags=area,format=rgb24',
      '-frames:v',
      '1',
      '-f',
      'rawvideo',
      out,
    ]).result;
    if (!r.success || !File(out).existsSync()) return '失敗 ${r.output}';
    final b = File(out).readAsBytesSync();
    return 'RGB ${b[0]},${b[1]},${b[2]}';
  }

  log('INFO $encoderName 左上角平均色 沒字：${await tint(n1)}；有字：${await tint(w)}');
  final pNone = await probe(n1);
  final pText = await probe(w);
  log('INFO $encoderName ffprobe 沒字：$pNone');
  log('INFO $encoderName ffprobe 有字：$pText');
  // 色彩標記（colorspace/primaries/trc）另外記錄，不當成長度、解析度、range 的差異
  String strip(String x) => x.replaceAllMapped(
    RegExp(r'yuv420p\((tv|pc), [^)]*\)'),
    (m) => 'yuv420p(${m.group(1)})',
  );
  log(
    'NOTE $encoderName 色彩標記 沒字：${RegExp(r'yuv420p\([^)]*\)').firstMatch(pNone)?.group(0)}；有字：${RegExp(r'yuv420p\([^)]*\)').firstMatch(pText)?.group(0)}',
  );
  strip(pNone) == strip(pText)
      ? pass('ffprobe $encoderName 有字＝沒字', pText)
      : fail('ffprobe $encoderName 有字≠沒字', '$pNone\n$pText');
  final baseline = await psnr(n1, n2);
  final withText = await psnr(n1, w);
  log('INFO $encoderName PSNR：沒字對沒字（基準）$baseline dB，有字對沒字 $withText dB');
  if (baseline == null || withText == null) {
    fail('PSNR $encoderName', '算不出來');
  } else if (baseline.isInfinite) {
    // 兩次完全一樣（x264 每次結果相同）：沒有「編碼雜訊」基準，用有字對沒字的絕對值，
    // 小項 0 量到的硬體編碼雜訊大約 36–38 dB
    withText >= 36
        ? pass('PSNR $encoderName', '基準 inf，有字對沒字 $withText dB ≥ 36')
        : fail('PSNR $encoderName', '基準 inf，有字對沒字只有 $withText dB');
  } else {
    withText >= baseline - 1
        ? pass('PSNR $encoderName', '基準 $baseline，有字對沒字 $withText ≥ 基準 − 1')
        : fail('PSNR $encoderName', '基準 $baseline，有字對沒字 $withText < 基準 − 1');
  }
}

const _landscapeReal =
    '/storage/emulated/0/DCIM/Camera/VID_20261124_111521.mp4';
const _portraitReal = '/storage/emulated/0/DCIM/Camera/VID_20261126_064721.mp4';

/// 手機測試用：不准放掉真實的相簿讀取權限。
class _GuardedContentVideos extends ContentVideos {
  const _GuardedContentVideos();

  @override
  Future<void> release(String uri) => throw StateError('手機測試不准放掉相簿權限：$uri');
}

/// 手機測試用：不准刪真實的 GIF 預覽小檔。
class _GuardedGifPreviewMaker extends GifPreviewMaker {
  _GuardedGifPreviewMaker(super.runner, super.baseDirectory);

  @override
  Future<List<String>> removeUnused(Iterable<String> sources) =>
      throw StateError('手機測試不准刪 GIF 預覽小檔');
}
