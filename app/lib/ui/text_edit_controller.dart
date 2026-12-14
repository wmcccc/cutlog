/// 文字的選取、編輯、樣式草稿、常用色（`specs/04-text.md` 小項 2）。
///
/// 拖動（拖文字、拖滑桿）的過程只改「草稿」，預覽照草稿畫；放開才
/// [TextEditController.commitLook] 存一步，所以一次拖動只有一個復原步驟。
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../logic/clip.dart';
import '../logic/sequence.dart';
import '../logic/text_item.dart';
import 'import_controller.dart';
import 'sequence_controller.dart';
import 'timeline_controller.dart';

/// 正在打字。
class TextEditing {
  const TextEditing({
    required this.isNew,
    required this.frame,
    this.index,
    this.initial = '',
  });

  /// true：新加的一句，按完成才真的加進時間軸。
  final bool isNew;

  /// 新加的那句從這一格開始。
  final int frame;

  /// 改既有的文字時，是第幾句。
  final int? index;
  final String initial;
}

const Object _keep = Object();

class TextEditState {
  const TextEditState({
    this.selected,
    this.selectedItem,
    this.panel = false,
    this.editing,
    this.draft,
    this.favorites = const [],
    this.favoriteError,
    this.error,
  });

  /// 選取的是第幾句（`TimelineState.texts` 的位置）；沒選是 null。
  final int? selected;

  /// 選取的那句現在的樣子（時間軸變了時用它找回同一句）。
  final TextItem? selectedItem;

  /// 樣式面板開著。
  final bool panel;
  final TextEditing? editing;

  /// 拖動中、還沒放開的樣式；預覽照它畫。
  final TextLook? draft;
  final List<int> favorites;
  final String? favoriteError;

  /// 上一個動作失敗的完整錯誤。
  final String? error;

  TextEditState copyWith({
    Object? selected = _keep,
    Object? selectedItem = _keep,
    bool? panel,
    Object? editing = _keep,
    Object? draft = _keep,
    List<int>? favorites,
    Object? favoriteError = _keep,
    Object? error = _keep,
  }) => TextEditState(
    selected: identical(selected, _keep) ? this.selected : selected as int?,
    selectedItem: identical(selectedItem, _keep)
        ? this.selectedItem
        : selectedItem as TextItem?,
    panel: panel ?? this.panel,
    editing: identical(editing, _keep) ? this.editing : editing as TextEditing?,
    draft: identical(draft, _keep) ? this.draft : draft as TextLook?,
    favorites: favorites ?? this.favorites,
    favoriteError: identical(favoriteError, _keep)
        ? this.favoriteError
        : favoriteError as String?,
    error: identical(error, _keep) ? this.error : error as String?,
  );
}

final textEditControllerProvider =
    NotifierProvider<TextEditController, TextEditState>(TextEditController.new);

class TextEditController extends Notifier<TextEditState> {
  /// 自己正在改時間軸：這時不用靠時間軸變化去找回選取的那句。
  bool _own = false;

  @override
  TextEditState build() {
    ref.listen(timelineControllerProvider, (_, next) {
      if (!_own) _follow(next.texts);
    });
    // 選了片段（或片段打不開）就取消選取文字
    ref.listen(importControllerProvider, (_, next) {
      if (next is! ImportIdle && state.selected != null) deselect();
    });
    scheduleMicrotask(() {
      if (ref.mounted) unawaited(loadFavorites());
    });
    return const TextEditState();
  }

  TimelineController get _timeline =>
      ref.read(timelineControllerProvider.notifier);

  List<TextItem> get _texts => ref.read(timelineControllerProvider).texts;

  // ───────── 新增、編輯 ─────────

