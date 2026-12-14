import 'dart:convert';

import 'package:app/logic/clip.dart';
import 'package:app/logic/text_item.dart';
import 'package:app/logic/text_json.dart';
import 'package:app/logic/timeline_json.dart';
import 'package:flutter_test/flutter_test.dart';

// 第 2 段 1.5 倍速、剪點從第 60 格開始：時間軸上 600～760 格
const a = Clip(file: '/v/rec_1.mp4', start: 0, end: 600);
const b = Clip(file: '/v/rec_2.mp4', start: 60, end: 300, speed: 150);
const clips = [a, b];

/// 每個欄位都不是預設值的一句。
const full = TextItem(
  text: '哈囉 Hi 123 😀\n第二行',
  clip: 1,
  from: 9000,
  to: 21000,
  track: 2,
  look: TextLook(
    x: -0.25,
    y: 1.75,
    align: TextAlignment.right,
    color: 0x12AB34,
    shadow: false,
    shadowX: -3,
    shadowY: 5,
    shadowOpacity: 30,
    size: 120,
    font: 'notoSansTC',
    width: 0.35,
  ),
);

/// 只有必填欄位的一句。
const minimal = TextItem(text: 'A', clip: 0, from: 0, to: 18000);

void expectSameText(TextItem actual, TextItem expected) {
  expect(actual.text, expected.text);
  expect(actual.clip, expected.clip);
  expect(actual.from, expected.from);
  expect(actual.to, expected.to);
  expect(actual.track, expected.track);
  final l = actual.look;
  final e = expected.look;
  expect(
    [
      l.x,
      l.y,
      l.align,
      l.color,
      l.shadow,
      l.shadowX,
      l.shadowY,
      l.shadowOpacity,
      l.size,
      l.font,
      l.width,
    ],
    [
      e.x,
      e.y,
      e.align,
      e.color,
      e.shadow,
      e.shadowX,
      e.shadowY,
      e.shadowOpacity,
      e.size,
      e.font,
      e.width,
    ],
  );
}

/// 一句文字的 JSON，[changes] 蓋掉或加欄位；值是 [_remove] 的欄位拿掉。
String one(Map<String, Object?> changes) {
  final item = <String, Object?>{
    'text': 'A',
    'clip': 0,
    'from': 0,
    'to': 18000,
    ...changes,
  }..removeWhere((_, v) => identical(v, _remove));
  return jsonEncode([item]);
}

const _remove = Object();

void expectFormatError(String json, List<String> words) {
  expect(
    () => decodeTexts(json),
    throwsA(
      isA<TimelineFormatException>().having(
        (e) => e.message,
        'message',
        allOf([for (final w in words) contains(w)]),
      ),
    ),
  );
}

void expectInvalid(List<TextItem> texts, List<String> words) {
  expect(
    () => validateTexts(clips, texts),
    throwsA(
      isA<TimelineFormatException>().having(
        (e) => e.message,
        'message',
        allOf([for (final w in words) contains(w)]),
      ),
    ),
  );
}

