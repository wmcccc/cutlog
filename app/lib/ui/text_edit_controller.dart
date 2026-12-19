/// 文字的選取、編輯、樣式草稿（`docs/archive/04-text.md` 小項 2）。
///
/// 拖動（拖文字、拖滑桿）的過程只改「草稿」，預覽照草稿畫。
/// - 沒開樣式面板：放開時 [TextEditController.commitLook] 存一步。
/// - 開著樣式面板（照 InShot）：所有改動（含用 ⌨ 改的字）都留在草稿，
///   按 ✓（[TextEditController.confirmPanel]）才合成一步存起來，
///   按 ✕（[TextEditController.cancelPanel]）全部還原。
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../logic/clip.dart';
import '../logic/sequence.dart';
import '../logic/text_item.dart';
import '../logic/timestamp.dart';
import 'import_controller.dart';
import 'sequence_controller.dart';
import 'template_controller.dart';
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
    this.stamp = false,
    this.panel = false,
    this.editing,
    this.draft,
    this.draftText,
    this.draftTemplate,
    this.error,
  });

  /// 選取的是第幾句（`TimelineState.texts` 的位置）；沒選是 null。
  final int? selected;

  /// 選取的那句現在的樣子（時間軸變了時用它找回同一句）。
  final TextItem? selectedItem;

  /// 選取的是時間戳（整條軌共用一組樣式；跟選取文字、選取片段三選一）。
  final bool stamp;

  /// 樣式面板開著。
  final bool panel;
  final TextEditing? editing;

  /// 拖動中、還沒放開的樣式；預覽照它畫。
  final TextLook? draft;

  /// 樣式面板開著時用 ⌨ 改的字，按 ✓ 才存。
  final String? draftText;

  /// 樣式面板開著時點了哪個模板（`(name: null)` 是「預設樣式」）；沒點是 null。
  /// 按 ✓ 才變成「目前模板」，按 ✕ 丟掉。
  final ({String? name})? draftTemplate;

  /// 上一個動作失敗的完整錯誤。
  final String? error;

  TextEditState copyWith({
    Object? selected = _keep,
    Object? selectedItem = _keep,
    bool? stamp,
    bool? panel,
    Object? editing = _keep,
    Object? draft = _keep,
    Object? draftText = _keep,
    Object? draftTemplate = _keep,
    Object? error = _keep,
  }) => TextEditState(
    selected: identical(selected, _keep) ? this.selected : selected as int?,
    selectedItem: identical(selectedItem, _keep)
        ? this.selectedItem
        : selectedItem as TextItem?,
    stamp: stamp ?? this.stamp,
    panel: panel ?? this.panel,
    editing: identical(editing, _keep) ? this.editing : editing as TextEditing?,
    draft: identical(draft, _keep) ? this.draft : draft as TextLook?,
    draftText: identical(draftText, _keep)
        ? this.draftText
        : draftText as String?,
    draftTemplate: identical(draftTemplate, _keep)
        ? this.draftTemplate
        : draftTemplate as ({String? name})?,
    error: identical(error, _keep) ? this.error : error as String?,
  );
}

final textEditControllerProvider =
    NotifierProvider<TextEditController, TextEditState>(TextEditController.new);

/// 正在樣式編輯（面板開著、有選取）：這時其他剪輯按鈕停用，要先按 ✓ 或 ✕。
final textStyleOpenProvider = Provider<bool>(
  (ref) => ref.watch(
    textEditControllerProvider.select(
      (s) => s.panel && (s.selected != null || s.stamp),
    ),
  ),
);

class TextEditController extends Notifier<TextEditState> {
  /// 自己正在改時間軸：這時不用靠時間軸變化去找回選取的那句。
  bool _own = false;

