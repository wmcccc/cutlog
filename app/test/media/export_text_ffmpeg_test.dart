// 組出來的匯出指令在電腦的 FFmpeg 上真的跑一次（`docs/archive/04-text.md` 小項 3）。
// 抓濾鏡字串的引號、逗號、輸入編號寫錯；電腦是 FFmpeg 6.1、手機是 8.1.3，
// 最後仍以手機為準（`docs/verified.md`）。電腦沒有 ffmpeg 就跳過。
import 'dart:convert';
import 'dart:io';

import 'package:app/logic/clip.dart';
import 'package:app/logic/export_command.dart';
import 'package:flutter_test/flutter_test.dart';

final hasFfmpeg =
    Process.runSync('which', ['ffmpeg']).exitCode == 0 &&
    Process.runSync('which', ['ffprobe']).exitCode == 0;

void run(String tool, List<String> args) {
  final r = Process.runSync(tool, args);
  if (r.exitCode != 0) {
    fail('$tool ${args.join(' ')}\n${r.stdout}\n${r.stderr}');
  }
}

/// 輸出影片第 [n] 格、(x, y) 那個像素的亮度（0～255，tv 範圍的黑約 16、白約 235）。
int lumaAt(String video, int n, int x, int y) {
  final r = Process.runSync('ffmpeg', [
    '-v',
    'error',
    '-i',
    video,
    '-vf',
    "select='eq(n,$n)',extractplanes=y,crop=1:1:$x:$y",
    '-frames:v',
    '1',
    '-f',
    'rawvideo',
    '-',
  ], stdoutEncoding: null);
  if (r.exitCode != 0) fail('${r.stderr}');
  final bytes = r.stdout as List<int>;
  if (bytes.length != 1) fail('第 $n 格抓不到像素（${bytes.length} 個位元組）');
  return bytes.single;
}

Map<String, Object?> probe(String video) {
  final r = Process.runSync('ffprobe', [
    '-v',
    'error',
    '-count_frames',
    '-select_streams',
    'v:0',
    '-show_entries',
    'stream=width,height,pix_fmt,color_range,nb_read_frames,r_frame_rate',
    '-of',
    'json',
    video,
  ]);
  if (r.exitCode != 0) fail('${r.stderr}');
  return (jsonDecode(r.stdout as String)['streams'] as List).single
      as Map<String, Object?>;
}

void main() {
  late Directory dir;
  late String src;
  late String white; // 白色 100×50（不透明）
  late String half; // 半透明紅 100×50

  setUpAll(() {
    if (!hasFfmpeg) return;
    dir = Directory.systemTemp.createTempSync('cutlog_ffmpeg_text_');
    src = '${dir.path}/src.mp4';
    white = '${dir.path}/white.png';
    half = '${dir.path}/half.png';
    run('ffmpeg', [
      '-v',
      'error',
      '-f',
      'lavfi',
      '-i',
      'color=c=black:s=320x240:r=30:d=4',
      '-f',
      'lavfi',
      '-i',
      'sine=d=4',
      '-c:v',
      'libx264',
      '-pix_fmt',
      'yuv420p',
      '-c:a',
      'aac',
      '-shortest',
      src,
    ]);
    run('ffmpeg', [
      '-v',
      'error',
      '-f',
      'lavfi',
      '-i',
      'color=c=white:s=100x50',
      '-frames:v',
      '1',
      white,
    ]);
    run('ffmpeg', [
      '-v',
      'error',
      '-f',
      'lavfi',
      '-i',
      'color=c=red@0.5:s=100x50,format=rgba',
      '-frames:v',
      '1',
      half,
    ]);
  });

  tearDownAll(() {
    if (hasFfmpeg) dir.deleteSync(recursive: true);
  });

  ExportSource source() => ExportSource(
    clip: Clip(file: src, start: 0, end: 240), // 4 秒＝輸出 120 格
    videoLength: 240,
    hasAudio: true,
  );

  String export(String name, List<ExportTextImage> texts) {
    final out = '${dir.path}/$name.mp4';
    final args = buildExportArguments(
      [source()],
      canvas: const ExportCanvas(320, 240),
      bitrate: 2000000,
      outputPath: out,
      encoder: Encoder.software,
      textImages: texts,
    );
    run('ffmpeg', ['-v', 'error', ...args.where((a) => a != '-n')]);
    return out;
  }

  ExportTextImage image(
    String path, {
    int x = 50,
    int y = 40,
    int start = 30,
    int end = 60,
  }) => ExportTextImage(
    path: path,
    x: x,
    y: y,
    width: 100,
    height: 50,
    start: start,
    end: end,
  );

  test('文字只在 [30, 60) 輸出格出現：前一格沒有、開始那格有、最後一格有、結束那格沒有', () {
    final out = export('timing', [image(white)]);
    expect(lumaAt(out, 29, 60, 50), lessThan(40));
    expect(lumaAt(out, 30, 60, 50), greaterThan(200));
    expect(lumaAt(out, 59, 60, 50), greaterThan(200));
    expect(lumaAt(out, 60, 60, 50), lessThan(40));
    // 文字以外的地方一直是黑的
    expect(lumaAt(out, 40, 5, 5), lessThan(40));
  }, skip: hasFfmpeg ? false : '電腦沒有 ffmpeg');

  test('有文字時 ffprobe 的格式跟沒文字一樣：解析度、格數、yuv420p、tv', () {
    final plain = probe(export('plain', []));
    final texted = probe(export('texted', [image(white), image(half, x: 0)]));
    expect(texted, plain);
    expect(texted['pix_fmt'], 'yuv420p');
    // 電腦的 x264 輸出不標 color_range，改看實際亮度：tv 範圍黑 16、白 235
    final out = '${dir.path}/texted.mp4';
    expect(lumaAt(out, 5, 5, 5), inInclusiveRange(14, 18));
    expect(lumaAt(out, 40, 120, 50), inInclusiveRange(232, 237)); // 只有白圖的位置
    expect(texted['nb_read_frames'], '120');
    expect((texted['width'], texted['height']), (320, 240));
  }, skip: hasFfmpeg ? false : '電腦沒有 ffmpeg');

  test('座標是負數：圖片超出畫面的部分被切掉，指令不會失敗', () {
    final out = export('negative', [image(white, x: -40, y: -10)]);
    // 圖片實際蓋住 x 0～59、y 0～39
    expect(lumaAt(out, 40, 10, 10), greaterThan(200));
    expect(lumaAt(out, 40, 70, 10), lessThan(40));
  }, skip: hasFfmpeg ? false : '電腦沒有 ffmpeg');

  test('兩句疊在一起：後面那句蓋在前面那句上（半透明紅疊在白上不是純白）', () {
    final out = export('order', [
      image(white, start: 0, end: 60),
      image(half, start: 0, end: 60),
    ]);
    final mixed = lumaAt(out, 10, 60, 50);
    expect(mixed, lessThan(200), reason: '半透明紅疊在白上，亮度比純白低');
    expect(mixed, greaterThan(40), reason: '但底下的白還看得到');
  }, skip: hasFfmpeg ? false : '電腦沒有 ffmpeg');
}
