// 文字模板：存檔格式、操作（`docs/archive/04-text.md` 小項 4）。
import 'dart:convert';

import 'package:app/logic/text_item.dart';
import 'package:app/logic/text_template.dart';
import 'package:app/logic/timeline_json.dart';
import 'package:flutter_test/flutter_test.dart';

/// 每個樣式欄位都不是預設值。
const full = TextLook(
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
);

const bottomWhite = TextLook(y: 0.9, size: 40);
const bottomYellow = TextLook(y: 0.9, size: 40, color: 0xFFD400);

void expectSameLook(TextLook a, TextLook b) {
  expect(
    [
      a.x,
      a.y,
      a.align,
      a.color,
      a.shadow,
      a.shadowX,
      a.shadowY,
      a.shadowOpacity,
      a.size,
      a.font,
      a.width,
    ],
    [
      b.x,
      b.y,
      b.align,
      b.color,
      b.shadow,
      b.shadowX,
      b.shadowY,
      b.shadowOpacity,
      b.size,
      b.font,
      b.width,
    ],
  );
}

Matcher formatError(String part) => throwsA(
  isA<TimelineFormatException>().having(
    (e) => e.message,
    'message',
    contains(part),
  ),
);

void main() {
  group('存檔格式', () {
    test('空的：寫出再讀回還是空的', () {
      final back = decodeTemplates(encodeTemplates(const TemplateData()));
      expect(back.templates, isEmpty);
      expect(back.current, isNull);
    });

    test('每個樣式欄位寫出再讀回一樣，目前模板也在', () {
      final data = const TemplateData().add(full).add(const TextLook());
      final back = decodeTemplates(encodeTemplates(data.setCurrent('模板1')));
      expect(back.templates.map((t) => t.name), ['模板1', '模板2']);
      expectSameLook(back.templates[0].look, full);
      expectSameLook(back.templates[1].look, const TextLook());
      expect(back.current, '模板1');
    });

    test('小數不被四捨五入', () {
      const look = TextLook(x: 0.30000000000000004, width: 0.1 + 0.2);
      final back = decodeTemplates(
        encodeTemplates(const TemplateData().add(look)),
      );
      expect(back.templates.single.look.x, 0.30000000000000004);
      expect(back.templates.single.look.width, 0.1 + 0.2);
    });

    test('跟預設一樣的欄位不寫進檔案', () {
      final json = jsonDecode(
        encodeTemplates(const TemplateData().add(const TextLook())),
      );
      expect(json, {
        'templates': [
          {'name': '模板1'},
        ],
        'current': null,
      });
    });

    test('檔案裡的名字不一定是「模板N」，讀得進來', () {
      final back = decodeTemplates(
        '{"templates":[{"name":"我的 😀 樣式"}],"current":"我的 😀 樣式"}',
      );
      expect(back.templates.single.name, '我的 😀 樣式');
      expect(back.current, '我的 😀 樣式');
    });
  });

  group('壞資料：一項一項報錯', () {
    void bad(String json, String part) =>
        expect(() => decodeTemplates(json), formatError(part));

    test('不是 JSON', () => bad('{[', '模板不是正確的 JSON'));
    test('外層不是物件', () => bad('[]', '模板存檔應該是物件'));
    test('templates 不是陣列', () => bad('{"templates":{}}', 'templates 應該是陣列'));
    test('少了 templates', () => bad('{"current":null}', '少了 templates'));
    test('某格不是物件', () => bad('{"templates":[1]}', '第 1 個模板不是物件'));
    test(
      '不認得的欄位',
      () => bad(
        '{"templates":[{"name":"a"},{"name":"b","bold":true}]}',
        '第 2 個模板有不認識的欄位：bold',
      ),
    );
    test('外層有不認得的欄位', () => bad('{"templates":[],"x":1}', '模板存檔有不認識的欄位：x'));
    test(
      '同一格欄位寫兩次',
      () => bad(
        '{"templates":[{"name":"a","size":9,"size":10}]}',
        '第 1 個模板的 size 重複出現',
      ),
    );
    test('沒有 name', () => bad('{"templates":[{}]}', '第 1 個模板少了 name'));
    test(
      'name 不是字串',
      () => bad('{"templates":[{"name":3}]}', '第 1 個模板的 name 應該是文字'),
    );
    test(
      'name 是空白',
      () => bad('{"templates":[{"name":"  "}]}', '第 1 個模板的 name 是空的'),
    );
    test(
      '兩個同名',
      () => bad(
        '{"templates":[{"name":"a"},{"name":"a"}]}',
        '第 2 個模板和第 1 個模板同名：a',
      ),
    );
    test(
      '去掉前後空白後同名',
      () => bad(
        '{"templates":[{"name":"a"},{"name":" a"}]}',
        '第 2 個模板和第 1 個模板同名',
      ),
    );
    test(
      'current 指到不存在的模板',
      () => bad(
        '{"templates":[{"name":"a"}],"current":"b"}',
        'current 指到不存在的模板：b',
      ),
    );
    test(
      'current 不是字串',
      () => bad('{"templates":[],"current":3}', 'current 應該是文字或 null'),
    );
    test(
      '樣式壞值：顏色格式',
      () => bad(
        '{"templates":[{"name":"a","color":"red"}]}',
        '第 1 個模板的 color 應該是 #RRGGBB',
      ),
    );
    test(
      '樣式壞值：大小 301',
      () => bad(
        '{"templates":[{"name":"a"},{"name":"b","size":301}]}',
        '第 2 個模板的 size 要在 8～300 之間',
      ),
    );
    test(
      '樣式壞值：位置 2.1',
      () => bad(
        '{"templates":[{"name":"a","x":2.1}]}',
        '第 1 個模板的 x 要在 -1.0～2.0 之間',
      ),
    );
    test('樣式壞值：對齊、字型不認得', () {
      bad('{"templates":[{"name":"a","align":"top"}]}', '第 1 個模板的 align 不認識');
      bad('{"templates":[{"name":"a","font":"x"}]}', '第 1 個模板的 font 不認識');
    });
  });

  group('操作', () {
    test('存成模板：11 個樣式欄位全部複製', () {
      final data = const TemplateData().add(full);
      expectSameLook(data.templates.single.look, full);
    });

    test('自動取名：模板1、模板2、模板3，新的放最後', () {
      final data = const TemplateData()
          .add(full)
          .add(bottomWhite)
          .add(bottomYellow);
      expect(data.templates.map((t) => t.name), ['模板1', '模板2', '模板3']);
    });

    test('刪掉中間的不補號：新的號碼＝最大號碼＋1', () {
      var data = const TemplateData()
          .add(full)
          .add(bottomWhite)
          .add(bottomYellow);
      data = data.delete('模板2');
      expect(data.add(full).templates.map((t) => t.name), [
        '模板1',
        '模板3',
        '模板4',
      ]);
    });

    test('刪掉最大的：號碼可以再用（最大號碼＋1）', () {
      var data = const TemplateData().add(full).add(bottomWhite);
      data = data.delete('模板2');
      expect(data.add(full).templates.last.name, '模板2');
    });

    test('檔案裡有手改的名字：只看「模板數字」的格式算號碼', () {
      final data = decodeTemplates(
        '{"templates":[{"name":"我的"},{"name":"模板7"},{"name":"模板x"}]}',
      );
      expect(data.add(full).templates.last.name, '模板8');
    });

    test('名字撞到手改的名字也不會重複', () {
      // 「模板1」已存在（不管排在哪）：新的一定跳過它
      final data = decodeTemplates('{"templates":[{"name":"模板1"}]}');
      expect(data.add(full).templates.map((t) => t.name), ['模板1', '模板2']);
    });

    test('用樣式更新：只換樣式，名字和順序不變', () {
      final data = const TemplateData()
          .add(bottomWhite)
          .add(full)
          .update('模板1', bottomYellow);
      expect(data.templates.map((t) => t.name), ['模板1', '模板2']);
      expectSameLook(data.templates[0].look, bottomYellow);
      expectSameLook(data.templates[1].look, full);
    });

    test('更新或刪除不存在的模板：丟 TemplateException', () {
      const data = TemplateData();
      expect(() => data.update('模板9', full), throwsA(isA<TemplateException>()));
      expect(() => data.delete('模板9'), throwsA(isA<TemplateException>()));
      expect(() => data.setCurrent('模板9'), throwsA(isA<TemplateException>()));
    });

    test('目前模板：設定、改回預設（null）', () {
      var data = const TemplateData().add(bottomWhite);
      expect(data.currentLook, isNull);
      data = data.setCurrent('模板1');
      expectSameLook(data.currentLook!, bottomWhite);
      data = data.setCurrent(null);
      expect(data.current, isNull);
      expect(data.currentLook, isNull);
    });

    test('刪掉目前模板：回到預設樣式；刪別的不影響', () {
      var data = const TemplateData()
          .add(full)
          .add(bottomWhite)
          .setCurrent('模板2');
      expect(data.delete('模板1').current, '模板2');
      expect(data.delete('模板2').current, isNull);
    });

    test('product.md 的 10 句例子：改模板不影響已套用的文字', () {
      var data = const TemplateData().add(bottomWhite).setCurrent('模板1');
      // 新加 10 句：每句拿到的是模板當時的樣式（TextLook 是不可變的）
      final applied = [for (var i = 0; i < 10; i++) data.currentLook!];
      data = data.update('模板1', bottomYellow);
      for (final look in applied) {
        expect(look.color, 0xFFFFFF);
      }
      expect(data.currentLook!.color, 0xFFD400);
    });

    test('操作不改到原本的資料', () {
      final a = const TemplateData().add(full);
      a.add(bottomWhite);
      a.delete('模板1');
      a.update('模板1', bottomYellow);
      expect(a.templates.map((t) => t.name), ['模板1']);
      expectSameLook(a.templates.single.look, full);
    });
  });
}