  /// 按「文字」鈕：停掉播放、進打字；按完成（[finish]）才真的加進時間軸。
  Future<void> add(int frame) async {
    state = state.copyWith(error: null);
    final clips = ref.read(timelineControllerProvider).clips;
    if (clips.isEmpty) {
      state = state.copyWith(error: '沒有片段，不能加文字');
      return;
    }
    if (Sequence(clips).totalFrames - frame < minTextFrames) {
      state = state.copyWith(error: '離片尾不到 0.1 秒，不能加文字');
      return;
    }
    await ref.read(sequenceControllerProvider.notifier).pause();
    state = state.copyWith(editing: TextEditing(isNew: true, frame: frame));
  }

  /// 選取的那句，進打字（點兩下或按「編輯」）；沒選取時什麼都不做。
  void startEdit() {
    final index = state.selected;
    if (index == null || index >= _texts.length) return;
    unawaited(ref.read(sequenceControllerProvider.notifier).pause());
    state = state.copyWith(
      error: null,
      editing: TextEditing(
        isNew: false,
        frame: 0,
        index: index,
        initial: _texts[index].text,
      ),
    );
  }

  void cancelEdit() => state = state.copyWith(editing: null);

  /// 打字完成。新的一句：空的（只有空白、換行也算）就當作沒加，不留復原紀錄；
  /// 改既有的：空的等於刪掉這句；字沒變不留紀錄。
  Future<void> finish(String text) async {
    final editing = state.editing;
    if (editing == null) return;
    state = state.copyWith(editing: null);
    final blank = text.trim().isEmpty;
    if (editing.isNew) {
      if (blank) return;
      await _run('加文字失敗', () async {
        final data = await _timeline.addText(editing.frame, text: text);
        _select(data.texts.length - 1, data.texts);
      });
      return;
    }
    final index = editing.index!;
    if (index >= _texts.length) return;
    if (blank) {
      await _run('刪除文字失敗', () async {
        await _timeline.removeText(index);
        _clearSelection();
      });
    } else if (text != _texts[index].text) {
      await _run('改文字失敗', () async {
        final data = await _timeline.updateText(index, text: text);
        _select(index, data.texts);
      });
    }
  }

  // ───────── 選取 ─────────

  /// 選第 [index] 句；同時取消選取片段。沒有那一句時丟 [RangeError]。
  void select(int index) {
    final texts = _texts;
    RangeError.checkValidIndex(index, texts);
    ref.read(importControllerProvider.notifier).reset();
    state = state.copyWith(
      selected: index,
      selectedItem: texts[index],
      draft: null,
      error: null,
    );
  }

  void deselect() => _clearSelection();

  void _clearSelection() => state = state.copyWith(
    selected: null,
    selectedItem: null,
    panel: false,
    draft: null,
  );

  void _select(int index, List<TextItem> texts) {
    state = state.copyWith(
      selected: index,
      selectedItem: texts[index],
      draft: null,
    );
  }

  /// 時間軸被別的動作改了（復原、刪片段、時間軸變短…）：找回同一句，找不到就取消選取。
  void _follow(List<TextItem> texts) {
    final item = state.selectedItem;
    if (state.selected == null || item == null) return;
    var found = texts.indexOf(item);
    if (found < 0) {
      // 內容變了（樣式、長度被切）但還是同一句：同一段、同一個開頭、同一條軌
      found = texts.indexWhere(
        (t) =>
            t.clip == item.clip && t.from == item.from && t.track == item.track,
      );
    }
    if (found < 0) {
      _clearSelection();
    } else {
      state = state.copyWith(
        selected: found,
        selectedItem: texts[found],
        draft: null,
      );
    }
  }

  void openPanel() {
    if (state.selected == null) return;
    state = state.copyWith(panel: true);
  }

  void closePanel() => state = state.copyWith(panel: false);

  // ───────── 樣式（草稿，放開才存）─────────

  /// 拖動中：預覽照 [look] 畫。超出範圍的值停在邊界。沒選取時丟 [StateError]。
  void previewLook(TextLook look) {
    if (state.selected == null) throw StateError('沒有選取文字，不能改樣式');
    state = state.copyWith(draft: clampLook(look));
  }

  void cancelLook() => state = state.copyWith(draft: null);

