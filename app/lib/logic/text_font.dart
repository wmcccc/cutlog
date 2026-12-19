/// 匯入的字型：檔案檢查、清單、刪除時的替換（`docs/archive/04-text.md` 小項 6）。
///
/// Flutter 的 `FontLoader` 對壞檔完全不報錯（手機實測：純文字檔被默默忽略，
/// 截斷的 ttf 還被收進去，見 `docs/verified.md`），所以匯入前要自己檢查。
library;

import 'dart:convert';
import 'dart:typed_data';

import 'stable_hash.dart';
import 'text_item.dart';
import 'text_look_json.dart';
import 'text_template.dart';
import 'timeline_data.dart';
import 'timeline_json.dart';

/// 檔案不是可用的字型。[message] 寫出原因。
class FontFormatException implements Exception {
  const FontFormatException(this.message);

  final String message;

  @override
  String toString() => message;
}

int _u32(ByteData d, int at) => d.getUint32(at);
int _u16(ByteData d, int at) => d.getUint16(at);

String _tag(Uint8List b, int at) => String.fromCharCodes(b.sublist(at, at + 4));

/// 檢查 [bytes] 是不是完整的字型檔（ttf、otf、ttc、woff）；不是就丟 [FontFormatException]。
/// 只看檔頭和表格範圍，不解讀字型內容；ttc 只檢查第 0 個字型（只用它）。
void checkFontBytes(Uint8List bytes) {
  if (bytes.isEmpty) throw const FontFormatException('檔案是空的，不是字型');
  if (bytes.length < 12) {
    throw FontFormatException('檔案太短（${bytes.length} 位元組），不是字型');
  }
  final data = ByteData.sublistView(bytes);
  final magic = _tag(bytes, 0);
  switch (magic) {
    case 'wOF2':
      throw const FontFormatException('不支援 .woff2，請改用 .ttf、.otf、.ttc 或 .woff');
    case 'wOFF':
      _checkWoff(bytes, data);
    case 'ttcf':
      _checkTtc(bytes, data);
    default:
      if (_u32(data, 0) == 0x00010000 || magic == 'true' || magic == 'OTTO') {
        _checkSfnt(bytes, data, 0);
      } else {
        final hex = bytes
            .take(4)
            .map((b) => b.toRadixString(16).padLeft(2, '0'))
            .join(' ');
        throw FontFormatException('不是字型檔（檔頭 $hex 不認得）');
      }
  }
}

void _checkSfnt(Uint8List bytes, ByteData data, int base) {
  if (base + 12 > bytes.length) {
    throw const FontFormatException('字型的位置超出檔案範圍，檔案不完整');
  }
  final count = _u16(data, base + 4);
  if (count == 0) throw const FontFormatException('字型沒有任何表格');
  final directoryEnd = base + 12 + 16 * count;
  if (directoryEnd > bytes.length) {
    throw FontFormatException(
      '表格目錄不完整（要 $directoryEnd 位元組，檔案只有 ${bytes.length}）',
    );
  }
  for (var i = 0; i < count; i++) {
    final at = base + 12 + 16 * i;
    final offset = _u32(data, at + 8);
    final length = _u32(data, at + 12);
    if (offset + length > bytes.length) {
      throw FontFormatException(
        '表格「${_tag(bytes, at)}」超出檔案範圍'
        '（到 ${offset + length}，檔案只有 ${bytes.length}），檔案不完整',
      );
    }
  }
}

void _checkTtc(Uint8List bytes, ByteData data) {
  if (bytes.length < 16) {
    throw FontFormatException('檔案太短（${bytes.length} 位元組），不是完整的 ttc');
  }
  if (_u32(data, 8) == 0) throw const FontFormatException('ttc 沒有任何字型');
  final first = _u32(data, 12);
  if (first + 12 > bytes.length) {
    throw FontFormatException('ttc 第 0 個字型的位置 $first 超出檔案範圍，檔案不完整');
  }
  _checkSfnt(bytes, data, first);
}

void _checkWoff(Uint8List bytes, ByteData data) {
  if (bytes.length < 44) {
    throw FontFormatException('檔案太短（${bytes.length} 位元組），不是完整的 woff');
  }
  final declared = _u32(data, 8);
  if (declared != bytes.length) {
    throw FontFormatException('檔案不完整：檔頭記的長度是 $declared，實際是 ${bytes.length}');
  }
  final count = _u16(data, 12);
  if (count == 0) throw const FontFormatException('字型沒有任何表格');
  final directoryEnd = 44 + 20 * count;
  if (directoryEnd > bytes.length) {
    throw FontFormatException(
      '表格目錄不完整（要 $directoryEnd 位元組，檔案只有 ${bytes.length}）',
    );
  }
  for (var i = 0; i < count; i++) {
    final at = 44 + 20 * i;
    final offset = _u32(data, at + 4);
    final length = _u32(data, at + 8);
    if (offset + length > bytes.length) {
      throw FontFormatException('表格「${_tag(bytes, at)}」超出檔案範圍，檔案不完整');
    }
  }
}

/// 檔案內容的 id：`u_` 加內容的雜湊。內容一樣就是同一個字型，不管檔名。
String fontIdOf(List<int> bytes) => 'u_${stableHashBytes(bytes)}';

