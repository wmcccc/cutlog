import 'dart:io';

import 'package:app/logic/clip.dart';
import 'package:app/media/exporter.dart';
import 'package:app/media/media_runner.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_media_runner.dart';

/// 假 FFmpeg／ffprobe：原片、照片預覽圖、輸出檔各回各的。
class World {
  World({this.photoSize = '2000,3000\n', this.photoOk = true}) {
    root = Directory.systemTemp.createTempSync('cutlog_still_');
    Directory('${root.path}/out').createSync();
    video = '${root.path}/a.mp4';
    File(video).writeAsStringSync('v');
    runner = FakeMediaRunner(onFfmpeg: _ffmpeg, onProbe: _probe);
    exporter = Exporter(runner);
  }

  late final Directory root;
  late final String video;
  late final FakeMediaRunner runner;
  late final Exporter exporter;
  final String photoSize;
  final bool photoOk;

  /// 輸出檔要回報的長度（秒）。
  String outSeconds = '3.000000';
  int outW = 1080;
  int outH = 1920;
  final List<List<String>> exportCalls = [];

  Future<MediaResult> _ffmpeg(List<String> args, FakeJobControl c) async {
    if (args.contains('-frames:v')) {
      return photoOk
          ? okResult(args)
          : failedResult(args, output: 'Invalid data');
    }
    exportCalls.add(args);
    File(args.last).writeAsStringSync('data');
    return okResult(args);
  }

  MediaResult _probe(List<String> args) {
    final last = args.last;
    if (last.endsWith('probe.jpg')) return okResult(args, photoSize);
    if (last == video) return okResult(args, probeJson());
    return okResult(args, outJson(outSeconds, outW, outH));
  }

  Future<ExportResult> export(List<Clip> clips) => exporter.export(
    clips,
    baseDirectory: '${root.path}/out',
    fileName: 'o.mp4',
  );

  String get graph {
    final a = exportCalls.last;
    return a[a.indexOf('-filter_complex') + 1];
  }

  String option(String name) {
    final a = exportCalls.last;
    return a[a.indexOf(name) + 1];
  }

  void dispose() => root.deleteSync(recursive: true);
}

String outJson(String duration, int w, int h) => probeJson(
  duration: duration,
  width: w,
  height: h,
  avgFrameRate: '30/1',
  rFrameRate: '30/1',
);

void main() {
  late World w;
  tearDown(() => w.dispose());

  test('整條只有黑：不讀任何原片，畫面 1080×1920，位元率用預設值', () async {
    w = World();
    await w.export([Clip.black(frames: 180)]);
    expect(w.graph, contains('s=1080x1920'));
    expect(w.option('-b:v'), '10000000');
    expect(w.runner.probeCalls.length, 1); // 只有驗輸出
  });

  test('黑接橫拍影片：方向看影片，不看黑', () async {
    w = World();
    w.outSeconds = '5.000000';
    w.outW = 1920;
    w.outH = 1080;
    await w.export([
      Clip.black(frames: 180),
      Clip(file: w.video, start: 0, end: 120),
    ]);
    expect(w.graph, contains('s=1920x1080'));
    expect(w.option('-b:v'), '16000000');
  });

  test('照片：用轉正後的大小決定畫面（直的 2000×3000 → 1080×1620）', () async {
    w = World();
    w.outH = 1620;
    final photo = Clip.photo('/sdcard/p.jpg', frames: 180);
    await w.export([photo]);
    expect(w.graph, contains('s=1080x1620'));
  });

  test('照片讀不了：整份不匯出，寫第幾段和完整錯誤', () async {
    w = World(photoOk: false);
    await expectLater(
      w.export([
        Clip.black(frames: 60),
        Clip.photo('/sdcard/p.heic', frames: 180),
      ]),
      throwsA(
        isA<ExportException>().having(
          (e) => e.message,
          'message',
          allOf(
            contains('第 2 段'),
            contains('/sdcard/p.heic'),
            contains('Invalid data'),
          ),
        ),
      ),
    );
    expect(w.exportCalls, isEmpty);
  });

  test('定格：讀來源影片（同一支只讀一次），畫面跟那支影片', () async {
    w = World();
    w.outSeconds = '7.000000';
    w.outW = 1920;
    w.outH = 1080;
    await w.export([
      Clip(file: w.video, start: 0, end: 120),
      Clip.freeze(w.video, at: 60, frames: 180),
      Clip(file: w.video, start: 120, end: 240),
    ]);
    final probes = w.runner.probeCalls.where((a) => a.last == w.video);
    expect(probes.length, 1);
    expect(w.graph, contains('tpad'));
  });

  test('定格停的那格超出原片：報第幾段', () async {
    w = World();
    await expectLater(
      w.export([Clip.freeze(w.video, at: 999999, frames: 180)]),
      throwsA(
        isA<ClipException>().having(
          (e) => e.message,
          'message',
          contains('第 1 段'),
        ),
      ),
    );
  });

  test('定格的來源影片被刪掉：報第幾段打不開', () async {
    w = World();
    await expectLater(
      w.export([
        Clip.black(frames: 60),
        Clip.freeze('${w.root.path}/gone.mp4', at: 1, frames: 60),
      ]),
      throwsA(
        isA<ExportException>().having(
          (e) => e.message,
          'message',
          contains('第 2 段'),
        ),
      ),
    );
  });
}
