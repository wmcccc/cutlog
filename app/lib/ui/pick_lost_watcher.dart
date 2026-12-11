import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'import_controller.dart';

/// 選片途中畫面被系統收掉過：app 會從拍攝頁重新開始、剛選的影片沒加進來，
/// 用對話框講清楚（不管現在在哪一頁都看得到）。
class PickLostWatcher extends ConsumerStatefulWidget {
  const PickLostWatcher({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<PickLostWatcher> createState() => _PickLostWatcherState();
}

class _PickLostWatcherState extends ConsumerState<PickLostWatcher> {
  late final _videos = ref.read(contentVideosProvider);

  @override
  void initState() {
    super.initState();
    _videos.onPickLost(_show);
  }

  @override
  void dispose() {
    _videos.onPickLost(null);
    super.dispose();
  }

  void _show() {
    // 通知可能在第一格畫面畫完前就到，等畫完才能開對話框
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        if (!mounted) return;
        showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (context) => AlertDialog(
            content: const Text('選片途中畫面被系統關掉了，剛選的影片沒有加進來，請重選。'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('知道了'),
              ),
            ],
          ),
        );
      })
      ..ensureVisualUpdate();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
