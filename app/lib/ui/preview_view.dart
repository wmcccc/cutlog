import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../logic/frame_time.dart';
import '../logic/trim.dart';
import 'import_controller.dart';
import 'preview_controller.dart';
import 'thumbs_controller.dart';
import 'trim_controller.dart';

/// 預覽區：畫面、拖動軸、播放按鈕、秒數。
class PreviewView extends ConsumerStatefulWidget {
  const PreviewView({super.key, this.maxHeightFraction = 0.6});

  /// 影片最多佔畫面高度的幾成（單段上面還有幾行字，要留空間給滑桿）。
  final double maxHeightFraction;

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
      onHide: () => ref.read(previewControllerProvider.notifier).pause(),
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
    final noAudio =
        imported is ImportLoaded &&
        imported.info != null &&
        !imported.info!.hasAudio;
    // 一直看著它，選好影片就開始做縮圖
    final thumbs = ref.watch(thumbsControllerProvider);
    final trim = ref.watch(trimControllerProvider);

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
          _video(context, state, thumbs),
          const SizedBox(height: 8),
          _scrubBar(state, trim),
          Text(
            '${_seconds(state.scrub ?? state.status.position)} / '
            '${_seconds(state.status.duration)} 秒',
          ),
          if (noAudio) const Text('這支影片沒有聲音'),
          _playButton(
            state.status.isPlaying
                ? '暫停'
                : state.ended
                ? '重播'
                : '播放',
            state.scrub != null
                ? null
                : () =>
                      ref.read(previewControllerProvider.notifier).togglePlay(),
          ),
          if (trim is TrimReady && trim.path == state.path)
            ..._trimArea(context, state, trim, imported),
          for (final error in [
            ...?thumbs[state.path]?.errors,
            ...?thumbs[state.path]?.warnings,
            ...thumbs.warnings,
          ])
            SelectableText(
              error,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
        ],
      ),
    };
  }

  bool _isStill() {
    final trim = ref.read(trimControllerProvider);
    return trim is TrimReady && trim.clip.isStill;
  }

  /// 目前的剪點和提示。
  List<Widget> _trimArea(
    BuildContext context,
    PreviewReady state,
    TrimReady trim,
    ImportState imported,
  ) {
    final playerSeconds = _seconds(state.status.duration);
    final error = TextStyle(color: Theme.of(context).colorScheme.error);
    return [
      Text(
        '開頭：${frameToSeconds(trim.clip.start).toStringAsFixed(3)} 秒　'
        '結尾：${frameToSeconds(trim.clip.end).toStringAsFixed(3)} 秒',
      ),
      if (imported is ImportLoaded &&
          imported.info != null &&
          !imported.clip.isStill &&
          (state.status.duration.inMicroseconds /
                          Duration.microsecondsPerSecond -
                      imported.info!.videoSeconds)
                  .abs() >
              1)
        Text(
          '播放器的長度 $playerSeconds 秒，跟影片資訊 '
          '${imported.info!.videoSeconds.toStringAsFixed(3)} 秒差超過 1 秒；'
          '剪點以影片資訊為準',
          style: error,
        ),
    ];
  }

  /// 依影片比例顯示；高度有上限（整條 60%、單段 30%），直拍才不會把滑桿和按鈕擠出畫面。
  Widget _video(BuildContext context, PreviewReady state, ThumbsState thumbs) {
    final maxHeight =
        MediaQuery.sizeOf(context).height * widget.maxHeightFraction;
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: AspectRatio(
          key: const ValueKey('preview-aspect'),
          aspectRatio: state.aspectRatio,
          child: Stack(
            fit: StackFit.expand,
            children: [
              state.player.buildView(),
              // 拖動時用縮圖蓋住播放器畫面
              // 靜止段本來就是一張圖，不用縮圖蓋住
              if (state.scrub case final position? when !_isStill())
                _scrubOverlay(state, thumbs, position),
            ],
          ),
        ),
      ),
    );
  }

  Widget _scrubOverlay(
    PreviewReady state,
    ThumbsState thumbs,
    Duration position,
  ) {
    // 只用同一支影片的縮圖
    final active = thumbs[state.path];
    final file = active?.fileAt(position);
    if (file == null) {
      final failed = active != null && active.errors.isNotEmpty;
      return Align(
        alignment: Alignment.topCenter,
        child: ColoredBox(
          color: Colors.black54,
          child: Text(
            failed ? '縮圖失敗' : '縮圖準備中',
            style: const TextStyle(color: Colors.white),
          ),
        ),
      );
    }
    return ColoredBox(
      color: Colors.black,
      child: Image.file(
        File(file),
        key: const ValueKey('scrub-thumb'),
        fit: BoxFit.contain,
        // 換下一張時先留著上一張，不閃黑
        gaplessPlayback: true,
        errorBuilder: (context, error, stack) => Center(
          child: Text(
            '縮圖讀不到：$file\n$error',
            style: const TextStyle(color: Colors.white),
          ),
        ),
      ),
    );
  }

  /// 滑桿只涵蓋剪點範圍（已經剪掉的部分用復原拿回來）。
  Widget _scrubBar(PreviewReady state, TrimState trim) {
    final controller = ref.read(previewControllerProvider.notifier);
    final length = state.status.duration.inMicroseconds.toDouble();
    var low = 0.0;
    var high = length;
    if (trim is TrimReady && trim.path == state.path) {
      low = frameToDuration(trim.clip.start).inMicroseconds.toDouble();
      high = min(
        length,
        frameToDuration(trim.clip.end).inMicroseconds.toDouble(),
      );
    }
    final position = (state.scrub ?? state.status.position).inMicroseconds
        .toDouble();
    final enabled = high > low;
    return Slider(
      min: enabled ? low : 0,
      max: enabled ? high : 1,
      value: enabled ? position.clamp(low, high) : 0,
      onChangeStart: enabled ? (_) => controller.startScrub() : null,
      onChanged: enabled
          ? (v) => controller.scrubTo(Duration(microseconds: v.round()))
          : null,
      onChangeEnd: enabled ? (_) => controller.endScrub() : null,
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
