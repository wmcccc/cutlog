import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'import_controller.dart';
import 'preview_controller.dart';

/// 預覽區：畫面、播放按鈕、秒數。
class PreviewView extends ConsumerStatefulWidget {
  const PreviewView({super.key});

  @override
  ConsumerState<PreviewView> createState() => _PreviewViewState();
}

class _PreviewViewState extends ConsumerState<PreviewView> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    // 切到背景就暫停；回來時不自動播（套件預設會自動繼續播）
    _lifecycle = AppLifecycleListener(
      onHide: () =>
          ref.read(previewControllerProvider.notifier).pauseForBackground(),
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(previewControllerProvider);
    final imported = ref.watch(importControllerProvider);
    final noAudio = imported is ImportLoaded && !imported.info.hasAudio;

    return switch (state) {
      PreviewNone() => const SizedBox.shrink(),
      PreviewOpening() => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [const Text('載入預覽中…'), _playButton('播放', null)],
      ),
      PreviewFailed(:final message) => SelectableText(
        message,
        style: TextStyle(color: Theme.of(context).colorScheme.error),
      ),
      PreviewReady() => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _video(context, state),
          const SizedBox(height: 8),
          Text(
            '${_seconds(state.status.position)} / '
            '${_seconds(state.status.duration)} 秒',
          ),
          if (noAudio) const Text('這支影片沒有聲音'),
          _playButton(
            state.status.isPlaying
                ? '暫停'
                : state.ended
                ? '重播'
                : '播放',
            () => ref.read(previewControllerProvider.notifier).togglePlay(),
          ),
        ],
      ),
    };
  }

  /// 依影片比例顯示；高度最多畫面的 60%，直拍才不會把按鈕擠出畫面。
  Widget _video(BuildContext context, PreviewReady state) {
    final maxHeight = MediaQuery.sizeOf(context).height * 0.6;
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: AspectRatio(
          aspectRatio: state.aspectRatio,
          child: state.player.buildView(),
        ),
      ),
    );
  }

  static Widget _playButton(String label, VoidCallback? onPressed) =>
      FilledButton(
        key: const ValueKey('preview-play'),
        onPressed: onPressed,
        child: Text(label),
      );

  static String _seconds(Duration d) =>
      (d.inMicroseconds / Duration.microsecondsPerSecond).toStringAsFixed(3);
}
