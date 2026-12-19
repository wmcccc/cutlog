/// 時間軸上的時間戳軌：片段那一排下面、文字軌上面，每段一條，條上寫那段的拍攝時間。
///
/// 位置跟片段那一排用同一套換算（[StripLayout]），紅線在正中間，條跟著紅線走。
/// 點一條＝選取時間戳（整條軌共用一組樣式）；讀時間出錯的段顯示紅色「!」，
/// 點了顯示完整錯誤。不能拖：時間戳的範圍永遠是那一段片段的範圍。
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../logic/strip_layout.dart';
import '../logic/timestamp.dart';
import 'capture_times.dart';
import 'sequence_controller.dart';
import 'text_edit_controller.dart';
import 'timeline_controller.dart';

const double _rowHeight = 28;

class StampTrack extends ConsumerStatefulWidget {
  const StampTrack({super.key});

  @override
  ConsumerState<StampTrack> createState() => _StampTrackState();
}

class _StampTrackState extends ConsumerState<StampTrack> {
  /// 點了哪一段的「!」（`clips` 的位置）；null 是沒有在看錯誤。
  int? _errorClip;

  @override
  Widget build(BuildContext context) {
    final (clips, stamp) = ref.watch(
      timelineControllerProvider.select((s) => (s.clips, s.timestamp)),
    );
    final times = ref.watch(captureTimesProvider);
    final cues = timestampCues(clips, times, enabled: stamp.enabled);
    if (cues.isEmpty) return const SizedBox.shrink();
    final (whole, line) = ref.watch(
      sequenceControllerProvider.select(
        (s) => (s.player != null, s.shownFrame),
      ),
    );
    final selected = ref.watch(
      textEditControllerProvider.select((s) => s.stamp),
    );
    final layout = StripLayout(clips);
    // 片段那一排在播放線指到的位置；條就畫在跟它對齊的地方
    final shown = layout.offsetOf(whole ? line : 0);
    final errorCue = cues
        .where((c) => c.status == StampStatus.error && c.clip == _errorClip)
        .firstOrNull;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          key: const ValueKey('stamp-track'),
          height: _rowHeight,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final origin = constraints.maxWidth / 2 - shown;
              return ClipRect(
                child: Stack(
                  children: [
                    for (final cue in cues)
                      _bar(cue, layout, origin, line, selected),
                  ],
                ),
              );
            },
          ),
        ),
        if (errorCue != null)
          SelectableText(
            '第 ${errorCue.clip + 1} 段（${clips[errorCue.clip].file}）'
            '讀不到拍攝時間，沒有時間戳：\n${errorCue.error}',
            key: const ValueKey('stamp-error'),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
      ],
    );
  }

  Widget _bar(
    TimestampCue cue,
    StripLayout layout,
    double origin,
    int line,
    bool selected,
  ) {
    final left = origin + layout.offsetOf(cue.start);
    final right = origin + layout.offsetOf(cue.end);
    final width = right - left < 1 ? 1.0 : right - left;
    final failed = cue.status == StampStatus.error;
    return Positioned(
      left: left,
      top: 0,
      width: width,
      height: _rowHeight,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: GestureDetector(
          key: ValueKey('stamp-bar-${cue.clip}'),
          behavior: HitTestBehavior.opaque,
          onTap: () {
            if (failed) {
              // 同一個「!」再點一次收起來
              setState(
                () => _errorClip = _errorClip == cue.clip ? null : cue.clip,
              );
              return;
            }
            ref
                .read(textEditControllerProvider.notifier)
                .selectStampFromTrack(cue.start, cue.end, line);
          },
          child: DecoratedBox(
            key: selected && !failed
                ? ValueKey('stamp-bar-selected-${cue.clip}')
                : null,
            decoration: BoxDecoration(
              color: failed ? Colors.red.shade200 : Colors.lightBlue.shade200,
              border: Border.all(
                color: selected && !failed
                    ? Theme.of(context).colorScheme.primary
                    : Colors.black26,
                width: selected && !failed ? 3 : 1,
              ),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  cue.label,
                  maxLines: 1,
                  overflow: TextOverflow.clip,
                  softWrap: false,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: failed ? FontWeight.bold : FontWeight.normal,
                    color: failed ? Colors.red.shade900 : Colors.black87,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
