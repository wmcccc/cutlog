/// 文字樣式面板：顏色、陰影、對齊、大小和框寬。蓋住時間軸，預覽還看得到。
///
/// 滑桿拖動中只改草稿（預覽馬上變），放開才存一步（可復原）。
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../logic/favorite_colors.dart';
import '../logic/text_color.dart';
import '../logic/text_item.dart';
import '../logic/text_shadow.dart';
import 'text_edit_controller.dart';
import 'timeline_controller.dart';

/// 固定色塊（0xRRGGBB）。
const List<int> _swatches = [
  0xFFFFFF,
  0x000000,
  0xFF3B30,
  0xFF9500,
  0xFFD400,
  0x34C759,
  0x00C7BE,
  0x0A84FF,
  0x5E5CE6,
  0xAF52DE,
  0xFF2D55,
  0x8E8E93,
];

enum _Tab { color, shadow, align, size }

String _hex(int color) => colorHex(color).substring(1);

class TextStylePanel extends ConsumerStatefulWidget {
  const TextStylePanel({super.key});

  @override
  ConsumerState<TextStylePanel> createState() => _TextStylePanelState();
}

class _TextStylePanelState extends ConsumerState<TextStylePanel> {
  _Tab _tab = _Tab.color;

  // 拖滑桿時另外記著：色相在灰色時、陰影距離為 0 時，從位置換不回原本的值
  ({double h, double s, double v})? _hsv;
  ({double angle, double distance})? _polar;