  @override
  TextEditState build() {
    ref.listen(timelineControllerProvider, (_, next) {
      if (!_own) _follow(next);
    });
    // 選了片段（或片段打不開）就取消選取文字和時間戳
    ref.listen(importControllerProvider, (_, next) {
      if (next is! ImportIdle && (state.selected != null || state.stamp)) {
        deselect();
      }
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
        // 樣式面板開著時改過的字還沒存，再打開要帶出改過的
        initial: state.panel
            ? state.draftText ?? _texts[index].text
            : _texts[index].text,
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
        final look = await ref
            .read(templateControllerProvider.notifier)
            .newTextLook();
        final data = await _timeline.addText(
          editing.frame,
          text: text,
          look: look,
        );
        _select(data.texts.length - 1, data.texts);
      });
      return;
    }
    final index = editing.index!;
    if (index >= _texts.length) return;
    if (state.panel) {
      // 樣式面板開著：字先記成草稿，按 ✓ 才跟樣式一起存
      state = state.copyWith(draftText: text);
      return;
    }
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
      stamp: false,
      draft: null,
      error: null,
    );
  }

  /// 選時間戳；同時取消選取文字和片段。時間戳關著、沒有片段時丟 [StateError]
  /// （畫面上那時不會有可以點的時間戳）。
  void selectStamp() {
    final t = ref.read(timelineControllerProvider);
    if (t.clips.isEmpty) throw StateError('沒有片段，沒有時間戳可以選');
    if (!t.timestamp.enabled) throw StateError('時間戳是關著的，不能選');
    ref.read(importControllerProvider.notifier).reset();
    state = state.copyWith(
      selected: null,
      selectedItem: null,
      stamp: true,
      draft: null,
      error: null,
    );
  }

  /// 點時間戳。樣式面板開著而選的還不是時間戳：前一個先照 ✓ 存起來，
  /// 再選時間戳（存不了就留在原處）。沒開面板時馬上選（同步）。
  Future<void> selectStampItem() async {
    if (!state.panel) {
      selectStamp();
      return;
    }
    if (state.stamp) return;
    await confirmPanel();
    if (!ref.mounted || state.panel) return;
    selectStamp();
  }

  /// 從時間戳軌點一段（這段在時間軸上是 [start, end) 格）：選時間戳；
  /// 紅線不在這段裡就跳到它的開頭（[line] 是目前紅線在哪一格）。
  Future<void> selectStampFromTrack(int start, int end, int line) async {
    selectStamp();
    if (line >= start && line < end) return;
    final sequence = ref.read(sequenceControllerProvider.notifier);
    await sequence.startScrub();
    sequence.scrubTo(start);
    await sequence.endScrub();
  }

  void deselect() => _clearSelection();

  void _clearSelection() => state = state.copyWith(
    selected: null,
    selectedItem: null,
    stamp: false,
    panel: false,
    draft: null,
    draftText: null,
    draftTemplate: null,
  );

  void _select(int index, List<TextItem> texts) {
    state = state.copyWith(
      selected: index,
      selectedItem: texts[index],
      stamp: false,
      draft: null,
    );
  }

  /// 時間軸被別的動作改了（復原、刪片段、時間軸變短…）：找回同一句，找不到就取消選取。
  /// 選的是時間戳：它被關掉、或沒有片段了就取消選取。
  void _follow(TimelineState timeline) {
    if (state.stamp) {
      if (!timeline.timestamp.enabled || timeline.clips.isEmpty) {
        _clearSelection();
      } else {
        state = state.copyWith(draft: null);
      }
      return;
    }
    final texts = timeline.texts;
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
    if (state.selected == null && !state.stamp) return;
    state = state.copyWith(panel: true);
  }

  /// ✕：這次打開樣式面板後的改動（樣式、改的字）全部丟掉，面板收起，還是選著。
  void cancelPanel() => state = state.copyWith(
    panel: false,
    draft: null,
    draftText: null,
    draftTemplate: null,
    error: null,
  );

  /// ✓：樣式和改的字合成一步存起來（改成空的＝刪掉這句），面板收起。
  /// 什麼都沒變就不存、不留復原紀錄。存檔失敗：顯示完整錯誤，面板和草稿留著，可以再按。
  Future<void> confirmPanel() async {
    if (!state.panel) return;
    if (state.stamp) return _confirmStamp();
    final index = state.selected;
    if (index == null || index >= _texts.length) {
      cancelPanel();
      return;
    }
    final item = _texts[index];
    final look = state.draft;
    final text = state.draftText;
    final lookChanged = look != null && look != item.look;
    final textChanged = text != null && text != item.text;
    if (!lookChanged && !textChanged) {
      await _rememberTemplate();
      if (ref.mounted) cancelPanel();
      return;
    }
    _own = true;
    try {
      if (text != null && text.trim().isEmpty) {
        await _timeline.removeText(index);
        if (!ref.mounted) return;
        _clearSelection();
      } else {
        final data = await _timeline.updateText(
          index,
          text: textChanged ? text : null,
          look: lookChanged ? look : null,
        );
        if (!ref.mounted) return;
        _select(index, data.texts);
        await _rememberTemplate();
        if (!ref.mounted) return;
        state = state.copyWith(
          panel: false,
          draftText: null,
          draftTemplate: null,
        );
      }
      state = state.copyWith(error: null);
    } catch (e, stack) {
      if (!ref.mounted) return;
      state = state.copyWith(
        error: e is ClipException || e is TextException
            ? '存樣式失敗：$e'
            : '存樣式失敗：$e\n$stack',
      );
    } finally {
      _own = false;
    }
  }

  /// 時間戳的 ✓：樣式存成一步（沒變就不存）。時間戳不會變成「目前模板」。
  Future<void> _confirmStamp() async {
    final settings = ref.read(timelineControllerProvider).timestamp;
    final look = state.draft;
    if (look == null || look == settings.look) {
      cancelPanel();
      return;
    }
    _own = true;
    try {
      await _timeline.setTimestamp(settings.copyWith(look: look));
      if (!ref.mounted) return;
      state = state.copyWith(
        panel: false,
        draft: null,
        draftText: null,
        draftTemplate: null,
        error: null,
      );
    } catch (e, stack) {
      if (!ref.mounted) return;
      state = state.copyWith(
        error: e is ClipException || e is TextException
            ? '存樣式失敗：$e'
            : '存樣式失敗：$e\n$stack',
      );
    } finally {
      _own = false;
    }
  }

  /// 現在預覽上用的樣式：還沒存的草稿，沒有草稿就是存起來的那組；沒選取是 null。
  /// 選的是文字就是那句的，選的是時間戳就是時間戳的。
  TextLook? get workingLook {
    if (state.draft != null) return state.draft;
    if (state.stamp) return ref.read(timelineControllerProvider).timestamp.look;
    final i = state.selected;
    final texts = _texts;
    return i == null || i >= texts.length ? null : texts[i].look;
  }

  /// ✓ 時把點過的模板記成「目前模板」。記不下來（存檔失敗）不擋文字的 ✓，
  /// 錯誤顯示在模板分頁。
  Future<void> _rememberTemplate() async {
    final chosen = state.draftTemplate;
    if (chosen == null) return;
    await ref.read(templateControllerProvider.notifier).use(chosen.name);
  }

  /// 點模板（[name] 是 null＝「預設樣式」）：預覽換成那組樣式，按 ✓ 才存。
  /// 位置也一起套用；文字內容、時間、軌道不變。
  void previewTemplate(String? name, TextLook look) {
    previewLook(look);
    state = state.copyWith(draftTemplate: (name: name));
  }

  /// 點空白處：樣式面板開著先照 ✓ 存起來，再取消選取；存不了就什麼都不收。
  Future<void> tapBlank() async {
    if (state.panel) {
      await confirmPanel();
      if (!ref.mounted || state.panel) return;
    }
    if (ref.mounted) deselect();
  }

  /// 點第 [index] 句。樣式面板開著而點的是別句：前一句先照 ✓ 存起來，
  /// 再選新的那句（存不了就留在原處）。沒開面板時馬上選（同步）。
  Future<void> selectItem(int index) async {
    if (!state.panel) {
      select(index);
      return;
    }
    if (index == state.selected) return;
    RangeError.checkValidIndex(index, _texts);
    final target = _texts[index];
    await confirmPanel();
    if (!ref.mounted || state.panel) return; // 存失敗：面板還開著
    final found = _texts.indexOf(target);
    if (found >= 0) select(found);
  }

  // ───────── 樣式（草稿，放開才存）─────────

  /// 刪掉匯入的字型時：[changeTimeline] 把時間軸裡用 [id] 的換成思源黑體。
  /// 時間軸一變，[_follow] 會丟掉編輯中還沒按 ✓ 的草稿；這裡先記下，換完放回去，
  /// 草稿用到 [id] 的也換成思源黑體（不然按 ✓ 會存回已刪的字型，改的東西也不會白白不見）。
  Future<void> keepDraftWhileReplacingFont(
    String id,
    Future<void> Function() changeTimeline,
  ) async {
    final draft = state.draft;
    await changeTimeline();
    if (draft == null || (state.selected == null && !state.stamp)) return;
    state = state.copyWith(
      draft: draft.font == id ? draft.copyWith(font: defaultTextFont) : draft,
    );
  }

  /// 拖動中：預覽照 [look] 畫。超出範圍的值停在邊界。沒選取時丟 [StateError]。
  void previewLook(TextLook look) {
    if (state.selected == null && !state.stamp) {
      throw StateError('沒有選取文字或時間戳，不能改樣式');
    }
    state = state.copyWith(draft: clampLook(look));
  }

  /// 取消這一次拖動。樣式面板開著時草稿是整段編輯的累積，不丟（✕ 才丟）。
  void cancelLook() {
    if (state.panel) return;
    state = state.copyWith(draft: null);
  }

  /// 放開：把草稿存成一步。跟原本一樣就什麼都不存。
  /// 樣式面板開著時不存，草稿留著等 ✓（[confirmPanel]）。
  Future<void> commitLook() async {
    if (state.panel) return;
    final draft = state.draft;
    if (state.stamp) {
      state = state.copyWith(draft: null);
      final settings = ref.read(timelineControllerProvider).timestamp;
      if (draft == null || draft == settings.look) return;
      await _run('改樣式失敗', () async {
        await _timeline.setTimestamp(settings.copyWith(look: draft));
      });
      return;
    }
    final index = state.selected;
    state = state.copyWith(draft: null);
    if (index == null || draft == null || index >= _texts.length) return;
    if (draft == _texts[index].look) return;
    await _run('改樣式失敗', () async {
      final data = await _timeline.updateText(index, look: draft);
      _select(index, data.texts);
    });
  }

  /// 按「回到畫面中間」：位置回到（0.5, 0.5）；時間戳是「回到預設位置」。
  Future<void> centerSelected() async {
    if (state.stamp) {
      final look = ref
          .read(timelineControllerProvider)
          .timestamp
          .look
          .copyWith(x: defaultTimestampLook.x, y: defaultTimestampLook.y);
      state = state.copyWith(draft: look);
      await commitLook();
      return;
    }
    final index = state.selected;
    if (index == null || index >= _texts.length) return;
    final look = _texts[index].look.copyWith(x: 0.5, y: 0.5);
    state = state.copyWith(draft: look);
    await commitLook();
  }

  /// 編輯列的「時間戳」鈕：開著就關、關著就開（一步復原）。關掉時取消選取。
  Future<void> toggleTimestamp() async {
    final settings = ref.read(timelineControllerProvider).timestamp;
    await _run('改時間戳失敗', () async {
      await _timeline.setTimestamp(
        settings.copyWith(enabled: !settings.enabled),
      );
      if (settings.enabled) _clearSelection();
    });
  }

  /// 刪掉選取的文字；選的是時間戳就是關掉它（樣式留著，再打開還是原樣）。
  Future<void> deleteSelected() async {
    if (state.stamp) {
      final settings = ref.read(timelineControllerProvider).timestamp;
      await _run('關掉時間戳失敗', () async {
        await _timeline.setTimestamp(settings.copyWith(enabled: false));
        _clearSelection();
      });
      return;
    }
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
