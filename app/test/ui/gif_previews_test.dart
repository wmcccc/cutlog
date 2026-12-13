/// GIF 預覽小檔的索引：開 app 時清掉沒用到的、記下用到的；匯入新的 GIF 時加進去。
library;

import 'package:app/media/gif_preview_maker.dart';
import 'package:app/ui/gif_previews.dart';
import 'package:app/ui/thumbs_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../media/fake_gif_preview_maker.dart';

const a = 'content://media/picker/0/p/media/1';
const b = 'content://media/picker/0/p/media/2';
const stale = 'content://media/picker/0/p/media/3';

void main() {
  late FakeGifPreviewMaker maker;
  late ProviderContainer c;

  setUp(() {
    maker = FakeGifPreviewMaker();
    c = ProviderContainer.test(
      overrides: [gifPreviewMakerProvider.overrideWithValue(maker)],
    );
  });

  Map<String, String> index() => c.read(gifPreviewsProvider);

  test('一開始是空的', () {
    expect(index(), isEmpty);
  });

  test('add：記下這個 GIF 的預覽小檔，其他的不動', () {
    c.read(gifPreviewsProvider.notifier).add(a, '/p/a.mp4');
    c.read(gifPreviewsProvider.notifier).add(b, '/p/b.mp4');
    expect(index(), {a: '/p/a.mp4', b: '/p/b.mp4'});
  });

  test('tidy：把時間軸用到的 GIF 的小檔載進索引；沒用到的請製作器刪掉', () async {
    maker.existing = [
      FakeGifPreviewMaker.pathOf(a),
      FakeGifPreviewMaker.pathOf(stale),
    ];

    final problems = await c.read(gifPreviewsProvider.notifier).tidy({a, b});

    expect(problems, isEmpty);
    expect(maker.keepAsked, {a, b});
    // b 沒有小檔（不是 GIF，或轉檔檔案不見）：不放進索引，播放時照原檔
    expect(index(), {a: FakeGifPreviewMaker.pathOf(a)});
  });

  test('tidy：時間軸沒有用到的就全部清掉，索引清空', () async {
    c.read(gifPreviewsProvider.notifier).add(a, '/p/a.mp4');
    maker.existing = [FakeGifPreviewMaker.pathOf(a)];

    await c.read(gifPreviewsProvider.notifier).tidy({});

    expect(maker.keepAsked, isEmpty);
    expect(index(), isEmpty);
  });

  test('tidy：刪不掉的原因回傳給呼叫的人（要顯示），其他照做', () async {
    maker.existing = [FakeGifPreviewMaker.pathOf(a)];
    maker.removeFailures = ['刪不掉沒用到的 GIF 預覽小檔 /x：Permission denied'];

    final problems = await c.read(gifPreviewsProvider.notifier).tidy({a});

    expect(problems, ['刪不掉沒用到的 GIF 預覽小檔 /x：Permission denied']);
    expect(index(), {a: FakeGifPreviewMaker.pathOf(a)});
  });

  test('tidy：製作器自己丟例外：原樣丟出去（不吞掉）', () async {
    maker.removeError = StateError('讀不了資料夾');
    await expectLater(
      c.read(gifPreviewsProvider.notifier).tidy({a}),
      throwsA(isA<StateError>()),
    );
  });

  test('縮圖：GIF 讀預覽小檔，其他影片照原檔；資料夾和長度不變', () {
    c.read(gifPreviewsProvider.notifier).add(a, '/p/a.mp4');
    final calls = <(String, Duration, String)>[];
    final start = withGifPreviews(({
      required videoPath,
      required videoLength,
      required directory,
    }) {
      calls.add((videoPath, videoLength, directory));
      throw StateError('只記錄參數');
    }, () => c.read(gifPreviewsProvider));

    for (final path in [a, b]) {
      expect(
        () => start(
          videoPath: path,
          videoLength: const Duration(milliseconds: 700),
          directory: '/t$path',
        ),
        throwsStateError,
      );
    }

    expect(calls, [
      ('/p/a.mp4', const Duration(milliseconds: 700), '/t$a'),
      (b, const Duration(milliseconds: 700), '/t$b'),
    ]);
  });

  test('小檔檔名對得上 nameFor（索引靠檔名找）', () {
    expect(FakeGifPreviewMaker.pathOf(a), endsWith(GifPreviewMaker.nameFor(a)));
  });
}
