/// 匯入的字型：開 app 載入、匯入、刪除（`docs/archive/04-text.md` 小項 6）。
///
/// 字型檔留在手機原處（用長期讀取權限，不複製）。清單存在資料庫第 7 列，
/// 跟時間軸、模板分開，改清單不影響它們。任何一步失敗，[FontState.error]
/// 都是完整錯誤，清單維持原樣。
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../logic/text_font.dart';
import '../logic/text_item.dart';
import '../logic/timeline_json.dart';
import '../media/text_fonts.dart';
import 'import_controller.dart';
import 'template_controller.dart';
import 'text_edit_controller.dart';
import 'timeline_controller.dart';

const Object _keep = Object();

class FontState {
  const FontState({
    this.fonts = const [],
    this.problems = const {},
    this.loaded = false,
    this.broken = false,
    this.busy = false,
    this.error,
    this.notice,
  });

  /// 匯入的字型（照匯入順序）。
  final List<ImportedFont> fonts;

  /// 字型 id → 不能用的完整原因（原檔讀不到、內容壞了、跟匯入時不一樣）。
  final Map<String, String> problems;

  /// 開 app 的載入做完了（成功或失敗都算）。
  final bool loaded;

  /// 清單存檔讀不懂：清單是空的，要先清空才能匯入新的。
  final bool broken;

  /// 正在匯入或刪除。
  final bool busy;

  /// 最近一次失敗的完整錯誤。
  final String? error;

  /// 不是錯誤、但要讓使用者知道的事（例：已經有了）。
  final String? notice;

  FontState copyWith({
    List<ImportedFont>? fonts,
    Map<String, String>? problems,
    bool? loaded,
    bool? broken,
    bool? busy,
    Object? error = _keep,
    Object? notice = _keep,
  }) => FontState(
    fonts: fonts ?? this.fonts,
    problems: problems ?? this.problems,
    loaded: loaded ?? this.loaded,
    broken: broken ?? this.broken,
    busy: busy ?? this.busy,
    error: identical(error, _keep) ? this.error : error as String?,
    notice: identical(notice, _keep) ? this.notice : notice as String?,
  );
}

final fontControllerProvider = NotifierProvider<FontController, FontState>(
  FontController.new,
);

class FontController extends Notifier<FontState> {
  Future<void>? _loading;

  @override
  FontState build() => const FontState();

  /// 開 app 時讀清單、把每個字型讀進來載好（叫很多次只做一次）。
  /// 一個字型不能用只標那一個，不影響其他。畫文字和匯出前要先等它做完。
  Future<void> ensureLoaded() => _loading ??= _load();

  Future<void> _load() async {
    final List<ImportedFont> list;
    try {
      list = await ref.read(fontStoreProvider).load();
    } on TimelineFormatException catch (e) {
      _set(loaded: true, broken: true, error: '匯入字型的清單存檔讀不懂：$e');
      return;
    } catch (e, stack) {
      _set(loaded: true, error: '讀匯入字型的清單失敗：$e\n$stack');
      return;
    }
    final problems = <String, String>{};
    await Future.wait([
      for (final font in list)
        _loadOne(font).then((problem) {
          if (problem != null) problems[font.id] = problem;
        }),
    ]);
    _set(fonts: list, problems: problems, loaded: true);
  }

  /// 讀檔、檢查、載入一個字型；不能用就回傳完整原因。
  Future<String?> _loadOne(ImportedFont font) async {
    loadedFonts.forget(font.id);
    try {
      final bytes = await ref.read(contentVideosProvider).readBytes(font.uri);
      checkFontBytes(bytes);
      if (fontIdOf(bytes) != font.id) {
        return '「${font.name}」的檔案內容跟匯入時不一樣（可能被改過，或換成別的字型），'
            '不能用：\n${font.uri}';
      }
      await loadedFonts.load(font.id, bytes);
      return null;
    } on FontFormatException catch (e) {
      return '「${font.name}」現在的檔案不能用：$e\n${font.uri}';
    } catch (e, stack) {
      return '「${font.name}」的原檔讀不到（被刪掉或搬走了？）：$e\n${font.uri}\n$stack';
    }
  }

  /// 這個字型能不能畫；能是 null，不能就是完整原因（匯出前問，不能默默換成思源黑體）。
  String? problemFor(String font) {
    if (font == defaultTextFont) return null;
    if (!state.loaded) return '匯入字型的清單還沒讀完';
    if (state.broken) return state.error ?? '匯入字型的清單讀不懂';
    if (state.error != null && state.fonts.isEmpty) return state.error;
    if (!state.fonts.any((f) => f.id == font)) {
      return '匯入字型的清單裡沒有 $font（字型已刪除，或存檔被改過）';
    }
    return state.problems[font];
  }

  /// 畫面上要不要標紅「!」：讀完清單之後，字型不能用才標（還沒讀完不標，免得一開 app 就閃一下）。
  String? markFor(String font) => state.loaded ? problemFor(font) : null;

  /// 開檔案挑選畫面，選一個字型檔匯入。
  /// 結果在 [FontState]：成功是清單多一筆；失敗是 [FontState.error]；
  /// 已經有了是 [FontState.notice]；按取消什麼都不變。
  Future<void> importFont() async {
    if (state.busy) return;
    // 先標忙再等載入：連按兩下不能開兩個選檔畫面
    _set(busy: true, error: null, notice: null);
    try {
      await ensureLoaded();
      if (state.broken) {
        _set(error: state.error);
        return;
      }
      await _import();
    } finally {
      _set(busy: false);
    }
  }

