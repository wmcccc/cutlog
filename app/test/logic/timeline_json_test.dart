import 'dart:math';

import 'package:app/logic/clip.dart';
import 'package:app/logic/timeline_json.dart';
import 'package:flutter_test/flutter_test.dart';

/// 把片段攤開成可以直接比較內容的資料。
List<(String, int, int)> values(List<Clip> clips) => [
  for (final clip in clips) (clip.file, clip.start, clip.end),
];

void expectRoundTrip(List<Clip> clips) {
  expect(values(decodeTimeline(encodeTimeline(clips))), values(clips));
}

/// 讀 [text] 必須報錯，而且錯誤訊息包含每一個 [keywords]。
void expectFormatError(String text, List<String> keywords) {
  expect(
    () => decodeTimeline(text),
    throwsA(
      isA<TimelineFormatException>().having(
        (e) => e.message,
        'message',
        allOf([for (final keyword in keywords) contains(keyword)]),
      ),
    ),
    reason: text,
  );
}

const good = '{"file":"a.mp4","start":0,"end":60}';

void main() {
  group('C. 存成 JSON 再讀回來', () {
    test('24. 一個片段', () {
      const clips = [Clip(file: '/sdcard/a.mp4', start: 120, end: 300)];

      expect(
        encodeTimeline(clips),
        '[{"file":"/sdcard/a.mp4","start":120,"end":300}]',
      );
      expectRoundTrip(clips);
    });

    test('25. 空的時間軸', () {
      expect(encodeTimeline(const []), '[]');
      expect(decodeTimeline('[]'), isEmpty);
    });

    test('26. 路徑有中文、空格、引號', () {
      expectRoundTrip(const [
        Clip(file: '/sdcard/Pictures/我/a "b" \'c\' \\d.mp4', start: 1, end: 2),
      ]);
    });

    test('27. 同一支影片出現兩次，兩段都保留', () {
      expectRoundTrip(const [
        Clip(file: 'a.mp4', start: 0, end: 60),
        Clip(file: 'a.mp4', start: 0, end: 60),
      ]);
    });

    test('28. 1000 個片段，數量和順序正確', () {
      expectRoundTrip([
        for (var i = 0; i < 1000; i++)
          Clip(file: 'video_$i.mp4', start: i * 600, end: i * 600 + 599),
      ]);
    });

    test('29. 隨機 5000 組合格剪點', () {
      final random = Random(2);

      expectRoundTrip([
        for (var i = 0; i < 5000; i++)
          () {
            final start = random.nextInt(431999);
            final end = start + 1 + random.nextInt(432000 - start);
            return Clip(file: 'video_$i.mp4', start: start, end: end);
          }(),
      ]);
    });
  });

  group('D. 讀到壞資料', () {
    test('30. 不是正確的 JSON', () {
      for (final text in ['', 'abc', '[{"file":"a.mp4",']) {
        expectFormatError(text, ['不是正確的 JSON']);
      }
    });

    test('31. 最外層不是陣列', () {
      for (final text in ['{}', good, '5', 'null']) {
        expectFormatError(text, ['應該是陣列']);
      }
    });

    test('32. 陣列裡放的不是片段', () {
      for (final text in ['[1, 2]', '[null]', '["a.mp4"]', '[[]]']) {
        expectFormatError(text, ['第 1 段']);
      }
    });

    test('33. 缺欄位', () {
      expectFormatError('[{"start":0,"end":60}]', ['第 1 段', 'file']);
      expectFormatError('[{"file":"a.mp4","end":60}]', ['第 1 段', 'start']);
      expectFormatError('[{"file":"a.mp4","start":0}]', ['第 1 段', 'end']);
    });

    test('34. 型別錯或是 null', () {
      expectFormatError('[{"file":5,"start":0,"end":60}]', ['第 1 段', 'file']);
      expectFormatError('[{"file":"a.mp4","start":"120","end":300}]', [
        '第 1 段',
        'start',
      ]);
      expectFormatError('[{"file":"a.mp4","start":null,"end":300}]', [
        '第 1 段',
        'start',
      ]);
      expectFormatError('[{"file":"a.mp4","start":0,"end":true}]', [
        '第 1 段',
        'end',
      ]);
    });

    test('35. 格數不是整數', () {
      expectFormatError('[{"file":"a.mp4","start":121.5,"end":300}]', [
        '第 1 段',
        'start',
        '整數',
      ]);
    });

    test('36. 只有第 2 段壞掉，整份報錯並指出第 2 段', () {
      expectFormatError('[$good,{"file":"b.mp4","start":0},$good]', [
        '第 2 段',
        'end',
      ]);
    });
  });

  group('E. 小幫手函式', () {
    Matcher formatError(List<String> keywords) => throwsA(
      isA<TimelineFormatException>().having(
        (e) => e.message,
        'message',
        allOf([for (final keyword in keywords) contains(keyword)]),
      ),
    );

    test('43. encodeClip 剛好有三個欄位', () {
      expect(encodeClip(const Clip(file: 'a.mp4', start: 120, end: 300)), {
        'file': 'a.mp4',
        'start': 120,
        'end': 300,
      });
    });

    test('44. decodeClip 讀出片段；有不認識的欄位就報錯', () {
      final clip = decodeClip({'file': 'a.mp4', 'start': 120, 'end': 300}, 1);
      expect(values([clip]), [('a.mp4', 120, 300)]);

      expect(
        () => decodeClip({
          'file': 'a.mp4',
          'start': 120,
          'end': 300,
          'opacity': 0.5,
        }, 6),
        formatError(['第 6 段', '不認識的欄位', 'opacity']),
      );
    });

    test('45. decodeClip 拿到的不是片段', () {
      for (final data in <Object?>[5, null, 'a.mp4', <Object?>[]]) {
        expect(
          () => decodeClip(data, 7),
          formatError(['第 7 段']),
          reason: '$data',
        );
      }
    });

    test('46. readFile', () {
      expect(readFile({'file': 'a.mp4'}, 1), 'a.mp4');
      expect(readFile({'file': '/sdcard/我/旅行 1.mp4'}, 1), '/sdcard/我/旅行 1.mp4');

      for (final data in <Map<String, Object?>>[
        {},
        {'file': null},
        {'file': 5},
      ]) {
        expect(
          () => readFile(data, 3),
          formatError(['第 3 段', 'file']),
          reason: '$data',
        );
      }
    });

    test('47. readFrame', () {
      expect(readFrame({'start': 0}, 'start', 1), 0);
      expect(readFrame({'end': 432000}, 'end', 1), 432000);

      for (final data in <Map<String, Object?>>[
        {},
        {'start': null},
        {'start': '120'},
      ]) {
        expect(
          () => readFrame(data, 'start', 4),
          formatError(['第 4 段', 'start']),
          reason: '$data',
        );
      }
      for (final value in [121.5, 120.0]) {
        expect(
          () => readFrame({'end': value}, 'end', 4),
          formatError(['第 4 段', 'end', '整數']),
          reason: '$value',
        );
      }
    });

    test('48. 錯誤轉成文字就是訊息本身', () {
      expect(const ClipException('剪點錯了').toString(), '剪點錯了');
      expect(const TimelineFormatException('資料錯了').toString(), '資料錯了');
    });
  });

  group('F. 使用者手動改壞的時間軸', () {
    test('61. 同一段的欄位寫兩次：報錯', () {
      expectFormatError(
        '[{"file":"a.mp4","file":"b.mp4","start":0,"end":60}]',
        ['第 1 段', 'file', '重複'],
      );
      expectFormatError('[{"file":"a.mp4","start":0,"start":30,"end":60}]', [
        '第 1 段',
        'start',
        '重複',
      ]);
      expectFormatError('[{"file":"a.mp4","start":0,"end":60,"end":90}]', [
        '第 1 段',
        'end',
        '重複',
      ]);
    });

    test('62. 欄位寫兩次、值一樣也報錯', () {
      expectFormatError('[{"file":"a.mp4","start":0,"start":0,"end":60}]', [
        '第 1 段',
        'start',
        '重複',
      ]);
    });

    test('63. 第 2 段的欄位寫兩次：指出第 2 段', () {
      expectFormatError(
        '[$good,{"file":"b.mp4","file":"b.mp4","start":0,"end":60}]',
        ['第 2 段', 'file', '重複'],
      );
    });

    test('64. 不認識的欄位：報錯，並寫出欄位名稱', () {
      expectFormatError('[{"file":"a.mp4","start":0,"end":60,"Start":30}]', [
        '第 1 段',
        '不認識的欄位',
        'Start',
      ]);
      expectFormatError('[{"file":"a.mp4","start":0,"end":60,"opacity":0.5}]', [
        '第 1 段',
        '不認識的欄位',
        'opacity',
      ]);
    });

    test('65. 打錯大小寫：報不認識的欄位，而不是缺欄位', () {
      expectFormatError('[{"file":"a.mp4","Start":0,"end":60}]', [
        '第 1 段',
        '不認識的欄位',
        'Start',
      ]);
    });

    test('66. 格數寫成小數、科學記號、大到存不下：報應該是整數', () {
      for (final value in ['120.0', '1e2', '9223372036854775808']) {
        expectFormatError('[{"file":"a.mp4","start":$value,"end":300}]', [
          '第 1 段',
          'start',
          '整數',
        ]);
      }
    });

    test('67. 常見的手誤：報不是正確的 JSON', () {
      for (final text in [
        '﻿[]', // 檔案開頭有看不見的 BOM
        '[$good,]', // 最後多一個逗號
        '[{"file":"a.mp4","start":0,"end":60,}]',
        '// 備註\n[]', // 註解
        "[{'file':'a.mp4','start':0,'end':60}]", // 單引號
        '[{file:"a.mp4","start":0,"end":60}]', // 欄位名稱沒加引號
        '[{"file":"a.mp4","start":+5,"end":60}]', // 數字前加 +
        '[{"file":"a.mp4","start":05,"end":60}]', // 數字前補 0
      ]) {
        expectFormatError(text, ['不是正確的 JSON']);
      }
    });

    test('68. 結尾多空行：照常讀', () {
      expect(values(decodeTimeline('[$good]\n\n')), [('a.mp4', 0, 60)]);
    });

    test('69. 第 2 段整個不是片段：指出第 2 段', () {
      expectFormatError('[$good,5]', ['第 2 段', '不是片段']);
    });

    test('70. 格式對但剪點不合理：讀取放行，再由 validateClip 報錯', () {
      for (final text in [
        '[{"file":"a.mp4","start":-5,"end":60}]', // 開始是負數
        '[{"file":"a.mp4","start":300,"end":120}]', // 頭尾顛倒
        '[{"file":"","start":0,"end":60}]', // 路徑空
      ]) {
        final clips = decodeTimeline(text);
        expect(clips, hasLength(1), reason: text);
        expect(
          () => validateClip(clips.single, videoLength: 600),
          throwsA(isA<ClipException>()),
          reason: text,
        );
      }
    });
  });
}
