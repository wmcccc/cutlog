/// GIF 預覽小檔：匯入時轉一次，預覽播它，匯出讀原檔。
/// 數字照手機實測：anim.gif 0.7 秒＝42 格；轉成每秒 60 格後格數剛好對（`docs/verified.md`）。
library;

import 'dart:io';

import 'package:app/media/gif_preview_maker.dart';
import 'package:app/media/video_info.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_media_runner.dart';

const gif = 'content://media/picker/0/p/media/1234';

void main() {
  late Directory dir;
  late FakeMediaRunner runner;
  var fail = false;
  var noOutput = false;

  /// 假 ffprobe 回報的小檔長度（秒）。
  var previewSeconds = '0.700000';
  Object? probeError;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('gif_preview_test');
    fail = false;
    noOutput = false;
    previewSeconds = '0.700000';
    probeError = null;
    runner = FakeMediaRunner(
      onFfmpeg: (args, control) async {
        if (fail) return failedResult(args, output: 'Invalid data XYZ');
        if (!noOutput) await File(args.last).writeAsBytes([1, 2, 3]);
        return okResult(args);
      },
      onProbe: (args) {
        if (probeError != null) {
          return failedResult(args, output: '打不開 ${args.last}');
        }
        return okResult(
          args,
          probeJson(
            width: 320,
            height: 240,
            duration: previewSeconds,
            formatDuration: previewSeconds,
            audio: false,
          ),
        );
      },
    );
  });

  tearDown(() => dir.delete(recursive: true));

  GifPreviewMaker maker() => GifPreviewMaker(runner, () async => dir.path);

  Future<VideoInfo> infoOf({int w = 320, int h = 240, String sec = '0.7'}) =>
      readVideoInfo(
        FakeMediaRunner(
          onFfmpeg: (a, c) async => throw StateError('不該執行 FFmpeg'),
          onProbe: (args) => okResult(
            args,
            gifProbeJson(duration: '${sec}00000', width: w, height: h),
          ),
        ),
        gif,
      );

  group('檔名', () {
    test('只有安全字元，開頭 gif_，同一個位置每次一樣', () {
      for (final uri in [gif, 'content://x/%E4%B8%AD%20文 #?.gif']) {
        expect(GifPreviewMaker.nameFor(uri), matches(r'^gif_[0-9a-f]+\.mp4$'));
        expect(GifPreviewMaker.nameFor(uri), GifPreviewMaker.nameFor(uri));
      }
    });

    test('不同的 GIF 不會撞名', () {
      expect(
        GifPreviewMaker.nameFor(gif),
        isNot(GifPreviewMaker.nameFor('content://media/picker/0/p/media/1235')),
      );
    });

    test('名稱固定不變（不用 hashCode，重開 app 一樣）', () {
      expect(
        GifPreviewMaker.nameFor('content://a'),
        'gif_6baaaeafea3368ed.mp4',
      );
    });
  });

  group('轉檔指令（手機實測過的做法）', () {
    test('讀 GIF 原檔、不要聲音、每秒 60 格、疊黑底、yuv420p，輸出到 .part.mp4', () async {
      await maker().make(gif, await infoOf());

      final args = runner.ffmpegCalls.single;
      expect(args[args.indexOf('-i') + 1], gif);
      expect(args, contains('-an'));
      expect(args, containsAllInOrder(['-pix_fmt', 'yuv420p']));
      expect(args, containsAllInOrder(['-c:v', 'libx264']));
      final graph = args[args.indexOf('-filter_complex') + 1];
      expect(graph, contains('fps=60'));
      expect(graph, contains('color=c=black:s=320x240:r=60'));
      expect(graph, contains('overlay=shortest=1'));
      expect(args.last, endsWith('.part.mp4'));
      expect(args.last, startsWith('${dir.path}/gif_previews/'));
      // 不用 -y／-n（FFmpeg 在 app 裡執行，會留在全域害匯出的 -n 衝突）
      expect(args, isNot(contains('-y')));
      expect(args, isNot(contains('-n')));
    });

    test('奇數寬高（手機實測 321×241 不處理會失敗）：湊成偶數 320×240', () async {
      previewSeconds = '1.000000';
      await maker().make(gif, await infoOf(w: 321, h: 241, sec: '1.0'));

      final graph = runner
          .ffmpegCalls
          .single[runner.ffmpegCalls.single.indexOf('-filter_complex') + 1];
      expect(graph, contains('scale=trunc(iw/2)*2:trunc(ih/2)*2'));
      expect(graph, contains('color=c=black:s=320x240:r=60'));
    });
  });

  group('做好之後', () {
    test('回傳 gif_previews/ 裡的檔案；.part 不留；做完才改名', () async {
      final path = await maker().make(gif, await infoOf());

      expect(path, '${dir.path}/gif_previews/${GifPreviewMaker.nameFor(gif)}');
      expect(File(path).existsSync(), isTrue);
      final names = Directory('${dir.path}/gif_previews')
          .listSync()
          .map((e) => e.path)
          .toList();
      expect(names.where((n) => n.contains('.part')), isEmpty);
    });

    test('量小檔的長度：跟 GIF 差 1 格以內才算對（41 對 42）', () async {
      previewSeconds = '0.683400'; // 41 格（格數無條件捨去，0.683333 會變 40）
      final path = await maker().make(gif, await infoOf());
      expect(File(path).existsSync(), isTrue);
    });

    test('長度差超過 1 格：報錯，寫出兩邊的格數，不留小檔', () async {
      previewSeconds = '0.650000'; // 39 格
      await expectLater(
        maker().make(gif, await infoOf()),
        throwsA(
          isA<GifPreviewException>().having(
            (e) => e.message,
            'message',
            allOf(contains('39'), contains('42'), contains(gif)),
          ),
        ),
      );
      expect(
        File('${dir.path}/gif_previews/${GifPreviewMaker.nameFor(gif)}')
            .existsSync(),
        isFalse,
      );
      expect(
        Directory('${dir.path}/gif_previews')
            .listSync()
            .where((e) => e.path.contains('.part')),
        isEmpty,
      );
    });

    test('已經做過的不重做', () async {
      final info = await infoOf();
      await maker().make(gif, info);
      await maker().make(gif, info);
      expect(runner.ffmpegCalls, hasLength(1));
    });

    test('上次做一半留下的 .part.mp4：先刪掉再做（不靠 -y 覆蓋）', () async {
      final folder = Directory('${dir.path}/gif_previews')..createSync();
      final stale = File(
        '${folder.path}/${GifPreviewMaker.nameFor(gif).replaceAll('.mp4', '.part.mp4')}',
      )..writeAsBytesSync([9, 9, 9, 9, 9]);

      final path = await maker().make(gif, await infoOf());

      expect(File(path).lengthSync(), 3, reason: '是這次做的，不是舊的 5 bytes');
      expect(stale.existsSync(), isFalse);
    });
  });

  group('失敗要寫完整錯誤（不偷偷改播原檔）', () {
    test('FFmpeg 失敗：錯誤有 GIF、指令、回傳碼、FFmpeg 輸出；不留半成品', () async {
      fail = true;
      await expectLater(
        maker().make(gif, await infoOf()),
        throwsA(
          isA<GifPreviewException>().having(
            (e) => e.message,
            'message',
            allOf(
              contains(gif),
              contains('ffmpeg '),
              contains('回傳碼：1'),
              contains('Invalid data XYZ'),
            ),
          ),
        ),
      );
      expect(Directory('${dir.path}/gif_previews').listSync(), isEmpty);
    });

    test('FFmpeg 說成功但沒有輸出：當成失敗', () async {
      noOutput = true;
      await expectLater(
        maker().make(gif, await infoOf()),
        throwsA(isA<GifPreviewException>()),
      );
    });

    test('小檔讀不出來（ffprobe 失敗）：報錯，附 ffprobe 的完整訊息', () async {
      probeError = true;
      await expectLater(
        maker().make(gif, await infoOf()),
        throwsA(
          isA<GifPreviewException>().having(
            (e) => e.message,
            'message',
            allOf(contains(gif), contains('打不開')),
          ),
        ),
      );
      expect(
        File('${dir.path}/gif_previews/${GifPreviewMaker.nameFor(gif)}')
            .existsSync(),
        isFalse,
      );
    });
  });

  group('列出、清理', () {
    test('list：只列做好的，不列 .part', () async {
      final path = await maker().make(gif, await infoOf());
      File('${dir.path}/gif_previews/gif_aaaa.part.mp4').writeAsBytesSync([1]);

      expect(await maker().list(), [path]);
    });

    test('還沒有資料夾：list 是空的、清理不出錯', () async {
      expect(await maker().list(), isEmpty);
      expect(await maker().removeUnused([gif]), isEmpty);
    });

    test('removeUnused：時間軸用到的留著，沒用到的和 .part 刪掉', () async {
      final info = await infoOf();
      final keep = await maker().make(gif, info);
      final other = await maker().make('content://other/1', info);
      final part = File('${dir.path}/gif_previews/gif_bbbb.part.mp4')
        ..writeAsBytesSync([1]);

      final failures = await maker().removeUnused([gif]);

      expect(failures, isEmpty);
      expect(File(keep).existsSync(), isTrue);
      expect(File(other).existsSync(), isFalse);
      expect(part.existsSync(), isFalse);
    });
  });
}