  Future<void> _import() async {
    final content = ref.read(contentVideosProvider);
    final String? uri;
    try {
      uri = await content.pickFont();
    } catch (e, stack) {
      _set(error: '開不了檔案挑選畫面：$e\n$stack');
      return;
    }
    if (uri == null) return;

    // 同一個檔案位置已經在清單上：不動權限（放掉會讓正在用的字型讀不到）
    final same = state.fonts.where((f) => f.uri == uri);
    if (same.isNotEmpty) {
      _set(notice: '已經有了：${same.first.name}');
      return;
    }
    try {
      await content.take(uri);
    } catch (e, stack) {
      _set(error: '拿不到這個字型檔的長期讀取權限（重開 app 就讀不到了），沒有匯入：\n$uri\n$e\n$stack');
      return;
    }

    var keepPermission = false;
    String? loadedId;
    try {
      final name = _nameOf(await content.displayName(uri));
      final bytes = await content.readBytes(uri);
      checkFontBytes(bytes);
      final id = fontIdOf(bytes);
      final dup = state.fonts.where((f) => f.id == id);
      if (dup.isNotEmpty) {
        _set(notice: '已經有了：${dup.first.name}');
        return;
      }
      await loadedFonts.load(id, bytes);
      loadedId = id;
      final font = ImportedFont(
        id: id,
        name: name,
        uri: uri,
        size: bytes.length,
      );
      final saved = await ref
          .read(fontStoreProvider)
          .change((list) => [...list, font]);
      keepPermission = true;
      _set(fonts: saved);
    } on FontFormatException catch (e) {
      _set(error: '這個檔案不能當字型用，沒有匯入：$e\n$uri');
    } catch (e, stack) {
      _set(error: '匯入字型失敗，沒有匯入：$e\n$uri\n$stack');
    } finally {
      if (!keepPermission) {
        if (loadedId != null) loadedFonts.forget(loadedId);
        try {
          await content.release(uri);
        } catch (e, stack) {
          // 已經在報別的錯：兩個都要看得到
          final before = state.error;
          _set(
            error:
                '${before == null ? '' : '$before\n\n'}'
                '放不掉剛拿的讀取權限：$e\n$stack',
          );
        }
      }
    }
  }

  /// 檔名去掉副檔名（最後一個點之後）；系統沒給名字用「字型」。
  static String _nameOf(String? file) {
    if (file == null || file.trim().isEmpty) return '字型';
    final dot = file.lastIndexOf('.');
    final base = dot > 0 ? file.substring(0, dot) : file;
    return base.trim().isEmpty ? '字型' : base.trim();
  }

  /// 刪除前的確認視窗用：這個字型有多少地方在用。
  FontUsage usageOf(String id) => fontUsage(
    ref.read(timelineControllerProvider).data,
    ref.read(templateControllerProvider).data,
    id,
  );

  /// 刪掉一個匯入的字型（手機裡的原檔不動，只放掉讀取權限）。
  /// 用到它的文字、模板、時間戳換成思源黑體，復原紀錄裡也換掉。
  /// 順序：時間軸 → 模板 → 清單 → 放權限；中途失敗時字型還在清單上、可以再刪一次
  /// （已換掉的部分只是變成思源黑體，不會指到不存在的字型）。成功回傳 true。
  Future<bool> delete(String id) async {
    await ensureLoaded();
    final font = state.fonts.where((f) => f.id == id).firstOrNull;
    if (font == null) {
      _set(error: '清單裡沒有這個字型：$id');
      return false;
    }
    _set(busy: true, error: null, notice: null);
    try {
      await ref
          .read(textEditControllerProvider.notifier)
          .keepDraftWhileReplacingFont(
            id,
            () => ref.read(timelineControllerProvider.notifier).replaceFont(id),
          );
      await ref.read(templateControllerProvider.notifier).replaceFont(id);
      final saved = await ref
          .read(fontStoreProvider)
          .change(
            (list) => [
              for (final f in list)
                if (f.id != id) f,
            ],
          );
      loadedFonts.forget(id);
      _set(fonts: saved, problems: {...state.problems}..remove(id));
    } catch (e, stack) {
      _set(busy: false, error: '刪除字型「${font.name}」失敗，字型還在清單上：$e\n$stack');
      return false;
    }
    try {
      await ref.read(contentVideosProvider).release(font.uri);
    } catch (e, stack) {
      _set(error: '字型「${font.name}」已經刪掉了，但放不掉它的讀取權限：$e\n$stack');
    }
    _set(busy: false);
    return true;
  }

  /// 清空字型清單（連壞掉的存檔一起刪掉）。字型檔的讀取權限不會自己放掉
  /// （開 app 時看不到清單，一個都不放，見 `TimelineController`）。
  Future<void> clear() async {
    try {
      await ref.read(fontStoreProvider).clear();
      for (final f in state.fonts) {
        loadedFonts.forget(f.id);
      }
      _set(
        fonts: const [],
        problems: const {},
        broken: false,
        loaded: true,
        error: null,
      );
    } catch (e, stack) {
      _set(error: '清空字型清單失敗：$e\n$stack');
    }
  }

  void _set({
    List<ImportedFont>? fonts,
    Map<String, String>? problems,
    bool? loaded,
    bool? broken,
    bool? busy,
    Object? error = _keep,
    Object? notice = _keep,
  }) {
    if (!ref.mounted) return;
    state = state.copyWith(
      fonts: fonts,
      problems: problems,
      loaded: loaded,
      broken: broken,
      busy: busy,
      error: error,
      notice: notice,
    );
  }
}
