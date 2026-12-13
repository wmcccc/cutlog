import 'package:app/logic/clip.dart';
import 'package:app/logic/resize.dart';
import 'package:flutter_test/flutter_test.dart';

// 原片 600 格（10 秒）。
const long = 600;
const video = Clip(file: '/a.mp4', start: 120, end: 300);

void main() {
  group('影片：右邊', () {
    test('拉長到指定長度', () {
      final c = resizeClip(
        video,
        fromStart: false,
        frames: 240,
        videoLength: long,
      );
      expect((c.start, c.end), (120, 360));
    });

    test('縮短', () {
      final c = resizeClip(
        video,
        fromStart: false,
        frames: 60,
        videoLength: long,
      );
      expect((c.start, c.end), (120, 180));
    });

    test('拉過原片結尾就停在結尾', () {
      final c = resizeClip(
        video,
        fromStart: false,
        frames: 9999,
        videoLength: long,
      );
      expect((c.start, c.end), (120, 600));
    });

    test('最短 6 格（0.1 秒）', () {
      final c = resizeClip(
        video,
        fromStart: false,
        frames: 1,
        videoLength: long,
      );
      expect((c.start, c.end), (120, 126));
    });
  });

  group('影片：左邊', () {
    test('縮短：結尾不動，開頭往後', () {
      final c = resizeClip(
        video,
        fromStart: true,
        frames: 60,
        videoLength: long,
      );
      expect((c.start, c.end), (240, 300));
    });

    test('拉長：開頭往前', () {
      final c = resizeClip(
        video,
        fromStart: true,
        frames: 240,
        videoLength: long,
      );
      expect((c.start, c.end), (60, 300));
    });

    test('拉過原片開頭就停在 0', () {
      final c = resizeClip(
        video,
        fromStart: true,
        frames: 9999,
        videoLength: long,
      );
      expect((c.start, c.end), (0, 300));
    });

    test('最短 6 格', () {
      final c = resizeClip(
        video,
        fromStart: true,
        frames: 0,
        videoLength: long,
      );
      expect((c.start, c.end), (294, 300));
    });
  });

  group('變速的段：長度是時間軸上看到的', () {
    const fast = Clip(file: '/a.mp4', start: 0, end: 300, speed: 200);

    test('2 倍：時間軸 60 格 = 原片 120 格', () {
      final c = resizeClip(
        fast,
        fromStart: false,
        frames: 60,
        videoLength: long,
      );
      expect((c.start, c.end), (0, 120));
      expect(clipFrames(c), 60);
    });

    test('2 倍拉長 1 秒 = 多用原片 2 秒', () {
      final c = resizeClip(
        fast,
        fromStart: false,
        frames: 210,
        videoLength: long,
      );
      expect((c.start, c.end), (0, 420));
    });

    test('0.5 倍：時間軸 60 格 = 原片 30 格', () {
      const slow = Clip(file: '/a.mp4', start: 100, end: 200, speed: 50);
      final c = resizeClip(
        slow,
        fromStart: true,
        frames: 60,
        videoLength: long,
      );
      expect((c.start, c.end), (170, 200));
      expect(clipFrames(c), 60);
    });

    test('最短仍然是時間軸 6 格', () {
      for (final speed in [50, 100, 150, 200]) {
        final clip = Clip(file: '/a.mp4', start: 0, end: 300, speed: speed);
        final c = resizeClip(
          clip,
          fromStart: false,
          frames: 1,
          videoLength: long,
        );
        expect(clipFrames(c), greaterThanOrEqualTo(6), reason: '速度 $speed');
      }
    });
  });

  group('靜止段：沒有上限', () {
    test('照片兩邊都只是改長度', () {
      final photo = Clip.photo('/p.jpg', frames: 180);
      for (final side in [true, false]) {
        final c = resizeClip(
          photo,
          fromStart: side,
          frames: 900,
          videoLength: 0,
        );
        expect((c.start, c.end), (0, 900));
      }
    });

    test('黑畫面最短 6 格', () {
      final c = resizeClip(
        Clip.black(frames: 180),
        fromStart: false,
        frames: 2,
        videoLength: 0,
      );
      expect((c.start, c.end), (0, 6));
    });

    test('定格拉長後停的還是同一格', () {
      final freeze = Clip.freeze('/a.mp4', at: 240, frames: 180);
      final c = resizeClip(
        freeze,
        fromStart: false,
        frames: 300,
        videoLength: long,
      );
      expect(c.end, 300);
      expect(c.freezeAt, 240);
      expect(c.type, ClipType.freeze);
    });
  });

  group('存檔不合理', () {
    test('本來就比 0.1 秒短：可以拉長、不能再縮', () {
      const tiny = Clip(file: '/a.mp4', start: 100, end: 103);
      final longer = resizeClip(
        tiny,
        fromStart: false,
        frames: 30,
        videoLength: long,
      );
      expect(longer.end, 130);
      final same = resizeClip(
        tiny,
        fromStart: false,
        frames: 1,
        videoLength: long,
      );
      expect(same.end, 103);
    });

    test('結尾超過原片長度：丟錯，不照錯的數字拉', () {
      const bad = Clip(file: '/a.mp4', start: 0, end: 900);
      expect(
        () => resizeClip(bad, fromStart: false, frames: 100, videoLength: long),
        throwsA(isA<ClipException>()),
      );
    });

    test('影片長度不正確：丟錯', () {
      expect(
        () => resizeClip(video, fromStart: false, frames: 100, videoLength: 0),
        throwsA(isA<ClipException>()),
      );
    });
  });
}