  /// 放開：把草稿存成一步。跟原本一樣就什麼都不存。
  Future<void> commitLook() async {
    final index = state.selected;
    final draft = state.draft;
    state = state.copyWith(draft: null);
    if (index == null || draft == null || index >= _texts.length) return;
    if (draft == _texts[index].look) return;
    await _run('改樣式失敗', () async {
      final data = await _timeline.updateText(index, look: draft);
      _select(index, data.texts);
    });
  }

  /// 按「回到畫面中間」：位置回到（0.5, 0.5）。
  Future<void> centerSelected() async {
    final index = state.selected;
    if (index == null || index >= _texts.length) return;
    final look = _texts[index].look.copyWith(x: 0.5, y: 0.5);
    state = state.copyWith(draft: look);
    await commitLook();
  }

  Future<void> deleteSelected() async {
    final index = state.selected;
    if (index == null || index >= _texts.length) return;
    await _run('刪除文字失敗', () async {
      await _timeline.removeText(index);
      _clearSelection();
    });
  }

  // ───────── 時間軸上拖文字條 ─────────

  /// 第 [index] 句整句搬到從 [frame] 開始（放開手才呼叫）。
  Future<void> moveText(int index, int frame) => _run('搬動文字失敗', () async {
    final data = await _timeline.moveText(index, frame);
    _select(index, data.texts);
  });

  /// 拖第 [index] 句的左邊（[fromStart]）或右邊到 [frame]（放開手才呼叫）。
  Future<void> resizeText(
    int index, {
    required bool fromStart,
    required int frame,
  }) => _run('改文字長短失敗', () async {
    final data = await _timeline.resizeText(
      index,
      fromStart: fromStart,
      frame: frame,
    );
    _select(index, data.texts);
  });

  /// 從文字軌點第 [index] 句：選取它；紅線不在它的時間裡就跳到它的開頭
  /// （[line] 是目前紅線在哪一格）。
  Future<void> selectFromTrack(int index, int line) async {
    select(index);
    final span = ref
        .read(timelineControllerProvider)
        .data
        .spanOf(_texts[index]);
    if (line >= span.start && line < span.end) return;
    final sequence = ref.read(sequenceControllerProvider.notifier);
    await sequence.startScrub();
    sequence.scrubTo(span.start);
    await sequence.endScrub();
  }

  // ───────── 常用色（不屬於時間軸）─────────

  Future<void> loadFavorites() async {
    try {
      final list = await ref.read(timelineStoreProvider).loadFavorites();
      if (!ref.mounted) return;
      state = state.copyWith(favorites: list, favoriteError: null);
    } catch (e, stack) {
      if (!ref.mounted) return;
      state = state.copyWith(favoriteError: '讀常用色失敗：$e\n$stack');
    }
  }

  Future<void> addFavorite(int color) => _favorites(
    '收藏常用色失敗',
    () => ref.read(timelineStoreProvider).addFavorite(color),
  );

  Future<void> removeFavorite(int color) => _favorites(
    '刪除常用色失敗',
    () => ref.read(timelineStoreProvider).removeFavorite(color),
  );

  Future<void> _favorites(String what, Future<List<int>> Function() act) async {
    try {
      final list = await act();
      if (!ref.mounted) return;
      state = state.copyWith(favorites: list, favoriteError: null);
    } catch (e, stack) {
      if (!ref.mounted) return;
      state = state.copyWith(favoriteError: '$what：$e\n$stack');
    }
  }

  // ───────── 共用 ─────────

  Future<void> _run(String what, Future<void> Function() action) async {
    _own = true;
    try {
      await action();
      if (ref.mounted) state = state.copyWith(error: null);
    } catch (e, stack) {
      if (!ref.mounted) return;
      state = state.copyWith(
        error: e is ClipException || e is TextException
            ? '$what：$e'
            : '$what：$e\n$stack',
        draft: null,
      );
    } finally {
      _own = false;
    }
  }
}
