/// 每一段送進 concat 前，都要明確轉成標準亮度範圍（tv，16～235）。
///
/// 手機實測（FFmpeg 8.1.3）：時間軸有 JPEG 照片（全範圍 pc）時，整支輸出被標成
/// `yuvj420p`／`color_range=pc`；電腦 FFmpeg 6.1 重現不了，所以只能在指令字串上
/// 守住「每段結尾都有轉成 tv」。
library;

import 'package:app/logic/clip.dart';
import 'package:app/logic/export_command.dart';
import 'package:flutter_test/flutter_test.dart';

const canvas = ExportCanvas(1920, 1080);

String graphOf(List<ExportSource> sources) {
  final a = buildExportArguments(
    sources,
    canvas: canvas,
    bitrate: 8000000,
    outputPath: '/data/out.mp4',
  );
  return a[a.indexOf('-filter_complex') + 1];
}

ExportSource src(Clip c, {bool gif = false}) => ExportSource(
  clip: c,
  videoLength: c.isStill && c.type != ClipType.freeze ? 0 : 100000,
  hasAudio: !c.isStill && !gif,
  flattenOnBlack: gif,
);

/// 每個 `[vN]` 輸出標籤前面都要是這串。
const toTv = 'scale=out_range=tv,format=yuv420p';

void main() {
  const video = Clip(file: '/a.mp4', start: 0, end: 600);
  const photo = Clip(file: '/p.jpg', start: 0, end: 180, type: ClipType.photo);
  const black = Clip(file: '', start: 0, end: 60, type: ClipType.black);
  const white = Clip(file: '', start: 0, end: 60, type: ClipType.white);
  const freeze = Clip(
    file: '/a.mp4',
    start: 0,
    end: 90,
    type: ClipType.freeze,
    freezeAt: 30,
  );
  const gifClip = Clip(file: '/g.gif', start: 0, end: 42);

  void expectEveryVideoLabelConverted(String graph, int count) {
    for (var i = 0; i < count; i++) {
      expect(graph, contains('$toTv[v$i]'), reason: '第 $i 段結尾沒有轉成 tv：\n$graph');
    }
  }

  test('影片段結尾轉成 tv', () {
    expectEveryVideoLabelConverted(graphOf([src(video)]), 1);
  });

  test('照片段結尾轉成 tv（照片是 JPEG 全範圍，帶進輸出會變 yuvj420p）', () {
    expectEveryVideoLabelConverted(graphOf([src(video), src(photo)]), 2);
  });

  test('黑、白畫面結尾轉成 tv', () {
    expectEveryVideoLabelConverted(graphOf([src(black), src(white)]), 2);
  });

  test('定格段（一般影片、GIF）結尾轉成 tv', () {
    expectEveryVideoLabelConverted(graphOf([src(video), src(freeze)]), 2);
    const gifFreeze = Clip(
      file: '/g.gif',
      start: 0,
      end: 90,
      type: ClipType.freeze,
      freezeAt: 30,
    );
    expectEveryVideoLabelConverted(graphOf([src(gifFreeze, gif: true)]), 1);
  });

  test('GIF 段結尾轉成 tv', () {
    expectEveryVideoLabelConverted(graphOf([src(gifClip, gif: true)]), 1);
  });

  test('混合時間軸：每一段都轉成 tv', () {
    final graph = graphOf([
      src(video),
      src(black),
      src(photo),
      src(freeze),
      src(gifClip, gif: true),
    ]);
    expectEveryVideoLabelConverted(graph, 5);
  });
}
