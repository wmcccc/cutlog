// 時間戳：設定的存檔格式、每段的時間戳軌（`docs/archive/04-text.md` 小項 5）。
import 'dart:convert';

import 'package:app/logic/capture_time.dart';
import 'package:app/logic/clip.dart';
import 'package:app/logic/sequence.dart';
import 'package:app/logic/text_item.dart';
import 'package:app/logic/text_look_json.dart';
import 'package:app/logic/timeline_json.dart';
import 'package:app/logic/timestamp.dart';
import 'package:flutter_test/flutter_test.dart';

CaptureAt at(int h, int m) => CaptureAt(DateTime.utc(2026, 12, 20, h, m));

Clip vid(String file, int start, int end, {int speed = 100}) =>
    Clip(file: file, start: start, end: end, speed: speed);

/// 每個樣式欄位都不是預設值。
const full = TextLook(
  x: -0.25,
  y: 1.75,
  align: TextAlignment.left,
  color: 0x12AB34,
  shadow: false,
  shadowX: -3,
  shadowY: 5,
  shadowOpacity: 30,
  size: 120,
  font: 'notoSansTC',
  width: 0.35,
);

void main() {
  group('預設', () {
    test('開著、右下角、右對齊、白字加陰影、比文字預設小', () {
      const s = TimestampSettings();
      expect(s.enabled, isTrue);
      expect(s.look, defaultTimestampLook);
      expect(defaultTimestampLook.align, TextAlignment.right);
      expect(defaultTimestampLook.x, greaterThan(0.5));
      expect(defaultTimestampLook.y, greaterThan(0.5));
      expect(defaultTimestampLook.color, 0xFFFFFF);
      expect(defaultTimestampLook.shadow, isTrue);
      expect(defaultTimestampLook.size, lessThan(defaultTextSize));
    });

    test('預設值本身在合理範圍內（存了再讀得回來）', () {
      expect(clampLook(defaultTimestampLook), defaultTimestampLook);
    });
  });

  group('存檔格式', () {
    test('預設值寫出來是空物件，讀回來一樣', () {
      final json = encodeTimestamp(const TimestampSettings());
      expect(json, '{}');
      expect(decodeTimestamp(json), const TimestampSettings());
    });

    test('關掉：只寫 enabled', () {
      const s = TimestampSettings(enabled: false);
      expect(jsonDecode(encodeTimestamp(s)), {'enabled': false});
      expect(decodeTimestamp(encodeTimestamp(s)), s);
    });

    test('每個欄位都不是預設值：寫出再讀回完全一樣', () {
      const s = TimestampSettings(enabled: false, look: full);
      expect(decodeTimestamp(encodeTimestamp(s)), s);
    });

    test('只寫一部分欄位：其他用時間戳的預設值（不是文字的預設）', () {
      final s = decodeTimestamp('{"size":90}');
      expect(s.enabled, isTrue);
      expect(s.look, defaultTimestampLook.copyWith(size: 90));
    });

    test('樣式剛好等於文字預設值也能存回來（不會被當成沒寫）', () {
      const s = TimestampSettings(look: TextLook());
      expect(decodeTimestamp(encodeTimestamp(s)), s);
    });

    test('寫出的欄位都是認得的欄位', () {
      const s = TimestampSettings(enabled: false, look: full);
      final keys = (jsonDecode(encodeTimestamp(s)) as Map).keys.toSet();
      expect(keys.difference({'enabled', ...lookFields}), isEmpty);
    });

    void bad(String json, String key) {
      expect(
        () => decodeTimestamp(json),
        throwsA(
          isA<TimelineFormatException>().having(
            (e) => e.message,
            'message',
            contains(key),
          ),
        ),
        reason: json,
      );
    }

    test('壞資料逐項報錯，訊息有欄位名稱', () {
      bad('', '時間戳');
      bad('{', '時間戳');
      bad('[]', '物件');
      bad('"x"', '物件');
      bad('null', '物件');
      bad('{"colour":"#FFFFFF"}', 'colour');
      bad('{"enabled":"yes"}', 'enabled');
      bad('{"enabled":1}', 'enabled');
      bad('{"x":-1.5}', 'x');
      bad('{"y":2.5}', 'y');
      bad('{"x":"a"}', 'x');
      bad('{"size":7}', 'size');
      bad('{"size":301}', 'size');
      bad('{"size":50.5}', 'size');
      bad('{"width":0.05}', 'width');
      bad('{"width":1.5}', 'width');
      bad('{"color":"FFFFFF"}', 'color');
      bad('{"color":"#FFF"}', 'color');
      bad('{"align":"middle"}', 'align');
      bad('{"font":"comic"}', 'font');
      bad('{"shadow":"on"}', 'shadow');
      bad('{"shadowX":31}', 'shadowX');
      bad('{"shadowOpacity":101}', 'shadowOpacity');
    });
  });

  group('每段的時間戳', () {
    final a = vid('a.mp4', 0, 600); // 600 格
    final b = vid('b.mp4', 100, 400); // 300 格
    final infos = {'a.mp4': at(9, 41), 'b.mp4': at(10, 15)};

    test('每段一個，範圍剛好是那段在時間軸上的範圍', () {
      final cues = timestampCues([a, b], infos);
      expect(cues.length, 2);
      expect((cues[0].start, cues[0].end, cues[0].clip), (0, 600, 0));
      expect((cues[1].start, cues[1].end, cues[1].clip), (600, 900, 1));
      expect(cues[0].label, '2026.12.20 09:41');
      expect(cues[1].label, '2026.12.20 10:15');
      expect(cues.every((c) => c.status == StampStatus.shown), isTrue);
    });

    test('關掉：什麼都不產生', () {
      expect(timestampCues([a, b], infos, enabled: false), isEmpty);
    });

    test('沒有片段：沒有時間戳', () {
      expect(timestampCues(const [], infos), isEmpty);
    });

    test('分割後兩段同一個時間', () {
      final cues = timestampCues([
        vid('a.mp4', 0, 200),
        vid('a.mp4', 200, 600),
      ], infos);
      expect(cues.map((c) => c.label), [
        '2026.12.20 09:41',
        '2026.12.20 09:41',
      ]);
      expect((cues[0].end, cues[1].start), (200, 200));
    });

    test('定格用原片的時間；照片用照片的時間', () {
      final cues = timestampCues(
        [
          Clip.freeze('a.mp4', at: 30, frames: 180),
          Clip.photo('p.jpg', frames: 180),
        ],
        {'a.mp4': at(9, 41), 'p.jpg': at(12, 0)},
      );
      expect(cues.map((c) => c.label), [
        '2026.12.20 09:41',
        '2026.12.20 12:00',
      ]);
      expect((cues[0].start, cues[0].end), (0, 180));
      expect((cues[1].start, cues[1].end), (180, 360));
    });

    test('黑白畫面沒有時間戳，前後的段位置不變', () {
      final cues = timestampCues([
        a,
        Clip.black(frames: 180),
        b,
        Clip.white(frames: 60),
      ], infos);
      expect(cues.length, 2);
      expect((cues[0].start, cues[0].end), (0, 600));
      expect((cues[1].start, cues[1].end), (780, 1080));
    });

    test('沒有時間的檔案（本來就沒記）：不產生，也不是錯誤', () {
      final cues = timestampCues(
        [a, b],
        {'a.mp4': const CaptureNone('檔案沒有記拍攝時間'), 'b.mp4': at(10, 15)},
      );
      expect(cues.length, 1);
      expect(cues.single.clip, 1);
    });

    test('讀取出錯的段：產生「錯誤」的時間戳，帶完整錯誤，範圍照樣對', () {
      final cues = timestampCues(
        [a, b],
        {'a.mp4': const CaptureError('權限沒了\n完整錯誤'), 'b.mp4': at(10, 15)},
      );
      expect(cues.length, 2);
      expect(cues[0].status, StampStatus.error);
      expect(cues[0].label, '!');
      expect(cues[0].error, '權限沒了\n完整錯誤');
      expect((cues[0].start, cues[0].end), (0, 600));
      expect(cues[1].status, StampStatus.shown);
    });

    test('還沒讀到的檔案：先不產生', () {
      final cues = timestampCues([a, b], {'b.mp4': at(10, 15)});
      expect(cues.map((c) => c.clip), [1]);
    });

    test('手機實測數字：60.024fps 原片、1.5 倍速、145.433 秒', () {
      // 145.433 秒 ≒ 8726 格（1/60 秒）；1.5 倍速 → ceil 後四捨五入
      final fast = vid('a.mp4', 0, 8726, speed: 150);
      final next = vid('b.mp4', 0, 300);
      final cues = timestampCues([fast, next], infos);
      final total = Sequence([fast, next]);
      expect(cues[0].start, 0);
      expect(cues[0].end, clipFrames(fast));
      expect(cues[1].start, cues[0].end);
      expect(cues[1].end, total.totalFrames);
    });

    test('變速、剪點之後：範圍用 clipFrames，段與段銜接沒有空隙也不重疊', () {
      final clips = [
        vid('a.mp4', 17, 333, speed: 150),
        vid('b.mp4', 5, 6, speed: 200),
        vid('a.mp4', 0, 1000, speed: 50),
      ];
      final cues = timestampCues(clips, infos);
      expect(cues.first.start, 0);
      for (var i = 1; i < cues.length; i++) {
        expect(cues[i].start, cues[i - 1].end);
      }
      expect(cues.last.end, Sequence(clips).totalFrames);
    });

    test('每一格最多一個時間戳', () {
      final clips = [a, b, Clip.black(frames: 10), a];
      final cues = timestampCues(clips, infos);
      final total = Sequence(clips).totalFrames;
      for (var f = 0; f < total; f++) {
        expect(
          cues.where((c) => f >= c.start && f < c.end).length <= 1,
          isTrue,
        );
      }
    });
  });

  group('哪些檔案要讀時間', () {
    test('影片、照片、定格要讀；黑白不用；同一支只算一次', () {
      final files = filesNeedingTime([
        vid('a.mp4', 0, 100),
        Clip.black(frames: 60),
        vid('a.mp4', 100, 200),
        Clip.photo('p.jpg', frames: 60),
        Clip.freeze('b.mp4', at: 3, frames: 60),
        Clip.white(frames: 60),
      ]);
      expect(files, ['a.mp4', 'p.jpg', 'b.mp4']);
    });

    test('沒有片段：空的', () {
      expect(filesNeedingTime(const []), isEmpty);
    });
  });

  group('匯出用：合併連續同一個時間', () {
    test('相鄰、同一個時間的合成一個；不相鄰（中間隔了黑畫面）不合', () {
      final infos = {'a.mp4': at(9, 41), 'b.mp4': at(9, 41)};
      final clips = [
        vid('a.mp4', 0, 100),
        vid('a.mp4', 100, 200),
        vid('b.mp4', 0, 100),
        Clip.black(frames: 60),
        vid('a.mp4', 0, 100),
      ];
      final merged = mergeCues(timestampCues(clips, infos));
      expect(merged.map((c) => (c.start, c.end)), [(0, 300), (360, 460)]);
      expect(merged.every((c) => c.label == '2026.12.20 09:41'), isTrue);
    });

    test('時間不同不合', () {
      final infos = {'a.mp4': at(9, 41), 'b.mp4': at(9, 42)};
      final merged = mergeCues(
        timestampCues([vid('a.mp4', 0, 100), vid('b.mp4', 0, 100)], infos),
      );
      expect(merged.length, 2);
    });

    test('出錯的段不合併進去，也不留在結果裡', () {
      final infos = <String, CaptureInfo>{
        'a.mp4': at(9, 41),
        'b.mp4': const CaptureError('壞'),
      };
      final merged = mergeCues(
        timestampCues([vid('a.mp4', 0, 100), vid('b.mp4', 0, 100)], infos),
      );
      expect(merged.map((c) => c.clip), [0]);
    });
  });
}
