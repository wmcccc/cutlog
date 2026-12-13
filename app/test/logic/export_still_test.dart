import 'package:app/logic/clip.dart';
import 'package:app/logic/export_command.dart';
import 'package:flutter_test/flutter_test.dart';

const canvas = ExportCanvas(1080, 1920);

List<String> argsOf(List<Clip> clips, {Encoder encoder = Encoder.hardware}) =>
    buildExportArguments(
      [
        for (final c in clips)
          ExportSource(
            clip: c,
            videoLength: c.isStill && c.type != ClipType.freeze ? 0 : 100000,
            hasAudio: !c.isStill,
          ),
      ],
      canvas: canvas,
      bitrate: 8000000,
      outputPath: '/data/out.mp4',
      encoder: encoder,
    );

String graphOf(List<Clip> clips) {
  final a = argsOf(clips);
  return a[a.indexOf('-filter_complex') + 1];
}

List<String> inputsOf(List<String> args) => [
  for (var i = 0; i < args.length; i++)
    if (args[i] == '-i') args[i + 1],
];

const v = Clip(file: '/a.mp4', start: 0, end: 600);

void main() {
  test('黑白不是輸入檔，用濾鏡產生；其他段的輸入編號照實際輸入算', () {
    final clips = [Clip.black(frames: 180), v, Clip.white(frames: 60), v];
    final args = argsOf(clips);
    expect(inputsOf(args), ['/a.mp4', '/a.mp4']);
    final g = graphOf(clips);
    expect(g, contains('color=c=black:s=1080x1920:r=30'));
    expect(g, contains('color=c=white:s=1080x1920:r=30'));
    // 影片段用 0、1 號輸入，不是時間軸上的第 2、4 段
    expect(g, contains('[0:v]fps=30'));
    expect(g, contains('[1:v]fps=30'));
    expect(g, contains('[0:a]'));
    expect(g, contains('[1:a]'));
    expect(g, contains('concat=n=4:v=1:a=1[v][a]'));
  });

  test('黑 180 格（3 秒）＝匯出 90 格、靜音 90×1600 樣本', () {
    final g = graphOf([Clip.black(frames: 180)]);
    expect(g, contains('trim=end_frame=90'));
    expect(g, contains('anullsrc'));
    expect(g, contains('atrim=end_sample=${90 * 1600}'));
  });

  test('照片：只讀一張、疊在黑底上（透明變黑）、靜音', () {
    final clips = [Clip.photo('/p.jpg', frames: 180)];
    final args = argsOf(clips);
    final i = args.indexOf('/p.jpg');
    // 只讀一張：不能有 -loop（手機上 saf: 搭 -loop 會當掉）
    expect(args, isNot(contains('-loop')));
    expect(args[i - 1], '-i');
    final g = graphOf(clips);
    expect(g, contains('overlay'));
    expect(g, contains('format=rgba'));
    expect(g, contains('trim=end_frame=90'));
    expect(g, contains('anullsrc'));
    expect(g, isNot(contains('[0:a]')));
  });

  test('定格：從原片那格讀一格，延長成指定格數，靜音', () {
    final clips = [Clip.freeze('/a.mp4', at: 300, frames: 180)];
    final args = argsOf(clips);
    final ss = args.indexOf('-ss');
    expect(args[ss + 1], '5.000000');
    expect(args[ss + 2], '-t');
    expect(args[ss + 4], '-i');
    final g = graphOf(clips);
    expect(g, contains('tpad=stop_mode=clone'));
    expect(g, contains('trim=end_frame=90'));
    expect(g, contains('anullsrc'));
    expect(g, isNot(contains('[0:a]')));
  });

  test('影片、黑、照片、定格、影片混在一起：輸入和濾鏡數對得上', () {
    final clips = [
      v,
      Clip.black(frames: 60),
      Clip.photo('/p.jpg', frames: 120),
      Clip.freeze('/a.mp4', at: 10, frames: 60),
      v,
    ];
    final args = argsOf(clips);
    expect(inputsOf(args), ['/a.mp4', '/p.jpg', '/a.mp4', '/a.mp4']);
    final g = graphOf(clips);
    expect(g, contains('concat=n=5:v=1:a=1[v][a]'));
    for (var i = 0; i < 5; i++) {
      expect(g, contains('[v$i]'));
      expect(g, contains('[a$i]'));
    }
  });

  test('x264 也一樣能做', () {
    final a = argsOf([Clip.black(frames: 60), v], encoder: Encoder.software);
    expect(a, contains('libx264'));
  });

  test('整條只有黑白：沒有輸入檔也能組出指令', () {
    final a = argsOf([Clip.black(frames: 60)]);
    expect(inputsOf(a), isEmpty);
    expect(a, contains('-filter_complex'));
  });

  test('黑白段用的路徑檢查：不會因為 file 是空的而報錯', () {
    expect(() => argsOf([Clip.white(frames: 6)]), returnsNormally);
  });

  test('照片或定格路徑不是絕對路徑：照樣報錯並寫第幾段', () {
    expect(
      () => argsOf([Clip.black(frames: 6), Clip.photo('p.jpg', frames: 6)]),
      throwsA(isA<ArgumentError>().having((e) => '$e', 'e', contains('第 2 段'))),
    );
  });
}