void main() {
  group('寫出再讀回', () {
    test('每個欄位都一樣（含換行、emoji、負的位置）', () {
      final back = decodeTexts(encodeTexts([full, minimal]));
      expect(back, hasLength(2));
      expectSameText(back[0], full);
      expectSameText(back[1], minimal);
    });

    test('預設值不寫出來；沒寫的欄位讀回預設值', () {
      final json = jsonDecode(encodeTexts([minimal])) as List;
      expect((json.single as Map).keys.toSet(), {'text', 'clip', 'from', 'to'});
      final back = decodeTexts(one({})).single;
      expect(back.track, 0);
      const d = TextLook();
      expect(back.look.color, 0xFFFFFF);
      expect(back.look.align, TextAlignment.center);
      expect(back.look.shadow, isTrue);
      expect([back.look.x, back.look.y], [0.5, 0.5]);
      expect(back.look.size, d.size);
      expect(back.look.width, d.width);
    });

    test('位置寫成整數也讀得懂', () {
      final back = decodeTexts(one({'x': 1, 'y': -1})).single;
      expect([back.look.x, back.look.y], [1.0, -1.0]);
    });

    test('空陣列 = 沒有文字', () {
      expect(decodeTexts('[]'), isEmpty);
    });

    test('合理的文字檢查通過（頭尾相接的同一條軌不算重疊）', () {
      validateTexts(clips, [
        full,
        minimal,
        const TextItem(text: 'B', clip: 0, from: 18000, to: 36000),
      ]);
    });
  });

  group('格式壞掉：逐項報錯，寫出第幾句哪個欄位', () {
    test('不是 JSON、不是陣列、不是一句的資料', () {
      expectFormatError('{', ['JSON']);
      expectFormatError('{"text": "A"}', ['陣列']);
      expectFormatError('[1]', ['第 1 句']);
    });

    test('不認識的欄位', () {
      expectFormatError(one({'colour': '#FFFFFF'}), ['第 1 句', 'colour']);
    });

    test('同一句的欄位重複', () {
      expectFormatError(
        '[{"text":"A","clip":0,"from":0,"to":18000,"from":6000}]',
        ['第 1 句', 'from', '重複'],
      );
    });

    test('第 2 句壞掉就寫第 2 句', () {
      final json = jsonEncode([
        jsonDecode(one({}))[0],
        {'text': 'B', 'clip': 0, 'from': -1, 'to': 18000},
      ]);
      expectFormatError(json, ['第 2 句', 'from']);
    });

    test('少了必填欄位', () {
      for (final key in ['text', 'clip', 'from', 'to']) {
        expectFormatError(one({key: _remove}), ['第 1 句', key]);
      }
    });

    test('文字是空字串、不是文字', () {
      expectFormatError(one({'text': ''}), ['第 1 句', 'text']);
      expectFormatError(one({'text': 3}), ['第 1 句', 'text']);
    });

    test('格數：負數、小數、開始 ≥ 結束', () {
      expectFormatError(one({'from': -100}), ['第 1 句', 'from']);
      expectFormatError(one({'from': 1.5}), ['第 1 句', 'from']);
      expectFormatError(one({'to': '18000'}), ['第 1 句', 'to']);
      expectFormatError(one({'from': 18000}), ['第 1 句', 'from', 'to']);
      expectFormatError(one({'from': 20000}), ['第 1 句', 'from', 'to']);
    });

    test('段落編號、軌道編號是負數', () {
      expectFormatError(one({'clip': -1}), ['第 1 句', 'clip']);
      expectFormatError(one({'track': -1}), ['第 1 句', 'track']);
      expectFormatError(one({'track': 0.5}), ['第 1 句', 'track']);
    });

    test('顏色格式錯', () {
      for (final bad in ['#FFF', 'white', '#GGGGGG', 'FFFFFF', '#FFFFFF00']) {
        expectFormatError(one({'color': bad}), ['第 1 句', 'color']);
      }
      expectFormatError(one({'color': 16777215}), ['第 1 句', 'color']);
    });

    test('顏色大小寫都讀得懂', () {
      expect(
        decodeTexts(one({'color': '#12ab34'})).single.look.color,
        0x12AB34,
      );
    });

    test('對齊不認得', () {
      expectFormatError(one({'align': 'middle'}), ['第 1 句', 'align']);
    });

    test('位置超出 -1～2、不是數字', () {
      expectFormatError(one({'x': 2.5}), ['第 1 句', 'x']);
      expectFormatError(one({'x': -1.01}), ['第 1 句', 'x']);
      expectFormatError(one({'y': 3}), ['第 1 句', 'y']);
      expectFormatError(one({'y': '0.5'}), ['第 1 句', 'y']);
      // 邊界本身可以
      decodeTexts(one({'x': -1, 'y': 2}));
    });

    test('大小、框寬超出範圍', () {
      expectFormatError(one({'size': 0}), ['第 1 句', 'size']);
      expectFormatError(one({'size': 1000}), ['第 1 句', 'size']);
      expectFormatError(one({'width': 0}), ['第 1 句', 'width']);
      expectFormatError(one({'width': 1.5}), ['第 1 句', 'width']);
    });

    test('陰影欄位', () {
      expectFormatError(one({'shadow': 'yes'}), ['第 1 句', 'shadow']);
      expectFormatError(one({'shadowX': 99}), ['第 1 句', 'shadowX']);
      expectFormatError(one({'shadowY': -99}), ['第 1 句', 'shadowY']);
      expectFormatError(one({'shadowOpacity': 101}), [
        '第 1 句',
        'shadowOpacity',
      ]);
      expectFormatError(one({'shadowOpacity': -1}), ['第 1 句', 'shadowOpacity']);
    });

    test('字型不認得', () {
      expectFormatError(one({'font': 'Arial'}), ['第 1 句', 'font']);
    });
  });

  group('跟片段對不上：要有片段才看得出來的錯', () {
    test('沒有那一段', () {
      expectInvalid([minimal.copyWith(clip: 2)], ['第 1 句', 'clip', '第 3 段']);
    });

    test('開始不在那段的剪點範圍內', () {
      // 第 2 段剪點從第 60 格開始（6000）、到第 300 格（30000）
      expectInvalid([full.copyWith(from: 5900)], ['第 1 句', 'from']);
      expectInvalid([full.copyWith(from: 30000, to: 33000)], ['第 1 句', 'from']);
    });

    test('時間軸上不到 6 格', () {
      // 第 1 段 1 倍速：500 = 5 格
      expectInvalid([minimal.copyWith(to: 500)], ['第 1 句', '6 格']);
      validateTexts(clips, [minimal.copyWith(to: 600)]);
    });

    test('結尾超過片尾', () {
      // 片尾是第 760 格；第 1 段 1 倍速，到第 761 格 = 76100
      expectInvalid(
        [minimal.copyWith(from: 59000, to: 76100)],
        ['第 1 句', '片尾'],
      );
      validateTexts(clips, [minimal.copyWith(from: 59000, to: 76000)]);
    });

    test('同一條軌重疊', () {
      expectInvalid(
        [minimal, const TextItem(text: 'B', clip: 0, from: 10000, to: 28000)],
        ['第 2 句', '第 1 句', '重疊'],
      );
      // 不同軌可以
      validateTexts(clips, [
        minimal,
        const TextItem(text: 'B', clip: 0, from: 10000, to: 28000, track: 1),
      ]);
    });
  });
}
