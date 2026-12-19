/// 文字模板的狀態（`docs/archive/04-text.md` 小項 4）。
///
/// 模板不屬於時間軸：這裡的改動不進復原紀錄，也不管文字的 ✓／✕。
/// 存檔失敗時清單維持原樣，[TemplateState.error] 是完整錯誤。
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../logic/text_font.dart';
import '../logic/text_item.dart';
import '../logic/text_template.dart';
import '../logic/timeline_json.dart';
import 'import_controller.dart';

const Object _keep = Object();

class TemplateState {
  const TemplateState({
    this.data = const TemplateData(),
    this.loaded = false,
    this.broken = false,
    this.error,
  });

  final TemplateData data;

  /// 讀過了（成功或失敗都算）。
  final bool loaded;

  /// 存檔讀不懂：清單是空的，要先清空模板才能存新的。
  final bool broken;

  /// 最近一次讀或存失敗的完整錯誤。
  final String? error;

  TemplateState copyWith({
    TemplateData? data,
    bool? loaded,
    bool? broken,
    Object? error = _keep,
  }) => TemplateState(
    data: data ?? this.data,
    loaded: loaded ?? this.loaded,
    broken: broken ?? this.broken,
    error: identical(error, _keep) ? this.error : error as String?,
  );
}

final templateControllerProvider =
    NotifierProvider<TemplateController, TemplateState>(TemplateController.new);

class TemplateController extends Notifier<TemplateState> {
  Future<void>? _loading;

  @override
  TemplateState build() => const TemplateState();

  /// 讀一次存檔（叫很多次只讀一次）。讀不到不丟錯，錯誤放在 [TemplateState.error]。
  Future<void> ensureLoaded() => _loading ??= _load();

  Future<void> _load() async {
    try {
      final data = await ref.read(templateStoreProvider).load();
      if (ref.mounted) state = TemplateState(data: data, loaded: true);
    } on TimelineFormatException catch (e) {
      if (ref.mounted) {
        state = TemplateState(loaded: true, broken: true, error: '模板的存檔讀不懂：$e');
      }
    } catch (e, stack) {
      if (ref.mounted) {
        state = TemplateState(loaded: true, error: '讀模板失敗：$e\n$stack');
      }
    }
  }

  /// 新加文字用的樣式：目前模板的樣式；沒有、或模板讀不到時用預設樣式。
  Future<TextLook> newTextLook() async {
    await ensureLoaded();
    return state.data.currentLook ?? const TextLook();
  }

  /// 把 [look] 存成新模板，回傳新模板的名字；失敗回傳 null（錯誤在 state）。
  Future<String?> save(TextLook look) async {
    String? name;
    final ok = await _change('存模板失敗', (d) {
      final next = d.add(look);
      name = next.templates.last.name;
      return next;
    });
    return ok ? name : null;
  }

  Future<bool> update(String name, TextLook look) =>
      _change('更新模板失敗', (d) => d.update(name, look));

  Future<bool> delete(String name) => _change('刪除模板失敗', (d) => d.delete(name));

  /// 刪掉匯入的字型時：模板裡用它的換成思源黑體。
  /// 模板存檔讀不懂時略過（它本來就一個都讀不出來，只能先清空）；
  /// 其他讀寫失敗丟錯，由呼叫的人顯示。
  Future<void> replaceFont(String id) async {
    await ensureLoaded();
    if (state.broken) return;
    final data = await ref
        .read(templateStoreProvider)
        .change((d) => replaceFontInTemplates(d, id));
    if (ref.mounted) state = state.copyWith(data: data, error: null);
  }

  /// 設定目前模板（null＝預設樣式）。
  Future<bool> use(String? name) =>
      _change('記住目前模板失敗', (d) => d.setCurrent(name));

  /// 清空模板（連壞掉的存檔一起刪掉）。
  Future<void> clear() async {
    try {
      await ref.read(templateStoreProvider).clear();
      if (ref.mounted) state = const TemplateState(loaded: true);
    } catch (e, stack) {
      if (ref.mounted) state = state.copyWith(error: '清空模板失敗：$e\n$stack');
    }
  }

  Future<bool> _change(
    String what,
    TemplateData Function(TemplateData) edit,
  ) async {
    await ensureLoaded();
    try {
      final data = await ref.read(templateStoreProvider).change(edit);
      if (ref.mounted) state = state.copyWith(data: data, error: null);
      return true;
    } catch (e, stack) {
      if (ref.mounted) {
        state = state.copyWith(
          error: e is TemplateException || e is TimelineFormatException
              ? '$what：$e'
              : '$what：$e\n$stack',
        );
      }
      return false;
    }
  }
}