  @override
  Widget build(BuildContext context) {
    final edit = ref.watch(textEditControllerProvider);
    final texts = ref.watch(timelineControllerProvider.select((s) => s.texts));
    final index = edit.selected;
    if (index == null || index >= texts.length) return const SizedBox.shrink();
    final look = edit.draft ?? texts[index].look;
    final controller = ref.read(textEditControllerProvider.notifier);

    void preview(TextLook next) => controller.previewLook(next);
    final commit = controller.commitLook;

    Widget tab(String key, String label, _Tab value) => Expanded(
      child: TextButton(
        key: ValueKey(key),
        onPressed: () => setState(() => _tab = value),
        child: Text(
          label,
          style: TextStyle(
            fontWeight: _tab == value ? FontWeight.bold : FontWeight.normal,
          ),
        ),
      ),
    );

    final error = TextStyle(color: Theme.of(context).colorScheme.error);
    return SizedBox(
      key: const ValueKey('text-style-panel'),
      height: 300,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              tab('tab-color', '顏色', _Tab.color),
              tab('tab-shadow', '陰影', _Tab.shadow),
              tab('tab-align', '對齊', _Tab.align),
              tab('tab-size', '大小框寬', _Tab.size),
              IconButton(
                key: const ValueKey('text-style-close'),
                tooltip: '收起',
                icon: const Icon(Icons.keyboard_arrow_down),
                onPressed: controller.closePanel,
              ),
            ],
          ),
          if (edit.error case final e?)
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 80),
              child: SingleChildScrollView(
                child: SelectableText(e, style: error),
              ),
            ),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: switch (_tab) {
                _Tab.color => _color(look, edit, controller, preview, commit),
                _Tab.shadow => _shadow(look, preview, commit),
                _Tab.align => _align(look, controller),
                _Tab.size => _size(look, preview, commit),
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _slider({
    required String key,
    required String label,
    required double value,
    required double min,
    required double max,
    required int? divisions,
    required ValueChanged<double> onChanged,
    required VoidCallback onChangeEnd,
  }) => Row(
    children: [
      SizedBox(width: 64, child: Text(label)),
      Expanded(
        child: Slider(
          key: ValueKey(key),
          min: min,
          max: max,
          divisions: divisions,
          value: value.clamp(min, max),
          onChanged: onChanged,
          onChangeEnd: (_) => onChangeEnd(),
        ),
      ),
    ],
  );

  Widget _color(
    TextLook look,
    TextEditState edit,
    TextEditController controller,
    void Function(TextLook) preview,
    Future<void> Function() commit,
  ) {
    // 位置換不回原本的 hsv（灰色的色相）時，沿用拖滑桿時記的
    var hsv = _hsv;
    if (hsv == null || hsvToRgb(hsv.h, hsv.s, hsv.v) != look.color) {
      hsv = rgbToHsv(look.color);
      _hsv = hsv;
    }
    final now = hsv;

    void drag({double? h, double? s, double? v}) {
      final next = (h: h ?? now.h, s: s ?? now.s, v: v ?? now.v);
      _hsv = next;
      preview(look.copyWith(color: hsvToRgb(next.h, next.s, next.v)));
    }

    Future<void> use(int color) async {
      preview(look.copyWith(color: color));
      await commit();
    }

    Widget dot(int color, {required String key, VoidCallback? onLong}) =>
        GestureDetector(
          key: ValueKey(key),
          onTap: () => use(color),
          onLongPress: onLong,
          child: Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: Color(0xFF000000 | color),
              shape: BoxShape.circle,
              border: Border.all(
                color: color == look.color ? Colors.amber : Colors.black26,
                width: color == look.color ? 3 : 1,
              ),
            ),
          ),
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 10,
          runSpacing: 8,
          children: [
            for (final c in _swatches) dot(c, key: 'swatch-${_hex(c)}'),
          ],
        ),
        _slider(
          key: 'color-hue',
          label: '色相',
          value: now.h,
          min: 0,
          max: 360,
          divisions: null,
          onChanged: (v) => drag(h: v),
          onChangeEnd: commit,
        ),
        _slider(
          key: 'color-sat',
          label: '飽和度',
          value: now.s,
          min: 0,
          max: 1,
          divisions: null,
          onChanged: (v) => drag(s: v),
          onChangeEnd: commit,
        ),
        _slider(
          key: 'color-val',
          label: '亮度',
          value: now.v,
          min: 0,
          max: 1,
          divisions: null,
          onChanged: (v) => drag(v: v),
          onChangeEnd: commit,
        ),
        Row(
          children: [
            Text('常用色（${edit.favorites.length}/$maxFavoriteColors）'),
            IconButton(
              key: const ValueKey('fav-add'),
              tooltip: '收藏目前的顏色',
              icon: const Icon(Icons.add_circle_outline),
              onPressed: () => controller.addFavorite(look.color),
            ),
          ],
        ),
        if (edit.favoriteError case final e?)
          SelectableText(
            e,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        Wrap(
          spacing: 10,
          runSpacing: 8,
          children: [
            for (final c in edit.favorites)
              dot(
                c,
                key: 'fav-${_hex(c)}',
                onLong: () => controller.removeFavorite(c),
              ),
          ],
        ),
      ],
    );
  }

  Widget _shadow(
    TextLook look,
    void Function(TextLook) preview,
    Future<void> Function() commit,
  ) {
    var polar = _polar;
    if (polar == null ||
        shadowOffset(polar.angle, polar.distance) !=
            (x: look.shadowX, y: look.shadowY)) {
      polar = shadowPolar(look.shadowX, look.shadowY);
      _polar = polar;
    }
    final now = polar;

    void drag({double? angle, double? distance}) {
      final next = (
        angle: angle ?? now.angle,
        distance: distance ?? now.distance,
      );
      _polar = next;
      final o = shadowOffset(next.angle, next.distance);
      preview(look.copyWith(shadowX: o.x, shadowY: o.y));
    }

    return Column(
      children: [
        SwitchListTile(
          key: const ValueKey('shadow-switch'),
          title: const Text('陰影'),
          value: look.shadow,
          onChanged: (on) {
            preview(look.copyWith(shadow: on));
            commit();
          },
        ),
        _slider(
          key: 'shadow-angle',
          label: '方向',
          value: now.angle,
          min: 0,
          max: 360,
          divisions: 360,
          onChanged: (v) => drag(angle: v),
          onChangeEnd: commit,
        ),
        _slider(
          key: 'shadow-distance',
          label: '距離',
          value: now.distance,
          min: 0,
          max: maxShadowDistance,
          divisions: maxShadowDistance.toInt(),
          onChanged: (v) => drag(distance: v),
          onChangeEnd: commit,
        ),
        _slider(
          key: 'shadow-opacity',
          label: '透明度',
          value: look.shadowOpacity.toDouble(),
          min: 0,
          max: 100,
          divisions: 100,
          onChanged: (v) => preview(look.copyWith(shadowOpacity: v.round())),
          onChangeEnd: commit,
        ),
      ],
    );
  }

  Widget _align(TextLook look, TextEditController controller) {
    Widget button(String key, String label, IconData icon, TextAlignment a) =>
        Expanded(
          child: IconButton.filledTonal(
            key: ValueKey(key),
            tooltip: label,
            isSelected: look.align == a,
            icon: Icon(icon),
            onPressed: () {
              controller.previewLook(look.copyWith(align: a));
              controller.commitLook();
            },
          ),
        );
    return Row(
      children: [
        button('align-left', '置左', Icons.format_align_left, TextAlignment.left),
        button(
          'align-center',
          '置中',
          Icons.format_align_center,
          TextAlignment.center,
        ),
        button(
          'align-right',
          '置右',
          Icons.format_align_right,
          TextAlignment.right,
        ),
      ],
    );
  }

  Widget _size(
    TextLook look,
    void Function(TextLook) preview,
    Future<void> Function() commit,
  ) => Column(
    children: [
      _slider(
        key: 'size-slider',
        label: '大小 ${look.size}',
        value: look.size.toDouble(),
        min: minTextSize.toDouble(),
        max: maxTextSize.toDouble(),
        divisions: maxTextSize - minTextSize,
        onChanged: (v) => preview(look.copyWith(size: v.round())),
        onChangeEnd: commit,
      ),
      _slider(
        key: 'width-slider',
        label: '框寬 ${look.width.toStringAsFixed(2)}',
        value: look.width,
        min: minTextWidth,
        max: maxTextWidth,
        divisions: null,
        onChanged: (v) => preview(look.copyWith(width: v)),
        onChangeEnd: commit,
      ),
    ],
  );
}
