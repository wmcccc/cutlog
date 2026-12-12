import 'package:app/media/photo_size.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_media_runner.dart';

FakeMediaRunner runner({
  bool ffmpegOk = true,
  String probeOut = '2000,3000\n',
  bool probeOk = true,
}) => FakeMediaRunner(
  onFfmpeg: (args, _) async =>
      ffmpegOk ? okResult(args) : failedResult(args, output: 'no decoder'),
  onProbe: (args) =>
      probeOk ? okResult(args, probeOut) : failedResult(args, output: 'bad'),
);

void main() {
  test('FFmpeg 轉出預覽圖（方向轉正、短邊最多 1080），再量那張圖的寬高', () async {
    final r = runner();
    final size = await readPhotoSize(r, '/p.jpg');
    expect((size.width, size.height), (2000, 3000));
    final args = r.ffmpegCalls.single;
    expect(args[args.indexOf('-i') + 1], '/p.jpg');
    expect(args, contains('-frames:v'));
    final vf = args[args.indexOf('-vf') + 1];
    expect(vf, contains('1080'));
    // 量的是轉出來的圖，不是原檔
    expect(r.probeCalls.single.last, isNot('/p.jpg'));
  });

  test('FFmpeg 讀不了：丟完整錯誤（檔案、指令、輸出）', () async {
    expect(
      () => readPhotoSize(runner(ffmpegOk: false), '/p.heic'),
      throwsA(
        isA<PhotoReadException>().having(
          (e) => e.message,
          'message',
          allOf(contains('/p.heic'), contains('no decoder')),
        ),
      ),
    );
  });

  test('量不到寬高：丟錯，不用預設值', () async {
    for (final out in ['', 'abc', '0,100', '100,-5', '1,2,3']) {
      expect(
        () => readPhotoSize(runner(probeOut: out), '/p.jpg'),
        throwsA(isA<PhotoReadException>()),
        reason: out,
      );
    }
    expect(
      () => readPhotoSize(runner(probeOk: false), '/p.jpg'),
      throwsA(isA<PhotoReadException>()),
    );
  });
}
