/// 選取文字後的按鈕列，和打字視窗。
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'text_edit_controller.dart';

/// 選取了一句文字時，編輯列下面多出的一排：編輯、樣式、回到畫面中間、刪除。
class TextActions extends ConsumerWidget {
  const TextActions({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (selected, stamp) = ref.watch(
      textEditControllerProvider.select((s) => (s.selected, s.stamp)),
    );
    // 樣式編輯中由工具列取代這排按鈕
    if ((selected == null && !stamp) || ref.watch(textStyleOpenProvider)) {
      return const SizedBox.shrink();
    }
    final controller = ref.read(textEditControllerProvider.notifier);
    Widget button(String key, String label, VoidCallback onPressed) => Expanded(
      child: TextButton(
        key: ValueKey(key),
        onPressed: onPressed,
        child: Text(label),
      ),
    );
    if (stamp) {
      // 時間戳：不能改字；紅色 ✕ 和「關閉」都是關掉它
      return Row(
        children: [
          button('stamp-style', '樣式', controller.openPanel),
          button('stamp-reset', '回到預設位置', controller.centerSelected),
          button('stamp-off', '關閉時間戳', controller.deleteSelected),
        ],
      );
    }
    return Row(
      children: [
        button('text-edit', '編輯', controller.startEdit),
        button('text-style', '樣式', controller.openPanel),
        button('text-center', '回到畫面中間', controller.centerSelected),
        button('text-delete', '刪除', controller.deleteSelected),
      ],
    );
  }
}

/// 看著「打字中」的狀態，開出打字視窗：鍵盤彈出時視窗跟著升高，不會被擋住。
class TextEditHost extends ConsumerStatefulWidget {
  const TextEditHost({super.key});

  @override
  ConsumerState<TextEditHost> createState() => _TextEditHostState();
}

class _TextEditHostState extends ConsumerState<TextEditHost> {
  bool _open = false;

  Future<void> _show(TextEditing editing) async {
    if (_open) return;
    _open = true;
    final result = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _EditSheet(initial: editing.initial),
    );
    _open = false;
    if (!mounted) return;
    final controller = ref.read(textEditControllerProvider.notifier);
    if (result == null) {
      controller.cancelEdit();
    } else {
      await controller.finish(result);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(textEditControllerProvider.select((s) => s.editing), (_, next) {
      if (next != null) _show(next);
    });
    return const SizedBox.shrink();
  }
}

class _EditSheet extends StatefulWidget {
  const _EditSheet({required this.initial});

  final String initial;

  @override
  State<_EditSheet> createState() => _EditSheetState();
}

class _EditSheetState extends State<_EditSheet> {
  late final _controller = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        // 鍵盤升起時，視窗跟著往上
        padding: EdgeInsets.fromLTRB(
          16,
          16,
          16,
          16 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const ValueKey('text-edit-field'),
              controller: _controller,
              autofocus: true,
              minLines: 1,
              maxLines: 5,
              keyboardType: TextInputType.multiline,
              decoration: const InputDecoration(hintText: '輸入文字'),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  key: const ValueKey('text-edit-cancel'),
                  onPressed: () => Navigator.pop(context),
                  child: const Text('取消'),
                ),
                FilledButton(
                  key: const ValueKey('text-edit-done'),
                  onPressed: () => Navigator.pop(context, _controller.text),
                  child: const Text('完成'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
