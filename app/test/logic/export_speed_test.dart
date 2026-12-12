import 'package:app/logic/clip.dart';
import 'package:app/logic/export_command.dart';
import 'package:flutter_test/flutter_test.dart';

const canvas = ExportCanvas(1920, 1080);

String graphOf(List<(Clip, bool)> items) {
  final args = buildExportArguments(
    [
      for (final (clip, audio) in items)
        ExportSource(clip: clip, videoLength: 100000, hasAudio: audio),
    ],
    canvas: canvas,
    bitrate: 8000000,
    outputPath: '/data/out.mp4',
  );
  return args[args.indexOf('-filter_complex') + 1];
}

Clip c({int speed = 100, int volume = 100, int end = 120}) =>
    Clip(file: '/a.mp4', start: 0, end: end, speed: speed, volume: volume);

void main() {
  test('速度、音量都是預設：指令跟以前一字不差（沒有 setpts 速度、atempo、volume）', () {
    final g = graphOf([(c(), true)]);
    expect(g, isNot(contains('atempo')));
    expect(g, isNot(contains('volume=')));
    expect(g, contains('[0:v]fps=30,tpad'));
    expect(
      g,
      contains(
        '[0:a]aresample=48000,aformat=sample_fmts=fltp:channel_layouts=stereo,'
        'apad,atrim=end_sample=',
      ),
    );
  });

  test('快轉（>1 倍）：用 framerate 混合相鄰格，不丟格；慢轉維持 fps', () {
    expect(
      graphOf([(c(speed: 150), true)]),
      contains('[0:v]setpts=(PTS-STARTPTS)*100/150,framerate=fps=30,'),
    );
    expect(
      graphOf([(c(speed: 50), true)]),
      contains('[0:v]setpts=(PTS-STARTPTS)*100/50,fps=30,'),
    );
  });

  test('2 倍、120 格的段：匯出 30 格；影像先 setpts 再換幀率，聲音 atempo', () {
    final g = graphOf([(c(speed: 200), true)]);
    expect(g, contains('[0:v]setpts=(PTS-STARTPTS)*100/200,framerate=fps=30,'));
    expect(g, contains('trim=end_frame=30,'));
    expect(g, contains('atempo=2.000000'));
    expect(g, contains('atrim=end_sample=${30 * 1600}'));
  });

  test('0.5 倍：長度加倍、atempo 0.5', () {
    final g = graphOf([(c(speed: 50), true)]);
    expect(g, contains('trim=end_frame=120,'));
    expect(g, contains('atempo=0.500000'));
  });

  test('音量 50%、200%：volume 在 atempo 之後、apad 之前', () {
    final g = graphOf([(c(speed: 150, volume: 50), true)]);
    final tempo = g.indexOf('atempo=1.500000');
    final vol = g.indexOf('volume=0.500000');
    final pad = g.indexOf('apad');
    expect(tempo >= 0 && tempo < vol && vol < pad, isTrue, reason: g);
    expect(graphOf([(c(volume: 200), true)]), contains('volume=2.000000'));
  });

  test('音量 0：那段放靜音，不接原片的聲音；長度還是變速後的', () {
    final g = graphOf([(c(speed: 200, volume: 0), true)]);
    expect(g, isNot(contains('[0:a]')));
    expect(g, contains('anullsrc'));
    expect(g, contains('atrim=end_sample=${30 * 1600}'));
  });

  test('原片沒聲音、2 倍：靜音長度是變速後的（30 格）', () {
    final g = graphOf([(c(speed: 200), false)]);
    expect(g, contains('anullsrc'));
    expect(g, isNot(contains('atempo')));
    expect(g, contains('atrim=end_sample=${30 * 1600}'));
  });

  test('每段的 -t 還是原片剪點長度', () {
    final args = buildExportArguments(
      [ExportSource(clip: c(speed: 200), videoLength: 1000, hasAudio: true)],
      canvas: canvas,
      bitrate: 8000000,
      outputPath: '/data/out.mp4',
    );
    expect(args[args.indexOf('-t') + 1], '2.000000');
  });

  test('exportFrameCounts 用變速後的長度，累計分配', () {
    expect(exportFrameCounts([c(speed: 200), c(speed: 50)]), [30, 120]);
    expect(exportFrameCounts([c(end: 7, speed: 150)]), [3]); // 5 格 → 2.5 → 3
  });
}
