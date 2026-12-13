import 'package:app/logic/clip.dart';
import 'package:app/logic/edit_history.dart';
import 'package:app/logic/sequence.dart';
import 'package:app/logic/strip_layout.dart';
import 'package:app/logic/timeline.dart';
import 'package:app/logic/timeline_data.dart';
import 'package:app/logic/timeline_json.dart';
import 'package:flutter_test/flutter_test.dart';

Clip clip({int start = 0, int end = 120, int speed = 100, int volume = 100}) =>
    Clip(file: '/a.mp4', start: start, end: end, speed: speed, volume: volume);

void main() {
  group('Clip 預設值', () {
    test('沒傳速度、音量就是 100%', () {
      const c = Clip(file: '/a.mp4', start: 0, end: 10);
      expect((c.speed, c.volume), (100, 100));
    });
  });

  group('時間軸上的長度（剪點長度 ÷ 速度，四捨五入，最少 1 格）', () {
    test('1 倍不變、2 倍減半、0.5 倍加倍', () {
      expect(clipFrames(clip(speed: 100)), 120);
      expect(clipFrames(clip(speed: 200)), 60);
      expect(clipFrames(clip(speed: 50)), 240);
    });

    test('1.5 倍：7 格 → 5 格（4.67 進位），6 格 → 4 格', () {
      expect(clipFrames(clip(end: 7, speed: 150)), 5);
      expect(clipFrames(clip(end: 6, speed: 150)), 4);
    });

    test('剛好 .5 往上進（用整數算）：1 格 0.5 倍 = 2；3 格 2 倍 = 2（1.5 進位）', () {
      expect(clipFrames(clip(end: 1, speed: 50)), 2);
      expect(clipFrames(clip(end: 3, speed: 200)), 2);
    });

    test('再短也有 1 格', () {
      expect(clipFrames(clip(end: 1, speed: 200)), 1);
    });

    test('速度不是 10 的倍數（手改存檔）也算得出', () {
      expect(clipFrames(clip(end: 300, speed: 155)), 194);
    });
  });

  group('剪點內的位置 ↔ 時間軸上的位置', () {
    test('速度 ≥ 1 倍：時間軸位置 → 原片位置 → 時間軸位置，每格都回到原本', () {
      for (var speed = 100; speed <= 200; speed += 10) {
        final c = clip(end: 300, speed: speed);
        for (var o = 0; o < clipFrames(c); o++) {
          expect(
            timelineOffset(c, sourceOffset(c, o)),
            o,
            reason: 'speed $speed offset $o',
          );
        }
      }
    });

    test('速度 ≤ 1 倍：原片位置 → 時間軸位置 → 原片位置，每格都回到原本', () {
      for (var speed = 50; speed <= 100; speed += 10) {
        final c = clip(end: 300, speed: speed);
        for (var s = 0; s <= c.end - c.start; s++) {
          expect(
            sourceOffset(c, timelineOffset(c, s)),
            s,
            reason: 'speed $speed source $s',
          );
        }
      }
    });

    test('2 倍：時間軸上第 10 格 = 原片第 20 格；0.5 倍：第 10 格 = 原片第 5 格', () {
      expect(sourceOffset(clip(speed: 200), 10), 20);
      expect(sourceOffset(clip(speed: 50), 10), 5);
    });
  });

  group('JSON', () {
    test('預設值不寫出來（跟舊存檔一樣）', () {
      expect(encodeClip(clip()), {'file': '/a.mp4', 'start': 0, 'end': 120});
    });

    test('不是預設值才寫出來，讀回來一樣', () {
      final c = clip(speed: 150, volume: 0);
      expect(encodeClip(c), {
        'file': '/a.mp4',
        'start': 0,
        'end': 120,
        'speed': 150,
        'volume': 0,
      });
      final back = decodeTimeline(encodeTimeline([c, clip(volume: 200)]));
      expect(
        [for (final b in back) (b.speed, b.volume)],
        [(150, 0), (100, 200)],
      );
    });

    test('舊存檔（沒有這兩欄）讀成預設值', () {
      final back = decodeTimeline('[{"file":"/a.mp4","start":0,"end":5}]');
      expect((back.single.speed, back.single.volume), (100, 100));
    });

    test('存檔寫明 100 也讀得懂，再存時省略', () {
      final back = decodeTimeline(
        '[{"file":"/a.mp4","start":0,"end":5,"speed":100,"volume":100}]',
      );
      expect(encodeClip(back.single).containsKey('speed'), isFalse);
      expect(encodeClip(back.single).containsKey('volume'), isFalse);
    });

    test('不是整 10 的速度（155）讀得懂', () {
      final back = decodeTimeline(
        '[{"file":"/a.mp4","start":0,"end":5,"speed":155}]',
      );
      expect(back.single.speed, 155);
    });

    void bad(String field, String value, List<String> keywords) {
      expect(
        () => decodeTimeline(
          '[{"file":"/a.mp4","start":0,"end":5},'
          '{"file":"/a.mp4","start":0,"end":5,"$field":$value}]',
        ),
        throwsA(
          isA<TimelineFormatException>().having(
            (e) => e.message,
            'message',
            allOf([for (final k in keywords) contains(k)]),
          ),
        ),
        reason: '$field=$value',
      );
    }

    test('速度超出 50～200、音量超出 0～200：報第幾段', () {
      for (final v in ['49', '201', '-1', '0']) {
        bad('speed', v, ['第 2 段', 'speed']);
      }
      for (final v in ['-1', '201']) {
        bad('volume', v, ['第 2 段', 'volume']);
      }
    });

    test('型別錯：小數、文字、null、布林', () {
      for (final v in ['1.5', '"fast"', 'null', 'true']) {
        bad('speed', v, ['第 2 段', 'speed']);
        bad('volume', v, ['第 2 段', 'volume']);
      }
    });

    test('同一段欄位重複：報錯', () {
      expect(
        () => decodeTimeline(
          '[{"file":"/a.mp4","start":0,"end":5,"speed":150,"speed":100}]',
        ),
        throwsA(isA<TimelineFormatException>()),
      );
    });
  });

  group('validateClip', () {
    test('速度、音量超範圍丟 ClipException', () {
      for (final c in [
        clip(speed: 49),
        clip(speed: 201),
        clip(volume: -1),
        clip(volume: 201),
      ]) {
        expect(
          () => validateClip(c, videoLength: 120),
          throwsA(isA<ClipException>()),
        );
      }
    });

    test('邊界 50、200、0、200 可以', () {
      validateClip(clip(speed: 50, volume: 0), videoLength: 120);
      validateClip(clip(speed: 200, volume: 200), videoLength: 120);
    });
  });

  group('復原：只改音量或速度也算一步', () {
    test('sameClips 看速度和音量', () {
      expect(sameClips([clip()], [clip()]), isTrue);
      expect(sameClips([clip()], [clip(volume: 50)]), isFalse);
      expect(sameClips([clip()], [clip(speed: 150)]), isFalse);
    });

    test('改音量留一個復原步驟', () {
      final history = EditHistory();
      history.record(
        TimelineData(clips: [clip()]),
        TimelineData(clips: [clip(volume: 50)]),
      );
      expect(history.undoTarget!.clips.single.volume, 100);
    });
  });

  group('分割', () {
    test('兩半保留速度和音量', () {
      final c = clip(end: 120, speed: 150, volume: 30);
      final out = splitClip([c], 0, c, 60);
      expect(
        [for (final o in out) (o.start, o.end, o.speed, o.volume)],
        [(0, 60, 150, 30), (60, 120, 150, 30)],
      );
    });

    test('0.1 秒（6 格）照時間軸上的長度：2 倍的段，原片至少 11 格才能切', () {
      final c = clip(end: 100, speed: 200);
      expect(canSplitAt(c, 10), isFalse);
      expect(canSplitAt(c, 11), isTrue);
    });

    test('0.5 倍的段，原片 3 格就是時間軸 6 格，可以切', () {
      final c = clip(end: 100, speed: 50);
      expect(canSplitAt(c, 3), isTrue);
      expect(canSplitAt(c, 2), isFalse);
    });

    test('畫面上的段速度跟時間軸上不同時，不能切', () {
      final c = clip(end: 120, speed: 150);
      expect(
        () => splitClip([c], 0, clip(end: 120, speed: 100), 60),
        throwsA(isA<ClipException>()),
      );
    });
  });

  group('整條 Sequence', () {
    final seq = Sequence([
      clip(start: 0, end: 120, speed: 200), // 60 格
      clip(start: 0, end: 60), // 60 格
      clip(start: 10, end: 70, speed: 50), // 120 格
    ]);

    test('總長與每段開頭用變速後的長度', () {
      expect(seq.totalFrames, 240);
      expect([for (var i = 0; i < 3; i++) seq.startOf(i)], [0, 60, 120]);
    });

    test('整條位置換成原片位置：2 倍的段每格走 2 格，0.5 倍每格走 0.5 格', () {
      expect(seq.locate(10).sourceFrame, 20);
      expect(seq.locate(59).sourceFrame, 118);
      expect(seq.locate(60), (index: 1, sourceFrame: 0));
      expect(seq.locate(120), (index: 2, sourceFrame: 10));
      expect(seq.locate(130).sourceFrame, 15);
    });

    test('原片位置換回整條位置', () {
      expect(seq.globalOf(0, 20), 10);
      expect(seq.globalOf(2, 15), 130);
      expect(seq.globalOf(2, 70), 240);
    });

    test('每格都：整條位置 → 段和原片位置 → 整條位置，差不超過 1 格', () {
      for (var f = 0; f < seq.totalFrames; f++) {
        final at = seq.locate(f);
        expect(
          (seq.globalOf(at.index, at.sourceFrame) - f).abs() <= 1,
          isTrue,
          reason: '$f',
        );
        // 接縫上的位置不會掉到前一段
        expect(seq.startOf(at.index) <= f, isTrue);
      }
    });
  });

  group('片段列 StripLayout', () {
    test('寬度和總格數用變速後的長度', () {
      final layout = StripLayout([
        clip(end: 240, speed: 200), // 120 格
        clip(end: 60), // 60 格
      ]);
      expect(layout.totalFrames, 180);
      expect(layout.widthOf(0), 120);
      expect(layout.frameAt(layout.startOf(1)), 120);
    });
  });
}
