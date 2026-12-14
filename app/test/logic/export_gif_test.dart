/// 匯出指令裡的 GIF：讀原檔、沒有聲音、透明處疊在黑底上（手機實測不處理會變白色）。
library;

import 'package:app/logic/clip.dart';
import 'package:app/logic/export_command.dart';
import 'package:flutter_test/flutter_test.dart';

const canvas = ExportCanvas(1080, 1920);

/// [gifs] 裡的檔案當 GIF（跟 Exporter 看 ffprobe 的 codec 是 gif 一樣）。
List<String> argsOf(List<Clip> clips, {Set<String> gifs = const {}}) =>
    buildExportArguments(
      [
        for (final c in clips)
          ExportSource(
            clip: c,
            videoLength: c.isStill && c.type != ClipType.freeze ? 0 : 100000,
            hasAudio: !c.isStill && !gifs.contains(c.file),
            flattenOnBlack: gifs.contains(c.file),
          ),
      ],
      canvas: canvas,
      bitrate: 8000000,
      outputPath: '/data/out.mp4',
    );

String graphOf(List<Clip> clips, {Set<String> gifs = const {}}) {
  final a = argsOf(clips, gifs: gifs);
  return a[a.indexOf('-filter_complex') + 1];
}

const gif = '/g.gif';
const video = Clip(file: '/a.mp4', start: 0, end: 600);
// 手機實測 anim.gif：0.7 秒＝42 格
const gifClip = Clip(file: gif, start: 0, end: 42);

void main() {
  test('GIF 段：讀原檔不用 -ss／-t（手機實測 -ss 跳進最後一格會讀不到畫面），匯出 21 格', () {
    final args = argsOf([gifClip], gifs: {gif});
    final i = args.indexOf('-i');
    expect(args[i + 1], gif);
    expect(args, isNot(contains('-ss')));
    expect(args, isNot(contains('-t')));
    final g = graphOf([gifClip], gifs: {gif});
    // 先換成 60 格再照格數切，剪點才跟預覽小檔同一格
    expect(g, contains('[0:v]fps=60,trim=start_frame=0:end_frame=42,'));
    expect(g, contains('trim=end_frame=21'));
  });

  test('GIF 段從中間開始：用格數切，不用 -ss', () {
    const mid = Clip(file: gif, start: 20, end: 42);
    final args = argsOf([mid], gifs: {gif});
    expect(args, isNot(contains('-ss')));
    expect(
      graphOf([mid], gifs: {gif}),
      contains('fps=60,trim=start_frame=20:end_frame=42,'),
    );
  });

  test('GIF 之外的影片仍用 -ss／-t', () {
    final args = argsOf([video]);
    expect(args, contains('-ss'));
    expect(args, contains('-t'));
  });

  test('GIF 段：縮放後疊在黑底上，透明的地方是黑色', () {
    final g = graphOf([gifClip], gifs: {gif});
    expect(g, contains('format=rgba[g0]'));
    expect(g, contains('color=c=black:s=1080x1920:r=30[bg0]'));
    expect(g, contains('[bg0][g0]overlay=(W-w)/2:(H-h)/2:shortest=1'));
    expect(g, contains('format=yuv420p[v0]'));
    // 改成疊黑底後，不再用 pad 補黑邊
    expect(g, isNot(contains('pad=1080:1920')));
  });

  test('GIF 沒有聲音：那段放靜音，不用輸入的聲音', () {
    final g = graphOf([gifClip], gifs: {gif});
    expect(g, contains('anullsrc'));
    expect(g, isNot(contains('[0:a]')));
  });

  test('一般影片不受影響：不疊黑底、照舊補黑邊', () {
    final g = graphOf([video]);
    expect(g, isNot(contains('overlay')));
    expect(g, contains('pad=1080:1920'));
    expect(g, contains('[0:a]'));
  });

  test('影片、GIF、影片混在一起：輸入編號對，只有 GIF 疊黑底', () {
    final clips = [video, gifClip, video];
    final args = argsOf(clips, gifs: {gif});
    expect(
      [
        for (var i = 0; i < args.length; i++)
          if (args[i] == '-i') args[i + 1],
      ],
      ['/a.mp4', gif, '/a.mp4'],
    );
    final g = graphOf(clips, gifs: {gif});
    expect(g, contains('[1:v]fps=60,trim=start_frame=0:end_frame=42'));
    expect(g, contains('[0:v]fps=30'));
    expect(g, contains('[bg1][g1]overlay'));
    expect(g, isNot(contains('[bg0]')));
    expect(g, isNot(contains('[bg2]')));
    expect(g, contains('[0:a]'));
    expect(g, contains('[2:a]'));
    expect(g, isNot(contains('[1:a]')));
    expect(g, contains('concat=n=3:v=1:a=1[v][a]'));
  });

  test('GIF 變速 2 倍：先改時間再換幀率，然後才疊黑底', () {
    const fast = Clip(file: gif, start: 0, end: 42, speed: 200);
    final g = graphOf([fast], gifs: {gif});
    final retime = g.indexOf('setpts=(PTS-STARTPTS)*100/200');
    final mix = g.indexOf('framerate=fps=30');
    final over = g.indexOf('overlay');
    expect(retime, greaterThanOrEqualTo(0));
    expect(retime, lessThan(mix));
    expect(mix, lessThan(over));
  });

  test('定格取自 GIF：讀那一格，疊在黑底上', () {
    final freeze = Clip.freeze(gif, at: 30, frames: 60);
    final g = graphOf([freeze], gifs: {gif});
    expect(g, contains('[bg0][g0]overlay'));
    expect(g, contains('tpad=stop_mode=clone'));
    expect(g, contains('trim=end_frame=30'));
  });

  test('定格取自 GIF：不用 -ss（定格在最後一格時手機實測會變全黑），用格數取那一格', () {
    final freeze = Clip.freeze(gif, at: 58, frames: 60);
    final args = argsOf([freeze], gifs: {gif});
    expect(args, isNot(contains('-ss')));
    expect(args, isNot(contains('-t')));
    expect(
      graphOf([freeze], gifs: {gif}),
      contains('[0:v]fps=60,trim=start_frame=58:end_frame=59,'),
    );
  });

  test('定格取自一般影片：仍用 -ss 取那一格', () {
    final freeze = Clip.freeze('/a.mp4', at: 30, frames: 60);
    expect(argsOf([freeze]), contains('-ss'));
  });

  test('定格取自一般影片：照舊補黑邊，不疊黑底', () {
    final freeze = Clip.freeze('/a.mp4', at: 30, frames: 60);
    final g = graphOf([freeze]);
    expect(g, isNot(contains('overlay')));
    expect(g, contains('pad=1080:1920'));
  });
}
