/// 文字樣式編輯（版面和操作照 InShot）：蓋住時間軸，預覽還看得到。
///
/// 所有改動（顏色、陰影、大小、對齊、拖把手、用 ⌨ 改的字）都只改草稿，預覽馬上變；
/// 按 ✓ 才合成一步存起來，按 ✕ 全部還原（[TextEditController.confirmPanel]／
/// [TextEditController.cancelPanel]）。
library;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../logic/text_color.dart';
import '../logic/text_font.dart';
import '../logic/text_item.dart';
import '../logic/timestamp.dart';
import '../media/text_fonts.dart';
import 'font_controller.dart';
import 'font_problem_mark.dart';
import 'template_controller.dart';
import 'text_edit_controller.dart';
import 'timeline_controller.dart';

/// 固定色塊（0xRRGGBB），照 InShot 依色系排：灰階、紅、橘黃、綠、藍、紫。
const List<int> _swatches = [
  0xFFFFFF, 0xCCCCCC, 0x999999, 0x666666, 0x000000, // 灰階
  0xFFCDD2, 0xFF8A80, 0xFF5252, 0xFF1744, 0xB71C1C, // 紅
  0xFFE0B2, 0xFFCC80, 0xFF9800, 0xFFD400, 0xFFF176, // 橘黃
  0xC8E6C9, 0x69F0AE, 0x34C759, 0x00A152, 0x1B5E20, // 綠
  0xB3E5FC, 0x4FC3F7, 0x0A84FF, 0x1565C0, 0x0D2B6B, // 藍
  0xE1BEE7, 0xBA68C8, 0x8E24AA, 0x5E35B1, 0x311B92, // 紫
];

enum _Tab { color, layout, font, template }

enum _Sub { text, shadow }

String _hex(int color) => colorHex(color).substring(1);

const Color _panelColor = Color(0xFF262626);

class TextStylePanel extends ConsumerStatefulWidget {
  const TextStylePanel({super.key});

  @override
  ConsumerState<TextStylePanel> createState() => _TextStylePanelState();
}

class _TextStylePanelState extends ConsumerState<TextStylePanel> {
  _Tab _tab = _Tab.color;
  _Sub _sub = _Sub.text;

  /// 調色盤頁開著；進去那一刻的顏色（按調色盤的 ✕ 回到它）。
  bool _palette = false;
  int _paletteStart = 0;

  @override
  void initState() {
    super.initState();
    // 讀模板存檔（讀過就不再讀）；放到畫面建好之後，免得在建構中改 provider
    Future.microtask(() {
      ref.read(templateControllerProvider.notifier).ensureLoaded();
      ref.read(fontControllerProvider.notifier).ensureLoaded();
    });
  }

  // 拖調色盤時另外記著：灰色、黑色換算回來會丟掉色相，用這份保住
  ({double h, double s, double v})? _hsv;

