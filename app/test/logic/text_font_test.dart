// 匯入字型：雜湊、清單存檔、font 欄位、刪除時替換（`docs/archive/04-text.md` 小項 6）。
import 'dart:convert';

import 'package:app/logic/clip.dart';
import 'package:app/logic/stable_hash.dart';
import 'package:app/logic/text_font.dart';
import 'package:app/logic/text_item.dart';
import 'package:app/logic/text_json.dart';
import 'package:app/logic/text_template.dart';
import 'package:app/logic/timeline_data.dart';
import 'package:app/logic/timeline_json.dart';
import 'package:app/logic/timestamp.dart';
import 'package:flutter_test/flutter_test.dart';

const fontA = 'u_0123abcd';
const fontB = 'u_ffff0000ffff';

ImportedFont imported(String id, {String name = '字型', int size = 1000}) =>
    ImportedFont(id: id, name: name, uri: 'content://fonts/$id', size: size);

void main() {
  group('雜湊', () {
    test('同內容同 id，改一個位元組就不同', () {
      final a = fontIdOf([1, 2, 3, 4]);
      expect(fontIdOf([1, 2, 3, 4]), a);
      expect(fontIdOf([1, 2, 3, 5]), isNot(a));
      expect(a, startsWith('u_'));
      expect(isFontId(a), isTrue);
    });
    test('位元組版本跟文字版本算出一樣的值（不能改算法，不然舊存檔對不上）', () {
      expect(stableHashBytes(utf8.encode('abc')), stableHash('abc'));
      // 固定值：FNV-1a 64 位元（取低 63 位元）
      expect(stableHash('abc'), '671fa2190541574b');
    });
  });

  group('font 欄位的寫法', () {
    test('收 notoSansTC 和 u_ 加小寫 16 進位', () {
      expect(isFontId(fontA), isTrue);
      expect(isFontId('u_0'), isTrue);
    });
    test('拒絕 u_（後面沒東西）、非 16 進位、大寫、其他名字', () {
      for (final bad in [
        'u_',
        'u_XYZ',
        'u_ABCDEF',
        'U_abc',
        'arial',
        '',
        'u_ab cd',
      ]) {
        expect(isFontId(bad), isFalse, reason: bad);
      }
    });
    test('文字存檔：u_ 字型讀得回來', () {
      final item = TextItem(
        text: '嗨',
        clip: 0,
        from: 0,
        to: 600,
        look: const TextLook(font: fontA),
      );
      final back = decodeTexts(encodeTexts([item]));
      expect(back.single.look.font, fontA);
    });
    test('文字存檔：不認得的字型名報錯並寫出是哪句', () {
      const json = '[{"text":"嗨","clip":0,"from":0,"to":600,"font":"arial"}]';
      expect(
        () => decodeTexts(json),
        throwsA(
          isA<TimelineFormatException>().having(
            (e) => e.message,
            'message',
            allOf(contains('第 1 句'), contains('font'), contains('arial')),
          ),
        ),
      );
    });
    test('模板存檔：u_ 字型讀得回來；壞寫法報錯', () {
      final data = TemplateData(
        templates: [const TextTemplate('模板1', TextLook(font: fontA))],
      );
      expect(
        decodeTemplates(encodeTemplates(data)).templates.single.look.font,
        fontA,
      );
      expect(
        () => decodeTemplates(
          '{"templates":[{"name":"a","font":"u_ZZ"}],"current":null}',
        ),
        throwsA(isA<TimelineFormatException>()),
      );
    });
    test('時間戳存檔：u_ 字型讀得回來；壞寫法報錯', () {
      final s = TimestampSettings(
        look: defaultTimestampLook.copyWith(font: fontA),
      );
      expect(decodeTimestamp(encodeTimestamp(s)).look.font, fontA);
      expect(
        () => decodeTimestamp('{"font":"u_"}'),
        throwsA(isA<TimelineFormatException>()),
      );
    });
    test('舊存檔（只有 notoSansTC、沒寫 font）照樣讀得進來', () {
      expect(
        decodeTexts('[{"text":"嗨","clip":0,"from":0,"to":600}]')
            .single
            .look
            .font,
        'notoSansTC',
      );
    });
  });

  group('字型清單存檔', () {
    test('寫出再讀回一樣', () {
      final list = [imported(fontA, name: '手寫'), imported(fontB, size: 5)];
      expect(decodeFonts(encodeFonts(list)), list);
    });
    test('空清單', () => expect(decodeFonts(encodeFonts([])), isEmpty));

    void bad(String json, String reason) {
      expect(
        () => decodeFonts(json),
        throwsA(
          isA<TimelineFormatException>().having(
            (e) => e.message,
            'message',
            contains(reason),
          ),
        ),
        reason: json,
      );
    }

    test('壞資料逐項報錯', () {
      bad('not json', '不是正確的 JSON');
      bad('{}', '應該是陣列');
      bad('[1]', '第 1 個字型不是物件');
      bad('[{"id":"$fontA","name":"a","uri":"u"}]', 'size');
      bad('[{"id":"$fontA","name":"a","size":1}]', 'uri');
      bad('[{"id":"$fontA","uri":"u","size":1}]', 'name');
      bad('[{"id":"x","name":"a","uri":"u","size":1}]', 'id');
      bad('[{"id":"$fontA","name":"","uri":"u","size":1}]', 'name');
      bad('[{"id":"$fontA","name":"a","uri":"","size":1}]', 'uri');
      bad('[{"id":"$fontA","name":"a","uri":"u","size":-1}]', 'size');
      bad('[{"id":"$fontA","name":"a","uri":"u","size":"1"}]', 'size');
      bad('[{"id":"$fontA","name":1,"uri":"u","size":1}]', 'name');
      bad('[{"id":"$fontA","name":"a","uri":"u","size":1,"zzz":1}]', 'zzz');
      bad(
        '[{"id":"$fontA","name":"a","uri":"u","size":1},'
            '{"id":"$fontA","name":"b","uri":"v","size":2}]',
        '重複',
      );
    });
  });

  group('同名加 (2)', () {
    test('同名的後面依序加 (2)、(3)，不同名的不動', () {
      final names = displayNames([
        imported('u_1', name: '手寫'),
        imported('u_2', name: '楷書'),
        imported('u_3', name: '手寫'),
        imported('u_4', name: '手寫'),
      ]);
      expect(names, ['手寫', '楷書', '手寫 (2)', '手寫 (3)']);
    });
  });

  group('刪除字型時替換成思源黑體', () {
    TimelineData timeline() {
      var d = TimelineData(clips: [Clip(file: 'a.mp4', start: 0, end: 1200)]);
      d = d.addText(
        0,
        text: '甲',
        look: const TextLook(font: fontA, color: 0x123456),
      );
      d = d.addText(
        100,
        text: '乙',
        look: const TextLook(font: fontB),
      );
      d = d.addText(200, text: '丙');
      return d.withTimestamp(
        TimestampSettings(look: defaultTimestampLook.copyWith(font: fontA)),
      );
    }

    test('文字和時間戳換掉，別的字型和其他欄位不動', () {
      final d = replaceFontInTimeline(timeline(), fontA);
      expect(d.texts.map((t) => t.look.font), [
        'notoSansTC',
        fontB,
        'notoSansTC',
      ]);
      expect(d.texts.first.look.color, 0x123456);
      expect(d.texts.first.text, '甲');
      expect(d.timestamp.look.font, 'notoSansTC');
      expect(d.timestamp.look.size, defaultTimestampLook.size);
    });
    test('沒用到就原封不動（同一份）', () {
      final d = timeline();
      expect(identical(replaceFontInTimeline(d, 'u_9999'), d), isTrue);
    });
    test('模板和目前模板換掉', () {
      final t = TemplateData(
        templates: [
          const TextTemplate('模板1', TextLook(font: fontA, size: 99)),
          const TextTemplate('模板2', TextLook(font: fontB)),
        ],
        current: '模板1',
      );
      final r = replaceFontInTemplates(t, fontA);
      expect(r.templates[0].look.font, 'notoSansTC');
      expect(r.templates[0].look.size, 99);
      expect(r.templates[1].look.font, fontB);
      expect(r.current, '模板1');
      expect(r.currentLook!.font, 'notoSansTC');
    });
    test('算用量：幾句、幾個模板、時間戳有沒有用', () {
      final t = TemplateData(
        templates: [
          const TextTemplate('模板1', TextLook(font: fontA)),
          const TextTemplate('模板2', TextLook(font: fontA)),
          const TextTemplate('模板3', TextLook(font: fontB)),
        ],
      );
      final u = fontUsage(timeline(), t, fontA);
      expect(u.texts, 1);
      expect(u.templates, 2);
      expect(u.timestamp, isTrue);
      final none = fontUsage(timeline(), t, 'u_9999');
      expect((none.texts, none.templates, none.timestamp), (0, 0, false));
      expect(none.isUnused, isTrue);
      expect(u.isUnused, isFalse);
    });
  });
}
