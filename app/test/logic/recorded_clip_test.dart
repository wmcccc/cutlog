import 'package:app/logic/clip.dart';
import 'package:app/logic/frame_time.dart';
import 'package:app/logic/recorded_clip.dart';
import 'package:flutter_test/flutter_test.dart';

const path = '/data/videos/video_1.mp4';

Clip? record(Duration length) =>
    recordedClip(path, lengthInFrames: videoLengthInFrames(length));

void main() {
  test('0 格：丟掉', () {
    expect(recordedClip(path, lengthInFrames: 0), isNull);
  });

  test('9 格：丟掉', () {
    expect(recordedClip(path, lengthInFrames: 9), isNull);
  });

  test('剛好 10 格：留下，整支當一段', () {
    final clip = recordedClip(path, lengthInFrames: 10)!;
    expect(clip.file, path);
    expect(clip.start, 0);
    expect(clip.end, 10);
  });

  test('長度不是整格：往下取（差 1 微秒不到 10 格就丟）', () {
    expect(record(const Duration(microseconds: 166666)), isNull);
    expect(record(const Duration(microseconds: 166667))!.end, 10);
  });

  test('手機實測的非整數幀率：60.024fps 的 10 張畫面不到 10 格，丟掉', () {
    // 10 / 60.024 = 0.166600 秒 → 9.996 格
    expect(record(const Duration(microseconds: 166600)), isNull);
  });

  test('一般長度、滿 60 秒（可能多幾格）', () {
    expect(record(const Duration(microseconds: 5016667))!.end, 301);
    expect(record(const Duration(microseconds: 60050000))!.end, 3603);
  });

  test('負的長度、空白路徑：丟錯，不當成「太短」默默吞掉', () {
    expect(
      () => recordedClip(path, lengthInFrames: -1),
      throwsA(isA<ClipException>()),
    );
    expect(
      () => recordedClip('  ', lengthInFrames: 100),
      throwsA(isA<ClipException>()),
    );
    expect(
      () => recordedClip('', lengthInFrames: 0),
      throwsA(isA<ClipException>()),
    );
  });
}
