import 'package:app/logic/clip.dart';
import 'package:app/logic/sequence.dart';
import 'package:app/logic/timeline.dart';
import 'package:app/logic/timeline_json.dart';
import 'package:flutter_test/flutter_test.dart';

void expectFormatError(String text, List<String> keywords) {
  expect(
    () => decodeTimeline(text),
    throwsA(
      isA<TimelineFormatException>().having(
        (e) => e.message,
        'message',
        allOf([for (final k in keywords) contains(k)]),
      ),
    ),
    reason: text,
  );
}

const v = Clip(file: '/a.mp4', start: 0, end: 600); // 10 秒

void main() {
  group('靜止段的建立與長度', () {
    test('黑、白：file 是空的、從 0 開始', () {
      final black = Clip.black(frames: 180);
      expect(black.type, ClipType.black);
      expect(black.file, '');
      expect((black.start, black.end), (0, 180));
      expect(clipFrames(black), 180);
      expect(Clip.white(frames: 60).type, ClipType.white);
    });

    test('速度不影響靜止段長度（就算寫了速度也照剪點算）', () {
      final photo = Clip.photo('/p.jpg', frames: 180);
      expect(clipFrames(photo), 180);
      expect(photo.isStill, isTrue);
      expect(v.isStill, isFalse);
    });

    test('定格記停在原片第幾格', () {
      final f = Clip.freeze('/a.mp4', at: 300, frames: 180);
      expect(f.type, ClipType.freeze);
      expect(f.freezeAt, 300);
      expect(f.isStill, isTrue);
    });
  });

  group('validateClip 靜止段', () {
    test('黑白、照片不看影片長度', () {
      validateClip(Clip.black(frames: 180), videoLength: 0);
      validateClip(Clip.photo('/p.jpg', frames: 180), videoLength: 0);
    });

    test('長度要大於 0', () {
      expect(
        () => validateClip(Clip.black(frames: 0), videoLength: 0),
        throwsA(isA<ClipException>()),
      );
    });

    test('黑白不能有檔案；照片、定格要有', () {
      expect(
        () => validateClip(
          const Clip(file: '/x', start: 0, end: 60, type: ClipType.black),
          videoLength: 0,
        ),
        throwsA(isA<ClipException>()),
      );
      expect(
        () => validateClip(Clip.photo('', frames: 60), videoLength: 0),
        throwsA(isA<ClipException>()),
      );
    });

    test('定格停的那格要在原片裡', () {
      validateClip(
        Clip.freeze('/a.mp4', at: 599, frames: 60),
        videoLength: 600,
      );
      expect(
        () => validateClip(
          Clip.freeze('/a.mp4', at: 600, frames: 60),
          videoLength: 600,
        ),
        throwsA(isA<ClipException>()),
      );
      expect(
        () => validateClip(
          Clip.freeze('/a.mp4', at: -1, frames: 60),
          videoLength: 600,
        ),
        throwsA(isA<ClipException>()),
      );
    });

    test('靜止段不能有速度、音量', () {
      expect(
        () => validateClip(
          const Clip(
            file: '',
            start: 0,
            end: 60,
            type: ClipType.black,
            speed: 150,
          ),
          videoLength: 0,
        ),
        throwsA(isA<ClipException>()),
      );
    });
  });

  group('存成 JSON', () {
    test('影片照舊不寫 type', () {
      expect(encodeTimeline([v]), '[{"file":"/a.mp4","start":0,"end":600}]');
    });

    test('黑、白、照片、定格來回一致', () {
      final clips = [
        Clip.black(frames: 180),
        Clip.white(frames: 90),
        Clip.photo('content://media/1', frames: 180),
        Clip.freeze('/a.mp4', at: 300, frames: 180),
        v,
      ];
      final text = encodeTimeline(clips);
      expect(text, contains('"type":"black"'));
      expect(text, contains('"at":300'));
      final back = decodeTimeline(text);
      expect(sameClips(back, clips), isTrue);
    });

    test('舊存檔（沒有 type）照樣讀成影片', () {
      final c = decodeTimeline('[{"file":"/a.mp4","start":0,"end":60}]').single;
      expect(c.type, ClipType.video);
    });

    test('不認識的 type 報第幾段', () {
      expectFormatError(
        '[{"file":"/a.mp4","start":0,"end":60},'
        '{"file":"","start":0,"end":60,"type":"red"}]',
        ['第 2 段', 'type', 'red'],
      );
    });

    test('type 不是文字', () {
      expectFormatError('[{"file":"","start":0,"end":60,"type":3}]', [
        '第 1 段',
        'type',
      ]);
    });

    test('定格少了 at、或別的類型多了 at', () {
      expectFormatError(
        '[{"file":"/a.mp4","start":0,"end":60,"type":"freeze"}]',
        ['第 1 段', 'at'],
      );
      expectFormatError('[{"file":"/a.mp4","start":0,"end":60,"at":5}]', [
        '第 1 段',
        'at',
      ]);
      expectFormatError(
        '[{"file":"/a.mp4","start":0,"end":60,"type":"freeze","at":"x"}]',
        ['第 1 段', 'at', '整數'],
      );
    });

    test('靜止段寫了速度或音量', () {
      expectFormatError(
        '[{"file":"","start":0,"end":60,"type":"white","speed":150}]',
        ['第 1 段', 'speed'],
      );
      expectFormatError(
        '[{"file":"","start":0,"end":60,"type":"white","volume":50}]',
        ['第 1 段', 'volume'],
      );
    });

    test('黑白寫了檔名', () {
      expectFormatError(
        '[{"file":"/x.mp4","start":0,"end":60,"type":"black"}]',
        ['第 1 段', 'file'],
      );
    });
  });

  group('插在播放線', () {
    final black = Clip.black(frames: 180);

    test('空時間軸：加在最後', () {
      final r = insertAtPlayhead([], 0, black);
      expect(r.clips, [black]);
      expect(r.startFrame, 0);
    });

    test('播放線在最後（或超過）：加在最後', () {
      final r = insertAtPlayhead([v], 600, black);
      expect(r.clips.length, 2);
      expect(r.clips.last, black);
      expect(r.startFrame, 600);
      expect(insertAtPlayhead([v], 9999, black).startFrame, 600);
    });

    test('段中間：切開，插在中間', () {
      final r = insertAtPlayhead([v], 200, black);
      expect(r.clips.length, 3);
      expect((r.clips[0].start, r.clips[0].end), (0, 200));
      expect(r.clips[1], black);
      expect((r.clips[2].start, r.clips[2].end), (200, 600));
      expect(r.startFrame, 200);
      // 總長多了插入的那段，沒有少格
      expect(Sequence(r.clips).totalFrames, 600 + 180);
    });

    test('離頭不到 0.1 秒：插在交界（前面）', () {
      final r = insertAtPlayhead([v], 5, black);
      expect(r.clips.length, 2);
      expect(r.clips[0], black);
      expect(r.startFrame, 0);
    });

    test('離尾不到 0.1 秒：插在後面', () {
      final r = insertAtPlayhead([v, v], 596, black);
      expect(r.clips.length, 3);
      expect(r.clips[1], black);
      expect(r.startFrame, 600);
    });

    test('剛好離 0.1 秒（6 格）：可以切', () {
      final r = insertAtPlayhead([v], 6, black);
      expect(r.clips.length, 3);
      expect(r.clips[1], black);
    });

    test('第二段中間：整條位置換算成原片格', () {
      final r = insertAtPlayhead([v, v], 900, black);
      expect(r.clips.length, 4);
      expect((r.clips[1].start, r.clips[1].end), (0, 300));
      expect(r.clips[2], black);
      expect((r.clips[3].start, r.clips[3].end), (300, 600));
      expect(r.startFrame, 900);
    });

    test('變速的段：切在原片對的那格，總長不變', () {
      const fast = Clip(file: '/a.mp4', start: 0, end: 600, speed: 200);
      // 時間軸上 300 格；播放線 100 → 原片 200
      final r = insertAtPlayhead([fast], 100, black);
      expect((r.clips[0].start, r.clips[0].end), (0, 200));
      expect((r.clips[2].start, r.clips[2].end), (200, 600));
      expect(r.clips[0].speed, 200);
      expect(r.clips[2].speed, 200);
      expect(r.startFrame, 100);
    });

    test('太短切不了的段：插在最近的交界', () {
      const tiny = Clip(file: '/a.mp4', start: 0, end: 10);
      final r = insertAtPlayhead([tiny, tiny], 12, black);
      expect(r.clips.length, 3);
      expect(r.clips[1], black);
    });

    test('切靜止段：兩半保留類型', () {
      final photo = Clip.photo('/p.jpg', frames: 180);
      final r = insertAtPlayhead([photo], 90, black);
      expect(r.clips[0].type, ClipType.photo);
      expect(r.clips[2].type, ClipType.photo);
      expect((r.clips[0].end, r.clips[2].start), (90, 90));
    });

    test('切定格：兩半都還是定格，停的那格不變', () {
      final f = Clip.freeze('/a.mp4', at: 300, frames: 180);
      final r = insertAtPlayhead([f], 90, black);
      expect(r.clips[0].freezeAt, 300);
      expect(r.clips[2].freezeAt, 300);
      expect(r.clips[2].type, ClipType.freeze);
    });

    test('不改傳進來的清單', () {
      final list = [v];
      insertAtPlayhead(list, 200, black);
      expect(list.length, 1);
    });
  });

  group('做定格', () {
    test('把那段從播放線切開，中間放定格；原片格是播放線那格', () {
      final r = insertFreeze([v], 0, 300, frames: 180);
      expect(r.clips.length, 3);
      expect((r.clips[0].start, r.clips[0].end), (0, 300));
      expect(r.clips[1].type, ClipType.freeze);
      expect(r.clips[1].freezeAt, 300);
      expect(clipFrames(r.clips[1]), 180);
      expect((r.clips[2].start, r.clips[2].end), (300, 600));
      expect(r.startFrame, 300);
    });

    test('定格那格的前後都有影片時，總長多出定格長度', () {
      final r = insertFreeze([v], 0, 300, frames: 180);
      expect(Sequence(r.clips).totalFrames, 780);
    });

    test('在影片開頭（離頭不到 0.1 秒）也要停在那格，不是停在交界', () {
      final r = insertFreeze([v], 0, 3, frames: 180);
      expect(r.clips.first.type, ClipType.freeze);
      expect(r.clips.first.freezeAt, 3);
      // 後面的影片整段還在
      expect(r.clips.last.start, 0);
    });

    test('在影片結尾（離尾不到 0.1 秒）：停在那格，影片整段在前面', () {
      final r = insertFreeze([v], 0, 597, frames: 180);
      expect(r.clips.last.type, ClipType.freeze);
      expect(r.clips.last.freezeAt, 597);
      expect(r.clips.first.end, 600);
    });

    test('照片、黑白、定格不能做定格', () {
      for (final c in [
        Clip.photo('/p.jpg', frames: 180),
        Clip.black(frames: 180),
        Clip.freeze('/a.mp4', at: 1, frames: 60),
      ]) {
        expect(
          () => insertFreeze([c], 0, 30, frames: 60),
          throwsA(isA<ClipException>()),
        );
      }
    });

    test('變速的段：停的是原片那格，後半段保留速度', () {
      const fast = Clip(file: '/a.mp4', start: 0, end: 600, speed: 200);
      final r = insertFreeze([fast], 0, 200, frames: 90);
      expect(r.clips[1].freezeAt, 200);
      expect(r.clips[2].speed, 200);
      expect(r.clips[0].end, 200);
    });

    test('畫面上的那段跟時間軸不一樣：丟錯，不做在別段上', () {
      const other = Clip(file: '/other.mp4', start: 0, end: 600);
      expect(
        () => insertFreeze([v], 0, 300, frames: 180, expected: other),
        throwsA(isA<ClipException>()),
      );
      expect(
        () => insertFreeze([v], 0, 300, frames: 180, expected: v),
        returnsNormally,
      );
    });
  });
}
