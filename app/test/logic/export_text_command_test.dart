// 匯出指令裡的文字疊圖（`docs/archive/04-text.md` 小項 3「指令組得對」）。
import 'package:app/logic/clip.dart';
import 'package:app/logic/export_command.dart';
import 'package:flutter_test/flutter_test.dart';

const canvas = ExportCanvas(1920, 1080);

ExportSource video(String file) => ExportSource(
  clip: Clip(file: file, start: 0, end: 600),
  videoLength: 6000,
  hasAudio: true,
);

ExportTextImage image(
  String path, {
  int x = 100,
  int y = 200,
  int width = 400,
  int height = 120,
  int start = 30,
  int end = 120,
}) => ExportTextImage(
  path: path,
  x: x,
  y: y,
  width: width,
  height: height,
  start: start,
  end: end,
);

List<String> build(
  List<ExportSource> sources, {
  List<ExportTextImage>? texts,
  ExportCanvas canvas = canvas,
}) {
  if (texts == null) {
    return buildExportArguments(
      sources,
      canvas: canvas,
      bitrate: 8000000,
      outputPath: '/data/out.mp4',
    );
  }
  return buildExportArguments(
    sources,
    canvas: canvas,
    bitrate: 8000000,
    outputPath: '/data/out.mp4',
    textImages: texts,
  );
}

String filterOf(List<String> args) => args[args.indexOf('-filter_complex') + 1];

List<String> inputsOf(List<String> args) => [
  for (var i = 0; i < args.length - 1; i++)
    if (args[i] == '-i') args[i + 1],
];

void main() {
  final sources = [video('/a.mp4')];

  test('沒有文字：指令跟現在完全一樣', () {
    expect(build(sources, texts: const []), build(sources));
    expect(filterOf(build(sources)), contains('concat=n=1:v=1:a=1[v][a]'));
  });

  test('文字圖片排在片段輸入後面，濾鏡用它的輸入編號', () {
    final args = build(
      [video('/a.mp4'), video('/b.mp4')],
      texts: [image('/t/0.png'), image('/t/1.png', x: 5)],
    );
    expect(inputsOf(args), ['/a.mp4', '/b.mp4', '/t/0.png', '/t/1.png']);
    final filter = filterOf(args);
    expect(filter, contains('[2:v]'));
    expect(filter, contains('[3:v]'));
  });

  test('每張文字圖片的輸入前都有 -threads 1（句數多時不讓執行緒爆量）', () {
    final args = build(
      [video('/a.mp4')],
      texts: [image('/t/0.png'), image('/t/1.png')],
    );
    for (final path in ['/t/0.png', '/t/1.png']) {
      final i = args.indexOf(path);
      expect(args.sublist(i - 3, i + 1), ['-threads', '1', '-i', path]);
    }
    // 片段輸入不受影響
    expect(args.indexOf('/a.mp4') - 1, isNot(args.indexOf('-threads') + 2));
  });

  test('黑白不佔輸入：有 GIF、照片、黑白混在一起時編號仍對', () {
    final mixed = [
      video('/a.mp4'),
      ExportSource(
        clip: Clip.black(frames: 60),
        videoLength: 0,
        hasAudio: false,
      ),
      ExportSource(
        clip: Clip.photo('/p.jpg', frames: 180),
        videoLength: 0,
        hasAudio: false,
      ),
      ExportSource(
        clip: Clip(file: '/g.gif', start: 0, end: 300),
        videoLength: 300,
        hasAudio: false,
        flattenOnBlack: true,
      ),
      ExportSource(
        clip: Clip.white(frames: 60),
        videoLength: 0,
        hasAudio: false,
      ),
    ];
    final args = build(mixed, texts: [image('/t/0.png'), image('/t/1.png')]);
    // 影片、照片、GIF 三個輸入，文字是第 3、4 個
    expect(inputsOf(args), [
      '/a.mp4',
      '/p.jpg',
      '/g.gif',
      '/t/0.png',
      '/t/1.png',
    ]);
    final filter = filterOf(args);
    expect(filter, contains('[3:v]'));
    expect(filter, contains('[4:v]'));
    expect(filter, isNot(contains('[5:v]')));
  });

  test('疊放：第一句先疊、第二句疊在它上面；時間是輸出格，結束那格不顯示', () {
    final args = build(
      sources,
      texts: [
        image('/t/0.png', x: 100, y: 200, start: 30, end: 120),
        image('/t/1.png', x: 7, y: 9, start: 31, end: 32),
      ],
    );
    final filter = filterOf(args);
    final first = filter.indexOf("overlay=100:200:enable='between(n,30,119)'");
    final second = filter.indexOf("overlay=7:9:enable='between(n,31,31)'");
    expect(first, greaterThan(0));
    expect(second, greaterThan(first));
    expect(filter.indexOf('[1:v]'), lessThan(filter.indexOf('[2:v]')));
  });

  test('疊完仍轉 tv、yuv420p，最後輸出還是 [v]；-map 不變', () {
    final args = build(sources, texts: [image('/t/0.png')]);
    final last = filterOf(args).split(';').last;
    expect(last, contains('scale=out_range=tv'));
    expect(last, endsWith('format=yuv420p[v]'));
    expect(args, containsAllInOrder(['-map', '[v]', '-map', '[a]']));
  });

  test('座標可以是負數（一部分在畫面外）', () {
    final args = build(
      sources,
      texts: [image('/t/0.png', x: -40, y: -10, width: 400)],
    );
    expect(filterOf(args), contains("overlay=-40:-10:enable="));
  });

  test('整張圖都在畫面外：不放進指令（輸入也不加）', () {
    final outside = [
      image('/t/a.png', x: 1920), // 剛好在右邊外
      image('/t/b.png', y: 1080), // 剛好在下面外
      image('/t/c.png', x: -400, width: 400), // 剛好在左邊外
      image('/t/d.png', y: -120, height: 120), // 剛好在上面外
    ];
    expect(build(sources, texts: outside), build(sources));
    final partly = build(sources, texts: [image('/t/e.png', x: -399)]);
    expect(inputsOf(partly), contains('/t/e.png'));
  });

  test('輸出畫面是直的、不同大小：位置照傳進來的像素用，不再換算', () {
    final args = build(
      sources,
      canvas: const ExportCanvas(720, 1280),
      texts: [image('/t/0.png', x: 10, y: 1200, height: 100)],
    );
    expect(filterOf(args), contains('overlay=10:1200:'));
  });

  test('100 句文字的指令組得出來', () {
    final texts = [
      for (var i = 0; i < 100; i++)
        image('/t/$i.png', x: i * 5, y: i * 3, start: i, end: i + 10),
    ];
    final args = build(sources, texts: texts);
    expect(inputsOf(args).length, 101);
    expect('overlay='.allMatches(filterOf(args)).length, 100);
    expect(filterOf(args), contains('[100:v]'));
  });

  group('不合理的輸入：丟 ArgumentError，不產生指令', () {
    test('開始不小於結束（0 格的文字）', () {
      expect(
        () => build(sources, texts: [image('/t/0.png', start: 5, end: 5)]),
        throwsArgumentError,
      );
    });

    test('圖片路徑不是絕對路徑', () {
      expect(
        () => build(sources, texts: [image('t/0.png')]),
        throwsArgumentError,
      );
    });

    test('圖片大小不是正的', () {
      expect(
        () => build(sources, texts: [image('/t/0.png', width: 0)]),
        throwsArgumentError,
      );
    });
  });
}
