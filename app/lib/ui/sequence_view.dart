import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../logic/clip.dart';
import '../logic/frame_time.dart';
import '../logic/trim.dart';
import '../media/cover_maker.dart';
import '../media/preview_player.dart';
import 'covers_controller.dart';
import 'export_controller.dart';
import 'preview_space.dart';
import 'sequence_controller.dart';
import 'text_overlay.dart';
import 'thumbs_controller.dart';

/// 整條時間軸的預覽：畫面（直橫跟第一段，其他加黑邊）、播放鈕、秒數。
class SequenceView extends ConsumerStatefulWidget {
  const SequenceView({super.key});

  @override
  ConsumerState<SequenceView> createState() => _SequenceViewState();
}

class _SequenceViewState extends ConsumerState<SequenceView> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    // 切到背景就暫停；回來時不自動播
    _lifecycle = AppLifecycleListener(
      onHide: () => ref.read(sequenceControllerProvider.notifier).pause(),
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 播放線到哪一段，那附近的縮圖先做
    ref.listen(sequenceControllerProvider, (_, next) {
      final player = next.player;
      if (player == null) return;
      ref
          .read(thumbsControllerProvider.notifier)
          .focus(player.sequence.locate(next.shownFrame).index);
    });
    final state = ref.watch(sequenceControllerProvider);
    // 匯出中不能播，免得跟匯出搶解碼器
    final exporting = ref.watch(exportControllerProvider.select((s) => s.busy));
    // 一直看著它，整條畫面開著就在做縮圖
    final thumbs = ref.watch(thumbsControllerProvider);
    final error = TextStyle(color: Theme.of(context).colorScheme.error);
    final player = state.player;
    // 原檔不見的片段，格子上已經有圖示，不用再列縮圖的錯誤
    final unreadable = ref.watch(
      coversControllerProvider.select((s) => s.unreadable),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (state.notice case final notice?)
          SelectableText(notice, style: error),
        if (player != null) ...[
          _canvas(context, state, thumbs),
          const SizedBox(height: 8),
          Text(
            '${frameToSeconds(state.shownFrame).toStringAsFixed(3)} / '
            '${frameToSeconds(ref.watch(trimTotalProvider) ?? state.totalFrames).toStringAsFixed(3)} 秒',
          ),
          FilledButton(
            key: const ValueKey('sequence-play'),
            onPressed: state.scrub != null || exporting
                ? null
                : () => ref.read(sequenceControllerProvider.notifier).toggle(),
            child: Text(state.playing ? '暫停' : '播放'),
          ),
          for (final problem in {
            for (final clip in player.sequence.clips)
              if (!unreadable.contains(clip.file)) ...[
                ...?thumbs[clip.file]?.errors,
                ...?thumbs[clip.file]?.warnings,
              ],
            ...thumbs.warnings,
          })
            SelectableText(problem, style: error),
        ],
      ],
    );
  }

  Widget _canvas(
    BuildContext context,
    SequenceState state,
    ThumbsState thumbs,
  ) {
    final view = state.view;
    final standby = state.standbyView;
    // 最高：螢幕的一半，而且不能比捲動區分到的高度高（見 preview_space.dart）
    final screenHalf = MediaQuery.sizeOf(context).height * 0.5;
    final room = PreviewSpace.maybeOf(context);
    final maxHeight = room == null
        ? screenHalf
        : room.clamp(previewMinHeight, screenHalf);
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: AspectRatio(
          key: const ValueKey('sequence-canvas'),
          aspectRatio: state.aspect ?? 16 / 9,
          child: ColoredBox(
            color: Colors.black,
            child: Stack(
              fit: StackFit.expand,
              children: [
                // 下一段先畫在底下，換段時直接疊上來
                if (standby != null && !identical(standby, view))
                  _video(standby),
                if (view != null) _video(view),
                if (state.error case final problem?)
                  ColoredBox(
                    color: Colors.black,
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(8),
                      child: SelectableText(
                        problem,
                        style: const TextStyle(color: Colors.white),
                      ),
                    ),
                  ),
                if (state.scrub case final frame?) _thumb(state, thumbs, frame),
                // 文字蓋在最上面；超出畫面的部分在這裡被裁掉
                const TextOverlay(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 照影片自己的比例放中間，其餘是黑邊。
  /// key 跟著播放器走，從「下一段」變「目前這段」時畫面不重建。
  Widget _video(PreviewPlayer player) => ColoredBox(
    key: ObjectKey(player),
    color: Colors.black,
    child: Center(
      // 黑白沒有大小：鋪滿整個畫面
      child: player.status.width <= 0 || player.status.height <= 0
          ? SizedBox.expand(child: player.buildView())
          : AspectRatio(
              aspectRatio: player.status.width / player.status.height,
              child: player.buildView(),
            ),
    ),
  );

  /// 拖動時用縮圖蓋住播放器畫面。
  Widget _thumb(SequenceState state, ThumbsState thumbs, int frame) {
    final sequence = state.player!.sequence;
    var at = sequence.locate(frame);
    // 拖邊緣時指定看哪一段的哪一格（可能超出這段原本的範圍）
    if (state.scrubSource case (final index, final source)) {
      at = (index: index, sourceFrame: source);
    }
    final still = sequence.clips[at.index];
    if (still.isSolid) {
      return ColoredBox(
        key: const ValueKey('sequence-solid'),
        color: still.type == ClipType.black ? Colors.black : Colors.white,
      );
    }
    if (still.isStill) {
      // 照片、定格：用小封面蓋住；還沒做好就讓下面的畫面露出來
      final cover = ref.watch(
        coversControllerProvider.select(
          (s) => s.ready[CoverMaker.nameFor(still)],
        ),
      );
      if (cover == null) return const SizedBox.shrink();
      return ColoredBox(
        color: Colors.black,
        child: Image.file(File(cover), fit: BoxFit.contain),
      );
    }
    // 知道打不開的段落只給黑畫面：存著的舊縮圖是已經不在的影片
    final unreadable = ref.watch(
      coversControllerProvider.select((s) => s.unreadable),
    );
    if (state.player!.isBroken(at.index) ||
        unreadable.contains(sequence.clips[at.index].file)) {
      return const ColoredBox(
        key: ValueKey('sequence-broken'),
        color: Colors.black,
      );
    }
    final video = thumbs[sequence.clips[at.index].file];
    final file = video?.fileAt(frameToDuration(at.sourceFrame));
    if (file == null) {
      return Align(
        alignment: Alignment.topCenter,
        child: ColoredBox(
          color: Colors.black54,
          child: Text(
            video != null && video.errors.isNotEmpty ? '縮圖失敗' : '縮圖準備中',
            style: const TextStyle(color: Colors.white),
          ),
        ),
      );
    }
    return ColoredBox(
      color: Colors.black,
      child: Image.file(
        File(file),
        key: const ValueKey('sequence-thumb'),
        fit: BoxFit.contain,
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
}
