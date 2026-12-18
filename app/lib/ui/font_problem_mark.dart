/// 字型不能用時，文字旁邊的紅色「!」；點了看完整原因。
library;

import 'package:flutter/material.dart';

/// 紅色圓形「!」。點了跳出視窗，完整原因可以選取複製。
class FontProblemMark extends StatelessWidget {
  const FontProblemMark({
    super.key,
    required this.what,
    required this.problem,
    this.size = 22,
  });

  /// 哪一句、或「時間戳」，寫在視窗標題。
  final String what;
  final String problem;
  final double size;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.error;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('$what：字型不能用'),
          content: SingleChildScrollView(
            child: SelectableText(
              '$problem\n\n'
              '預覽暫時用思源黑體畫；匯出會被擋下來，不會偷偷換成思源黑體。'
              '請重新匯入這個字型，或把這句改成別的字型。',
              key: const ValueKey('font-problem-text'),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('關閉'),
            ),
          ],
        ),
      ),
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        child: Text(
          '!',
          style: TextStyle(
            color: Theme.of(context).colorScheme.onError,
            fontWeight: FontWeight.bold,
            fontSize: size * 0.7,
            height: 1,
          ),
        ),
      ),
    );
  }
}