  @override
  Widget build(BuildContext context) {
    final edit = ref.watch(textEditControllerProvider);
    final texts = ref.watch(timelineControllerProvider.select((s) => s.texts));
    final stampLook = ref.watch(
      timelineControllerProvider.select((s) => s.timestamp.look),
    );
    final index = edit.selected;
    // 選的是時間戳：用時間戳的樣式，沒有「改字」
    if (!edit.stamp && (index == null || index >= texts.length)) {
      return const SizedBox.shrink();
    }
    final look = edit.draft ?? (edit.stamp ? stampLook : texts[index!].look);
    final controller = ref.read(textEditControllerProvider.notifier);
    // 每次從「最新的草稿」算：同一個畫面格內連著拉兩條滑桿，第二條不能拿舊的覆蓋第一條
    void preview(TextLook Function(TextLook) change) {
      final base = controller.workingLook;
      if (base == null) return;
      controller.previewLook(change(base));
    }

    final Widget page = _palette
        ? _paletteView(look, preview)
        : switch (_tab) {
            _Tab.color => _colorPage(look, preview),
            _Tab.layout => _layoutPage(look, preview),
            _Tab.font => _fontPage(look, preview),
            _Tab.template => _templatePage(look),
          };

    return Material(
      key: const ValueKey('text-style-panel'),
      color: _panelColor,
      child: SizedBox(
        height: 300,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!_palette) _toolbar(controller, stamp: edit.stamp),
            if (edit.error case final e?)
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 64),
                child: SingleChildScrollView(
                  child: SelectableText(
                    e,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              ),
            Expanded(child: page),
          ],
        ),
      ),
    );
  }

  // ───────── 工具列 ─────────

  Widget _toolbar(TextEditController controller, {required bool stamp}) {
    Widget icon(
      String key,
      IconData data,
      VoidCallback onPressed, {
      bool selected = false,
      String? tooltip,
    }) => IconButton(
      key: ValueKey(key),
      tooltip: tooltip,
      isSelected: selected,
      color: Colors.white,
      style: IconButton.styleFrom(
        backgroundColor: selected ? Colors.white24 : null,
      ),
      icon: Icon(data),
      onPressed: onPressed,
    );
    return SizedBox(
      height: 56,
      child: Row(
        children: [
          icon(
            'style-cancel',
            Icons.close,
            controller.cancelPanel,
            tooltip: '取消（全部還原）',
          ),
          const Spacer(),
          if (!stamp)
            icon(
              'style-keyboard',
              Icons.keyboard,
              controller.startEdit,
              tooltip: '改字',
            ),
          icon(
            'style-tab-color',
            Icons.palette,
            () => setState(() => _tab = _Tab.color),
            selected: _tab == _Tab.color,
            tooltip: '顏色',
          ),
          icon(
            'style-tab-layout',
            Icons.format_align_left,
            () => setState(() => _tab = _Tab.layout),
            selected: _tab == _Tab.layout,
            tooltip: '排版',
          ),
          icon(
            'style-tab-font',
            Icons.text_fields,
            () => setState(() => _tab = _Tab.font),
            selected: _tab == _Tab.font,
            tooltip: '字型',
          ),
          icon(
            'style-tab-template',
            Icons.bookmarks,
            () => setState(() => _tab = _Tab.template),
            selected: _tab == _Tab.template,
            tooltip: '模板',
          ),
          const Spacer(),
          icon(
            'style-confirm',
            Icons.check,
            controller.confirmPanel,
            tooltip: '完成',
          ),
        ],
      ),
    );
  }

  // ───────── 字型頁 ─────────

  Widget _fontPage(
    TextLook look,
    void Function(TextLook Function(TextLook)) preview,
  ) {
    final fonts = ref.watch(fontControllerProvider);
    final controller = ref.read(fontControllerProvider.notifier);
    final error = Theme.of(context).colorScheme.error;
    final names = displayNames(fonts.fonts);

    Widget row({
      required String id,
      required String name,
      Widget? trailing,
      String? problem,
    }) {
      final selected = look.font == id;
      return GestureDetector(
        key: ValueKey('font-$id'),
        behavior: HitTestBehavior.opaque,
        // 不能用的字型不能選（點紅色 ! 看原因）；但還是要接住這一下，
        // 不然點擊會穿到下面的預覽，被當成「點空白處」把面板收掉
        onTap: problem == null
            ? () => preview((l) => l.copyWith(font: id))
            : () {},
        child: Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: const Color(0xFF8A8A8A),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: selected ? Colors.white : Colors.transparent,
              width: 2,
            ),
          ),
          child: Row(
            children: [
              if (selected) const Icon(Icons.check, color: Colors.white),
              if (selected) const SizedBox(width: 8),
              Expanded(
                child: Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: problem == null ? Colors.white : Colors.white70,
                    fontSize: 20,
                    // 名字用自己的字型畫；沒載入的就用思源黑體
                    fontFamily: loadedFonts.familyFor(id),
                    fontFamilyFallback: const [defaultTextFont],
                  ),
                ),
              ),
              if (problem != null)
                FontProblemMark(
                  key: ValueKey('font-problem-row-$id'),
                  what: '字型「$name」',
                  problem: problem,
                ),
              ?trailing,
            ],
          ),
        ),
      );
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (fonts.error case final e?) ...[
            SelectableText(
              e,
              key: const ValueKey('font-error'),
              style: TextStyle(color: error),
            ),
            if (fonts.broken)
              TextButton(
                key: const ValueKey('font-clear'),
                onPressed: () async {
                  if (await _confirm(
                    '要清空匯入字型的清單重新開始嗎？壞掉的存檔會被刪掉。'
                    '手機裡的字型檔不會被刪。',
                  )) {
                    await controller.clear();
                  }
                },
                child: const Text('清空字型清單'),
              ),
          ],
          if (fonts.notice case final n?)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                n,
                key: const ValueKey('font-notice'),
                style: const TextStyle(color: Colors.white),
              ),
            ),
          row(id: defaultTextFont, name: '思源黑體'),
          for (var i = 0; i < fonts.fonts.length; i++)
            row(
              id: fonts.fonts[i].id,
              name: names[i],
              problem: controller.markFor(fonts.fonts[i].id),
              trailing: IconButton(
                key: ValueKey('font-delete-${fonts.fonts[i].id}'),
                tooltip: '刪除這個字型',
                color: Colors.white,
                icon: const Icon(Icons.delete_outline),
                onPressed: fonts.busy
                    ? null
                    : () => _deleteFont(fonts.fonts[i], names[i]),
              ),
            ),
          const SizedBox(height: 4),
          OutlinedButton.icon(
            key: const ValueKey('font-import'),
            onPressed: fonts.busy ? null : controller.importFont,
            icon: const Icon(Icons.add),
            label: const Text('匯入字型'),
          ),
          const SizedBox(height: 8),
          const Text(
            '可匯入 .ttf、.otf、.ttc、.woff。.ttc 只用裡面第一個字型。'
            '字型檔留在手機原處、不會複製；原檔被刪掉或搬走，'
            '用到它的文字會標紅色 !，匯出時會被擋下來。',
            style: TextStyle(color: Colors.white70, fontSize: 12),
          ),
        ],
      ),
    );
  }

  Future<void> _deleteFont(ImportedFont font, String name) async {
    final controller = ref.read(fontControllerProvider.notifier);
    final u = controller.usageOf(font.id);
    final using = u.isUnused
        ? '目前沒有文字、模板、時間戳用到它。'
        : '用到它的 ${[if (u.texts > 0) '${u.texts} 句文字', if (u.templates > 0) '${u.templates} 個模板', if (u.timestamp) '時間戳'].join('、')}會改成思源黑體，按復原也拿不回來。';
    if (!await _confirm('要刪掉字型「$name」嗎？\n$using\n手機裡的字型檔不會被刪。')) return;
    await controller.delete(font.id);
  }

  // ───────── 顏色頁 ─────────

  Widget _colorPage(
    TextLook look,
    void Function(TextLook Function(TextLook)) preview,
  ) {
    Widget sub(String key, String label, _Sub value) => TextButton(
      key: ValueKey(key),
      onPressed: () => setState(() => _sub = value),
      child: Text(
        label,
        style: TextStyle(
          color: _sub == value ? Colors.white : Colors.white54,
          fontWeight: _sub == value ? FontWeight.bold : FontWeight.normal,
        ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const SizedBox(width: 8),
            sub('color-sub-text', '文本', _Sub.text),
            sub('color-sub-shadow', '陰影', _Sub.shadow),
          ],
        ),
        Expanded(
          child: switch (_sub) {
            _Sub.text => _textColors(look, preview),
            _Sub.shadow => _shadowSliders(look, preview),
          },
        ),
      ],
    );
  }

  Widget _textColors(
    TextLook look,
    void Function(TextLook Function(TextLook)) preview,
  ) {
    Widget tile(String key, Widget child, VoidCallback onTap) => Padding(
      padding: const EdgeInsets.only(right: 8),
      child: GestureDetector(
        key: ValueKey(key),
        onTap: onTap,
        child: SizedBox(width: 44, height: 44, child: child),
      ),
    );
    return Align(
      alignment: Alignment.topLeft,
      child: SingleChildScrollView(
        key: const ValueKey('swatch-row'),
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            tile(
              'palette-open',
              DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(8),
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      Colors.purple,
                      Colors.blue,
                      Colors.green,
                      Colors.yellow,
                      Colors.red,
                    ],
                  ),
                ),
              ),
              () => setState(() {
                _palette = true;
                _paletteStart = look.color;
              }),
            ),
            for (final c in _swatches)
              tile(
                'swatch-${_hex(c)}',
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: Color(0xFF000000 | c),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.white24),
                  ),
                  child: c == look.color
                      ? Icon(
                          Icons.check,
                          color: _isLight(c) ? Colors.black : Colors.white,
                        )
                      : null,
                ),
                () => preview((l) => l.copyWith(color: c)),
              ),
          ],
        ),
      ),
    );
  }

  bool _isLight(int c) {
    final r = (c >> 16) & 0xFF, g = (c >> 8) & 0xFF, b = c & 0xFF;
    return (r * 299 + g * 587 + b * 114) / 1000 > 140;
  }

  // ───────── 陰影 ─────────

  Widget _shadowSliders(
    TextLook look,
    void Function(TextLook Function(TextLook)) preview,
  ) {
    Widget row({
      required String label,
      required String key,
      required double value,
      required double min,
      required double max,
      required int divisions,
      required String shown,
      required ValueChanged<double> onChanged,
    }) => Row(
      children: [
        SizedBox(
          width: 64,
          child: Padding(
            padding: const EdgeInsets.only(left: 16),
            child: Text(label, style: const TextStyle(color: Colors.white)),
          ),
        ),
        Expanded(
          child: Slider(
            key: ValueKey(key),
            min: min,
            max: max,
            divisions: divisions,
            // 手改過的存檔可能超出範圍：停在邊上，不當掉
            value: value.clamp(min, max),
            onChanged: onChanged,
          ),
        ),
        SizedBox(
          width: 56,
          child: Text(shown, style: const TextStyle(color: Colors.white)),
        ),
      ],
    );

    return SingleChildScrollView(
      child: Column(
        children: [
          Row(
            children: [
              const SizedBox(width: 16),
              IconButton(
                key: const ValueKey('shadow-off'),
                tooltip: '不要陰影',
                isSelected: !look.shadow,
                color: Colors.white,
                style: IconButton.styleFrom(
                  backgroundColor: !look.shadow ? Colors.white24 : null,
                ),
                icon: const Icon(Icons.block),
                onPressed: () => preview((l) => l.copyWith(shadow: !l.shadow)),
              ),
              const Text('陰影', style: TextStyle(color: Colors.white54)),
            ],
          ),
          row(
            label: 'X',
            key: 'shadow-x',
            value: look.shadowX.toDouble(),
            min: -30,
            max: 30,
            divisions: 60,
            shown: '${look.shadowX}',
            onChanged: (v) =>
                preview((l) => l.copyWith(shadow: true, shadowX: v.round())),
          ),
          row(
            label: 'Y',
            key: 'shadow-y',
            value: look.shadowY.toDouble(),
            min: -30,
            max: 30,
            divisions: 60,
            shown: '${look.shadowY}',
            onChanged: (v) =>
                preview((l) => l.copyWith(shadow: true, shadowY: v.round())),
          ),
          row(
            label: '透明度',
            key: 'shadow-opacity',
            value: look.shadowOpacity.toDouble(),
            min: 0,
            max: 100,
            divisions: 100,
            shown: '${look.shadowOpacity}%',
            onChanged: (v) => preview(
              (l) => l.copyWith(shadow: true, shadowOpacity: v.round()),
            ),
          ),
        ],
      ),
    );
  }

  // ───────── 調色盤頁 ─────────

  Widget _paletteView(
    TextLook look,
    void Function(TextLook Function(TextLook)) preview,
  ) {
    // 位置換不回原本的 hsv（灰色、黑色的色相）時，沿用拖的時候記的
    var hsv = _hsv;
    if (hsv == null || hsvToRgb(hsv.h, hsv.s, hsv.v) != look.color) {
      hsv = rgbToHsv(look.color);
      _hsv = hsv;
    }
    final now = hsv;

    void drag({double? h, double? s, double? v}) {
      final next = (h: h ?? now.h, s: s ?? now.s, v: v ?? now.v);
      _hsv = next;
      final color = hsvToRgb(next.h, next.s, next.v);
      preview((l) => l.copyWith(color: color));
    }

    Widget top(String key, IconData data, VoidCallback onPressed) => IconButton(
      key: ValueKey(key),
      color: Colors.white,
      icon: Icon(data),
      onPressed: onPressed,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 48,
          child: Row(
            children: [
              top('palette-cancel', Icons.close, () {
                preview((l) => l.copyWith(color: _paletteStart));
                setState(() => _palette = false);
              }),
              const Spacer(),
              top('palette-confirm', Icons.check, () {
                setState(() => _palette = false);
              }),
            ],
          ),
        ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: _SvSquare(
              key: const ValueKey('color-square'),
              hue: now.h,
              s: now.s,
              v: now.v,
              onChanged: (s, v) => drag(s: s, v: v),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: _HueBar(
            key: const ValueKey('hue-bar'),
            hue: now.h,
            onChanged: (h) => drag(h: h),
          ),
        ),
      ],
    );
  }

  // ───────── 模板頁 ─────────

  Future<bool> _confirm(String message) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        content: Text(message),
        actions: [
          TextButton(
            key: const ValueKey('confirm-cancel'),
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          TextButton(
            key: const ValueKey('confirm-ok'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('確定'),
          ),
        ],
      ),
    );
    return ok ?? false;
  }

  Future<void> _templateMenu(String name, TextLook look) async {
    final controller = ref.read(templateControllerProvider.notifier);
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              key: const ValueKey('template-menu-update'),
              leading: const Icon(Icons.sync),
              title: const Text('用這句的樣式更新'),
              onTap: () => Navigator.pop(context, 'update'),
            ),
            ListTile(
              key: const ValueKey('template-menu-delete'),
              leading: const Icon(Icons.delete),
              title: const Text('刪除'),
              onTap: () => Navigator.pop(context, 'delete'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == 'update') {
      // 用的是預覽上現在的樣子（含還沒按 ✓ 的改動）
      final current = ref.read(textEditControllerProvider.notifier).workingLook;
      if (current == null) return;
      if (await _confirm('要用這句現在的樣式更新「$name」嗎？已經用了這個模板的文字不會變。')) {
        await controller.update(name, current);
      }
    } else {
      if (await _confirm('要刪除「$name」嗎？已經用了這個模板的文字不會變。')) {
        await controller.delete(name);
      }
    }
  }

  Widget _templatePage(TextLook look) {
    final tpl = ref.watch(templateControllerProvider);
    final edit = ref.watch(textEditControllerProvider);
    final controller = ref.read(templateControllerProvider.notifier);
    final edits = ref.read(textEditControllerProvider.notifier);
    // 打勾的是「按 ✓ 後會變成目前模板」的那一格；
    // 時間戳不會變成目前模板，只有這次點過的那一格打勾
    final stamp = edit.stamp;
    final chosen = edit.draftTemplate != null
        ? edit.draftTemplate!.name
        : (stamp ? null : tpl.data.current);
    final defaultChosen = stamp
        ? edit.draftTemplate != null && edit.draftTemplate!.name == null
        : chosen == null;

    Widget chip(
      String key,
      Widget child, {
      required bool selected,
      required VoidCallback onTap,
      VoidCallback? onLongPress,
      Color color = const Color(0xFF8A8A8A),
    }) => GestureDetector(
      key: ValueKey(key),
      onTap: onTap,
      onLongPress: onLongPress,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: selected ? Colors.white : Colors.transparent,
            width: 2,
          ),
        ),
        child: child,
      ),
    );

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (tpl.error case final e?) ...[
            SelectableText(
              e,
              key: const ValueKey('template-error'),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
            if (tpl.broken)
              TextButton(
                key: const ValueKey('template-clear'),
                onPressed: () async {
                  if (await _confirm('要清空所有模板重新開始嗎？壞掉的存檔會被刪掉。')) {
                    await controller.clear();
                  }
                },
                child: const Text('清空模板，重新開始'),
              ),
            const SizedBox(height: 8),
          ],
          if (tpl.loaded && tpl.data.templates.isEmpty && !tpl.broken)
            const Padding(
              padding: EdgeInsets.only(bottom: 12),
              child: Text(
                '還沒有模板。把樣式調好，按「＋ 存成模板」。',
                key: ValueKey('template-empty'),
                style: TextStyle(color: Colors.white70),
              ),
            ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              chip(
                'template-default',
                const Text('預設樣式', style: TextStyle(color: Colors.white)),
                selected: defaultChosen,
                // 時間戳的「預設樣式」是時間戳自己的預設（右下角、小一點）
                onTap: () => edits.previewTemplate(
                  null,
                  stamp ? defaultTimestampLook : const TextLook(),
                ),
              ),
              for (final t in tpl.data.templates)
                chip(
                  'template-${t.name}',
                  Text(
                    t.name,
                    style: TextStyle(
                      color: Color(0xFF000000 | t.look.color),
                      fontWeight: FontWeight.bold,
                      shadows: t.look.shadow
                          ? [
                              Shadow(
                                color: Colors.black.withValues(
                                  alpha: t.look.shadowOpacity / 100,
                                ),
                                offset: Offset(
                                  t.look.shadowX.toDouble().clamp(-3, 3),
                                  t.look.shadowY.toDouble().clamp(-3, 3),
                                ),
                              ),
                            ]
                          : null,
                    ),
                  ),
                  selected: chosen == t.name,
                  onTap: () => edits.previewTemplate(t.name, t.look),
                  onLongPress: () => _templateMenu(t.name, t.look),
                ),
              chip(
                'template-save',
                const Text('＋ 存成模板', style: TextStyle(color: Colors.white)),
                selected: false,
                color: const Color(0xFF3A3A3A),
                onTap: () => controller.save(look),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ───────── 排版頁 ─────────

  Widget _layoutPage(
    TextLook look,
    void Function(TextLook Function(TextLook)) preview,
  ) {
    Widget row(String label, Widget slider, Widget shown) => Row(
      children: [
        SizedBox(
          width: 72,
          child: Padding(
            padding: const EdgeInsets.only(left: 16),
            child: Text(label, style: const TextStyle(color: Colors.white)),
          ),
        ),
        Expanded(child: slider),
        SizedBox(width: 56, child: shown),
      ],
    );
    const white = TextStyle(color: Colors.white);
    final alignIcon = switch (look.align) {
      TextAlignment.left => Icons.format_align_left,
      TextAlignment.center => Icons.format_align_center,
      TextAlignment.right => Icons.format_align_right,
    };
    return SingleChildScrollView(
      child: Column(
        children: [
          row(
            '大小',
            Slider(
              key: const ValueKey('size-slider'),
              min: minTextSize.toDouble(),
              max: maxTextSize.toDouble(),
              divisions: maxTextSize - minTextSize,
              value: look.size.toDouble().clamp(
                minTextSize.toDouble(),
                maxTextSize.toDouble(),
              ),
              onChanged: (v) => preview((l) => l.copyWith(size: v.round())),
            ),
            SizedBox(
              key: const ValueKey('size-value'),
              child: Text('${look.size}', style: white),
            ),
          ),
          row(
            '框寬',
            Slider(
              key: const ValueKey('width-slider'),
              min: minTextWidth,
              max: maxTextWidth,
              value: look.width.clamp(minTextWidth, maxTextWidth),
              onChanged: (v) => preview((l) => l.copyWith(width: v)),
            ),
            Text('${(look.width * 100).round()}%', style: white),
          ),
          Row(
            children: [
              const SizedBox(width: 72),
              IconButton(
                key: const ValueKey('align-button'),
                tooltip: '對齊（按一下換下一種）',
                color: Colors.white,
                icon: Icon(alignIcon),
                onPressed: () => preview(
                  (l) => l.copyWith(
                    align:
                        TextAlignment.values[(l.align.index + 1) %
                            TextAlignment.values.length],
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 一按下去就接手的手勢：不跟外面的捲動搶（直著拖選色區時，頁面不能跟著捲）。
class _EagerPointer extends OneSequenceGestureRecognizer {
  void Function(Offset)? onDown;
  void Function(Offset)? onMove;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    startTrackingPointer(event.pointer, event.transform);
    resolve(GestureDisposition.accepted);
    onDown?.call(event.localPosition);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerMoveEvent) {
      onMove?.call(event.localPosition);
    } else if (event is PointerUpEvent || event is PointerCancelEvent) {
      stopTrackingPointer(event.pointer);
    }
  }

  @override
  void didStopTrackingLastPointer(int pointer) {}

  @override
  String get debugDescription => 'eager pointer';
}

Widget _eager(void Function(Offset) report, Widget child) => RawGestureDetector(
  behavior: HitTestBehavior.opaque,
  gestures: {
    _EagerPointer: GestureRecognizerFactoryWithHandlers<_EagerPointer>(
      _EagerPointer.new,
      (r) => r
        ..onDown = report
        ..onMove = report,
    ),
  },
  child: child,
);

Widget _thumb(Key key, {required Color fill}) => IgnorePointer(
  child: Container(
    key: key,
    width: 28,
    height: 28,
    decoration: BoxDecoration(
      color: fill,
      shape: BoxShape.circle,
      border: Border.all(color: Colors.white, width: 3),
      boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 3)],
    ),
  ),
);

/// 飽和度（左→右）× 亮度（下→上）的選色區，色相由色條決定。
class _SvSquare extends StatelessWidget {
  const _SvSquare({
    super.key,
    required this.hue,
    required this.s,
    required this.v,
    required this.onChanged,
  });

  final double hue;
  final double s;
  final double v;
  final void Function(double s, double v) onChanged;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final w = box.maxWidth;
        final h = box.maxHeight;
        // 超出框的位置停在邊上
        void report(Offset p) => onChanged(
          (p.dx / w).clamp(0.0, 1.0),
          1 - (p.dy / h).clamp(0.0, 1.0),
        );
        return _eager(
          report,
          Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    gradient: LinearGradient(
                      colors: [
                        Colors.white,
                        Color(0xFF000000 | hsvToRgb(hue, 1, 1)),
                      ],
                    ),
                  ),
                  child: const DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.all(Radius.circular(12)),
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Colors.transparent, Colors.black],
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                left: s * w - 14,
                top: (1 - v) * h - 14,
                child: _thumb(
                  const ValueKey('square-thumb'),
                  fill: Color(0xFF000000 | hsvToRgb(hue, s, v)),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// 彩虹色條：換色相（0～360），兩端都是紅。
class _HueBar extends StatelessWidget {
  const _HueBar({super.key, required this.hue, required this.onChanged});

  final double hue;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 28,
      child: LayoutBuilder(
        builder: (context, box) {
          final w = box.maxWidth;
          return _eager(
            (p) => onChanged((p.dx / w * 360).clamp(0.0, 360.0)),
            Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(14),
                      gradient: LinearGradient(
                        colors: [
                          for (var i = 0; i <= 6; i++)
                            Color(0xFF000000 | hsvToRgb(i * 60.0, 1, 1)),
                        ],
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: hue / 360 * w - 14,
                  top: 0,
                  child: _thumb(
                    const ValueKey('hue-thumb'),
                    fill: Color(0xFF000000 | hsvToRgb(hue, 1, 1)),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
