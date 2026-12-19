/// 文字模板：一組樣式加一個自動取的名字，所有專案共用（`specs/product.md`「文字」）。
///
/// 模板跟時間軸分開存（見 `lib/data/template_store.dart`），改模板不影響已經套用的文字：
/// [TextLook] 是不可變的，套用就是複製一份。
library;

import 'dart:convert';

import 'text_item.dart';
import 'text_look_json.dart';
import 'timeline_json.dart';

/// 模板操作不合理（沒有那個模板）。
class TemplateException implements Exception {
  const TemplateException(this.message);

  final String message;

  @override
  String toString() => message;
}

class TextTemplate {
  const TextTemplate(this.name, this.look);

  final String name;
  final TextLook look;
}

final _numbered = RegExp(r'^模板(\d+)$');

/// 全部模板和「目前模板」（新加文字用的那個；null 是預設樣式）。
/// 所有操作都回傳新的，不改原本的。
class TemplateData {
  const TemplateData({this.templates = const [], this.current});

  final List<TextTemplate> templates;
  final String? current;

  /// 目前模板的樣式；沒有目前模板時是 null（用預設樣式）。
  TextLook? get currentLook {
    for (final t in templates) {
      if (t.name == current) return t.look;
    }
    return null;
  }

  bool _has(String name) => templates.any((t) => t.name == name);

  void _check(String name) {
    if (!_has(name)) throw TemplateException('沒有「$name」這個模板');
  }

  /// 存成新模板，放在最後；名字是「模板」加（現有最大號碼＋1）。
  TemplateData add(TextLook look) {
    var max = 0;
    for (final t in templates) {
      final n = int.tryParse(_numbered.firstMatch(t.name)?.group(1) ?? '');
      if (n != null && n > max) max = n;
    }
    return TemplateData(
      templates: [...templates, TextTemplate('模板${max + 1}', look)],
      current: current,
    );
  }

  /// 用 [look] 取代 [name] 的樣式。
  TemplateData update(String name, TextLook look) {
    _check(name);
    return TemplateData(
      templates: [
        for (final t in templates)
          if (t.name == name) TextTemplate(name, look) else t,
      ],
      current: current,
    );
  }

  /// 刪掉 [name]；它是目前模板就回到預設樣式。
  TemplateData delete(String name) {
    _check(name);
    return TemplateData(
      templates: [
        for (final t in templates)
          if (t.name != name) t,
      ],
      current: current == name ? null : current,
    );
  }

  /// 設定目前模板；null 是預設樣式。
  TemplateData setCurrent(String? name) {
    if (name != null) _check(name);
    return TemplateData(templates: templates, current: name);
  }
}

const _fields = {'name', ...lookFields};

/// 模板存檔：`{"templates":[{name, 樣式欄位…}], "current": 名字或 null}`。
String encodeTemplates(TemplateData data) => jsonEncode({
  'templates': [
    for (final t in data.templates) {'name': t.name, ...encodeLook(t.look)},
  ],
  'current': data.current,
});

/// 讀回模板；任何地方讀不懂就丟 [TimelineFormatException]。
TemplateData decodeTemplates(String json) {
  final Object? data;
  try {
    data = jsonDecode(json, reviver: duplicateFieldChecker(unit: '個模板'));
  } on FormatException catch (e) {
    throw TimelineFormatException('模板不是正確的 JSON：$e');
  }
  if (data is! Map<String, Object?>) {
    throw TimelineFormatException('模板存檔應該是物件，讀到的是：$data');
  }
  final unknown = data.keys.where((k) => k != 'templates' && k != 'current');
  if (unknown.isNotEmpty) {
    throw TimelineFormatException('模板存檔有不認識的欄位：${unknown.join('、')}');
  }
  final list = data['templates'];
  if (!data.containsKey('templates')) {
    throw const TimelineFormatException('模板存檔少了 templates');
  }
  if (list is! List<Object?>) {
    throw TimelineFormatException('templates 應該是陣列，讀到的是：$list');
  }
  final templates = <TextTemplate>[];
  for (var i = 0; i < list.length; i++) {
    final t = _decode(list[i], i + 1);
    final same = templates.indexWhere((o) => o.name == t.name);
    if (same >= 0) {
      throw TimelineFormatException(
        '第 ${i + 1} 個模板和第 ${same + 1} 個模板同名：${t.name}',
      );
    }
    templates.add(t);
  }
  final current = data['current'];
  if (current != null && current is! String) {
    throw TimelineFormatException('current 應該是文字或 null，讀到的是：$current');
  }
  if (current != null && !templates.any((t) => t.name == current)) {
    throw TimelineFormatException('current 指到不存在的模板：$current');
  }
  return TemplateData(templates: templates, current: current as String?);
}

TextTemplate _decode(Object? data, int n) {
  if (data is! Map<String, Object?>) {
    throw TimelineFormatException('第 $n 個模板不是物件：$data');
  }
  final unknown = data.keys.where((k) => !_fields.contains(k));
  if (unknown.isNotEmpty) {
    throw TimelineFormatException('第 $n 個模板有不認識的欄位：${unknown.join('、')}');
  }
  final f = JsonFields(data, '第 $n 個模板', TimelineFormatException.new);
  if (!f.has('name')) f.error('第 $n 個模板少了 name');
  final name = data['name'];
  if (name is! String) {
    f.error('第 $n 個模板的 name 應該是文字，讀到的是：$name');
  }
  if (name.trim().isEmpty) f.error('第 $n 個模板的 name 是空的');
  return TextTemplate(name.trim(), f.look());
}
