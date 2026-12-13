/// 片段封面。
library;

import 'dart:io';

import 'package:app/logic/clip.dart';
import 'package:app/media/cover_maker.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_media_runner.dart';

const clip = Clip(file: '/videos/rec_100.mp4', start: 12, end: 300);

void main() {
  late Directory dir;
  late FakeMediaRunner runner;

  /// 假 FFmpeg：把最後一個參數（輸出檔）寫出來，除非 [fail] 或 [noOutput]。
  var fail = false;
  var noOutput = false;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('cover_test');
    fail = false;
    noOutput = false;
    runner = FakeMediaRunner(
      onFfmpeg: (args, control) async {
        if (fail) return failedResult(args, output: 'Invalid data XYZ');
        if (!noOutput) await File(args.last).writeAsBytes([1, 2, 3]);
        return okResult(args);
      },
      onProbe: (args) => throw StateError('不該用 ffprobe'),
    );
  });

  tearDown(() => dir.delete(recursive: true));

  CoverMaker maker() => CoverMaker(runner, () async => dir.path);

  group('相簿位置的封面檔名（114、129）', () {
    const a = 'content://media/picker/0/p/media/1234';
    const b =
        'content://com.android.providers.media.documents/document/video%3A1234';

    String name(String file, {int start = 0}) =>
        CoverMaker.nameFor(Clip(file: file, start: start, end: 300));

    test('只有安全字元，開頭 uri_，同一個位置每次一樣', () {
      for (final uri in [a, b, 'content://x/%E4%B8%AD%20文 #?.mp4']) {
        expect(name(uri), matches(r'^uri_[0-9a-f]+@0\.jpg$'), reason: uri);
        expect(name(uri), name(uri));
      }
    });

    test('最後一段相同的兩個位置不會撞名', () {
      expect(name(a), isNot(name('content://other/media/1234')));
      expect(name(a), isNot(name(b)));
    });

    test('名稱固定不變（不用 hashCode，重開 app 一樣）', () {
      expect(name('content://a'), 'uri_6baaaeafea3368ed@0.jpg');
    });

    test('做封面：-i 是相簿位置；清沒用到的不刪它', () async {
      const mine = Clip(file: a, start: 0, end: 300);
      final result = await maker().make(mine);

      final args = runner.ffmpegCalls.single;
      expect(args[args.indexOf('-i') + 1], a);
      expect(await maker().removeUnused([mine]), isEmpty);
      expect(File(result.path).existsSync(), isTrue);
    });
  });

  test('GIF：有預覽小檔就讀小檔（透明處是黑的），封面檔名仍用 GIF 原檔算', () async {
    const gif = 'content://media/picker/0/p/gif1';
    const preview = '/gif_previews/gif_1.mp4';
    final maker = CoverMaker(
      runner,
      () async => dir.path,
      inputFor: (file) => file == gif ? preview : file,
    );
    const mine = Clip(file: gif, start: 12, end: 42);

    final result = await maker.make(mine);

    final args = runner.ffmpegCalls.single;
    expect(args[args.indexOf('-i') + 1], preview);
    expect(args[args.indexOf('-ss') + 1], '0.200000');
    expect(result.path, endsWith(CoverMaker.nameFor(mine)));
    expect(CoverMaker.nameFor(mine), startsWith('uri_'));
  });

  test('沒給 inputFor：照原檔讀（一般影片）', () async {
    await maker().make(clip);
    final args = runner.ffmpegCalls.single;
    expect(args[args.indexOf('-i') + 1], clip.file);
  });

  test('63. 做開頭那一格：時間 = 格數÷60（第 12 格 = 0.2 秒）、不加 -pix_fmt', () async {
    final result = await maker().make(clip);

    expect(result.path, '${dir.path}/covers/rec_100@12.jpg');
    expect(File(result.path).existsSync(), isTrue);
    final args = runner.ffmpegCalls.single;
    expect(args[args.indexOf('-ss') + 1], '0.200000');
    expect(args, isNot(contains('-pix_fmt')));
    expect(args[args.indexOf('-i') + 1], clip.file);
    expect(args, containsAll(['-frames:v', '1']));
  });

  test('封面指令不加 -y：FFmpeg 在 app 裡執行，-y 會留著，害之後匯出的 -n 衝突', () async {
    await maker().make(clip);
    expect(runner.ffmpegCalls.single, isNot(contains('-y')));
  });

  group('上次做一半留下的 .part.jpg', () {
    String part() => '${dir.path}/covers/rec_100@12.part.jpg';

    test('先刪掉再做（不靠 -y 覆蓋）', () async {
      await Directory('${dir.path}/covers').create();
      await File(part()).writeAsBytes([9, 9]);
      final r = FakeMediaRunner(
        onFfmpeg: (args, control) async {
          // 跟真的 FFmpeg 一樣：沒有 -y 時輸出檔已存在就失敗
          if (!args.contains('-y') && File(args.last).existsSync()) {
            return failedResult(args, output: 'File exists');
          }
          await File(args.last).writeAsBytes([1, 2, 3]);
          return okResult(args);
        },
        onProbe: (args) => throw StateError('不該用 ffprobe'),
      );

      final result = await CoverMaker(r, () async => dir.path).make(clip);

      expect(File(result.path).readAsBytesSync(), [1, 2, 3]);
      expect(File(part()).existsSync(), isFalse);
    });

    test('刪不掉（同名的是資料夾）：完整錯誤、不叫 FFmpeg', () async {
      await Directory(part()).create(recursive: true);

      await expectLater(
        maker().make(clip),
        throwsA(
          isA<CoverException>().having(
            (e) => e.message,
            'message',
            allOf(contains('刪不掉'), contains(part())),
          ),
        ),
      );
      expect(runner.ffmpegCalls, isEmpty);
    });
  });

  test('89. 封面放 covers/，不是拖動縮圖的資料夾', () async {
    final result = await maker().make(clip);
    expect(result.path, contains('/covers/'));
    expect(result.path, isNot(contains('/thumbs')));
  });

  test('64. 只改結尾：不重做', () async {
    await maker().make(clip);
    await maker().make(
      const Clip(file: '/videos/rec_100.mp4', start: 12, end: 99),
    );
    expect(runner.ffmpegCalls, hasLength(1));
  });

  test('64b. 同一支影片不同開頭（分割、復原）的封面都留著，開 app 才清', () async {
    await maker().make(clip);
    await maker().make(
      const Clip(file: '/videos/rec_100.mp4', start: 30, end: 300),
    );

    final names = Directory(
      '${dir.path}/covers',
    ).listSync().map((e) => e.uri.pathSegments.last).toList()..sort();
    expect(names, ['rec_100@12.jpg', 'rec_100@30.jpg']);
  });

  test('65. 已經做好的（重開 app）不重做', () async {
    await maker().make(clip);
    runner.ffmpegCalls.clear();

    final again = await CoverMaker(runner, () async => dir.path).make(clip);

    expect(runner.ffmpegCalls, isEmpty);
    expect(File(again.path).existsSync(), isTrue);
  });

  test('66. FFmpeg 失敗：沒有留下半張、完整錯誤含指令與輸出', () async {
    fail = true;
    await expectLater(
      maker().make(clip),
      throwsA(
        isA<CoverException>().having(
          (e) => e.message,
          'message',
          allOf(
            contains('Invalid data XYZ'),
            contains(clip.file),
            contains('-ss'),
          ),
        ),
      ),
    );
    final left = Directory('${dir.path}/covers').listSync();
    expect(left, isEmpty);
  });

  test('FFmpeg 說成功但沒輸出：當成失敗', () async {
    noOutput = true;
    await expectLater(maker().make(clip), throwsA(isA<CoverException>()));
  });

  test('先寫 .part.jpg 再改名：做的途中正式檔名不存在', () async {
    String? seenTarget;
    String? seenPart;
    final r = FakeMediaRunner(
      onFfmpeg: (args, control) async {
        seenPart = args.last;
        seenTarget = '${dir.path}/covers/rec_100@12.jpg';
        expect(File(seenTarget!).existsSync(), isFalse);
        await File(args.last).writeAsBytes([1]);
        return okResult(args);
      },
      onProbe: (args) => throw StateError('x'),
    );
    await CoverMaker(r, () async => dir.path).make(clip);
    expect(seenPart, endsWith('.part.jpg'));
    expect(File(seenTarget!).existsSync(), isTrue);
  });

  test('70. 開 app 清掉沒用到的封面和做一半的檔，用到的留著', () async {
    await maker().make(clip);
    final folder = '${dir.path}/covers';
    await File('$folder/rec_5@0.jpg').writeAsBytes([1]);
    await File('$folder/rec_6@3.part.jpg').writeAsBytes([1]);

    final failures = await maker().removeUnused([clip]);

    expect(failures, isEmpty);
    final names = Directory(folder)
        .listSync()
        .map((e) => e.uri.pathSegments.last);
    expect(names, ['rec_100@12.jpg']);
  });

  test('70b. 還沒有封面資料夾：清也不出錯', () async {
    expect(await maker().removeUnused([clip]), isEmpty);
  });

  group('照片、定格、黑白的封面', () {
    test('定格：封面是停的那一格，檔名跟同一格的影片封面一樣（共用）', () {
      final freeze = Clip.freeze('/videos/rec_100.mp4', at: 300, frames: 180);
      expect(
        CoverMaker.nameFor(freeze),
        CoverMaker.nameFor(
          const Clip(file: '/videos/rec_100.mp4', start: 300, end: 301),
        ),
      );
    });

    test('照片：一律第 0 格，分割後的兩半共用同一張', () {
      final whole = Clip.photo('/p/a.jpg', frames: 180);
      final second = whole.copyWith(start: 90);
      expect(CoverMaker.nameFor(whole), 'a@0.jpg');
      expect(CoverMaker.nameFor(second), 'a@0.jpg');
    });

    test('黑白沒有封面：檔名是空的，要做就報錯', () async {
      expect(CoverMaker.nameFor(Clip.black(frames: 60)), '');
      await expectLater(
        maker().make(Clip.white(frames: 60)),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('定格：FFmpeg 讀停的那一格', () async {
      await maker().make(
        Clip.freeze('/videos/rec_100.mp4', at: 300, frames: 6),
      );
      final args = runner.ffmpegCalls.single;
      expect(args[args.indexOf('-ss') + 1], '5.000000');
    });

    test('照片：不加 -ss（手機實測 JPEG 加 -ss 會沒有輸出畫面，電腦 FFmpeg 6.1 同樣）', () async {
      await maker().make(Clip.photo('/p/a.jpg', frames: 60));
      expect(runner.ffmpegCalls.single, isNot(contains('-ss')));
    });

    test('預覽圖：放在 previews，短邊最多 1080，不放大', () async {
      final big = CoverMaker(
        runner,
        () async => dir.path,
        folder: 'previews',
        scale: CoverMaker.previewScale,
      );
      final result = await big.make(Clip.photo('/p/a.jpg', frames: 60));
      expect(result.path, '${dir.path}/previews/a@0.jpg');
      final args = runner.ffmpegCalls.single;
      expect(args[args.indexOf('-vf') + 1], contains('1080'));
    });
  });
}