/// 匯入的一個字型。檔案留在手機原處（[uri]，有長期讀取權限），不複製。
class ImportedFont {
  const ImportedFont({
    required this.id,
    required this.name,
    required this.uri,
    required this.size,
  });

  final String id;

  /// 檔名去掉副檔名。
  final String name;
  final String uri;

  /// 匯入當時的檔案大小（位元組）。
  final int size;

  @override
  bool operator ==(Object other) =>
      other is ImportedFont &&
      id == other.id &&
      name == other.name &&
      uri == other.uri &&
      size == other.size;

  @override
  int get hashCode => Object.hash(id, name, uri, size);
}

/// 字型清單存檔：`[{id, name, uri, size}]`。
String encodeFonts(List<ImportedFont> fonts) => jsonEncode([
  for (final f in fonts)
    {'id': f.id, 'name': f.name, 'uri': f.uri, 'size': f.size},
]);

const _fontFields = {'id', 'name', 'uri', 'size'};

/// 讀回字型清單；任何地方讀不懂就丟 [TimelineFormatException]。
List<ImportedFont> decodeFonts(String json) {
  final Object? data;
  try {
    data = jsonDecode(json, reviver: duplicateFieldChecker(unit: '個字型'));
  } on FormatException catch (e) {
    throw TimelineFormatException('字型清單不是正確的 JSON：$e');
  }
  if (data is! List<Object?>) {
    throw TimelineFormatException('字型清單應該是陣列，讀到的是：$data');
  }
  final fonts = <ImportedFont>[];
  for (var i = 0; i < data.length; i++) {
    final font = _decodeFont(data[i], i + 1);
    final same = fonts.indexWhere((o) => o.id == font.id);
    if (same >= 0) {
      throw TimelineFormatException(
        '第 ${i + 1} 個字型和第 ${same + 1} 個字型的 id 重複：${font.id}',
      );
    }
    fonts.add(font);
  }
  return fonts;
}

ImportedFont _decodeFont(Object? data, int n) {
  if (data is! Map<String, Object?>) {
    throw TimelineFormatException('第 $n 個字型不是物件：$data');
  }
  final unknown = data.keys.where((k) => !_fontFields.contains(k));
  if (unknown.isNotEmpty) {
    throw TimelineFormatException('第 $n 個字型有不認識的欄位：${unknown.join('、')}');
  }
  final f = JsonFields(data, '第 $n 個字型', TimelineFormatException.new);
  String text(String key) {
    if (!f.has(key)) f.error('第 $n 個字型少了 $key');
    final v = data[key];
    if (v is! String) f.error('第 $n 個字型的 $key 應該是文字，讀到的是：$v');
    if (v.trim().isEmpty) f.error('第 $n 個字型的 $key 是空的');
    return v;
  }

  final id = text('id');
  if (!isImportedFontId(id)) {
    f.error('第 $n 個字型的 id 應該是 u_ 加小寫 16 進位，讀到的是：$id');
  }
  return ImportedFont(
    id: id,
    name: text('name').trim(),
    uri: text('uri'),
    size: f.integer('size', low: 0),
  );
}

/// 清單上顯示的名字：同名的從第二個起加「 (2)」「 (3)」。
List<String> displayNames(List<ImportedFont> fonts) {
  final seen = <String, int>{};
  return [
    for (final f in fonts)
      () {
        final n = (seen[f.name] ?? 0) + 1;
        seen[f.name] = n;
        return n == 1 ? f.name : '${f.name} ($n)';
      }(),
  ];
}

TextLook _swap(TextLook look, String id) =>
    look.font == id ? look.copyWith(font: defaultTextFont) : look;

/// 把時間軸裡用 [id] 的文字和時間戳換成思源黑體；沒用到就回傳同一份。
TimelineData replaceFontInTimeline(TimelineData data, String id) {
  final used =
      data.texts.any((t) => t.look.font == id) ||
      data.timestamp.look.font == id;
  if (!used) return data;
  return TimelineData(
    clips: data.clips,
    texts: [for (final t in data.texts) t.copyWith(look: _swap(t.look, id))],
    timestamp: data.timestamp.copyWith(look: _swap(data.timestamp.look, id)),
  );
}

/// 把模板裡用 [id] 的換成思源黑體（目前模板是名字，不用動）。
TemplateData replaceFontInTemplates(TemplateData data, String id) =>
    TemplateData(
      templates: [
        for (final t in data.templates) TextTemplate(t.name, _swap(t.look, id)),
      ],
      current: data.current,
    );

/// 一個字型在哪些地方有人用（刪除前的確認視窗要寫）。
class FontUsage {
  const FontUsage({
    required this.texts,
    required this.templates,
    required this.timestamp,
  });

  final int texts;
  final int templates;
  final bool timestamp;

  bool get isUnused => texts == 0 && templates == 0 && !timestamp;
}

FontUsage fontUsage(TimelineData data, TemplateData templates, String id) =>
    FontUsage(
      texts: data.texts.where((t) => t.look.font == id).length,
      templates: templates.templates.where((t) => t.look.font == id).length,
      timestamp: data.timestamp.look.font == id,
    );
