/// 分割、刪除、復原、重做：改完時間軸後回到整條畫面。
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../logic/clip.dart';
import '../logic/frame_time.dart';
import '../logic/sequence.dart';
import '../logic/timeline.dart';
import 'import_controller.dart';
import 'sequence_controller.dart';
import 'timeline_controller.dart';
import 'trim_controller.dart';

class EditState {
  const EditState({this.busy = false, this.error});

  final bool busy;

  /// 上一個動作失敗的完整錯誤。
  final String? error;
}

final editControllerProvider = NotifierProvider<EditController, EditState>(
  EditController.new,
);

class EditController extends Notifier<EditState> {
  @override
  EditState build() => const EditState();

  /// 把打開的那段在 [position]（影片裡的時間）切開。
  Future<void> split(Duration position) => _run('分割失敗', () async {
    final trim = ref.read(trimControllerProvider);
    if (trim is! TrimReady) return;
    final frame = secondsToFrame(
      position.inMicroseconds / Duration.microsecondsPerSecond,
    );
    _jump(trim.index, frame - trim.clip.start);
    await _timeline.split(trim.index, trim.clip, frame);
  });

  /// 刪掉打開的那段；打不開的段也能刪。
  Future<void> delete() => _run('刪除失敗', () async {
    final index = switch (ref.read(importControllerProvider)) {
      ImportLoaded(:final index) => index,
      ImportFailed(:final index) => index,
      _ => null,
    };
    final clips = ref.read(timelineControllerProvider).clips;
    if (index == null || index >= clips.length) return;
    final Clip clip = clips[index];
    _jump(index, 0);
    await _timeline.remove(index, clip);
  });

  /// 把第 [from] 段（[expected] 是畫面上拖的那一段）移到第 [to] 個位置。
  Future<void> move(int from, int to, Clip expected) => _run('換順序失敗', () async {
    final clips = ref.read(timelineControllerProvider).clips;
    // 先用同一套規則算一次：對不上就在這裡丟錯，不動播放線
    final moved = moveClip(clips, from, to, expected);
    _jump(to, 0, moved);
    await _timeline.move(from, to, expected);
  });

  /// 改打開那段的速度（整數百分比）。改完留在那段，用新的設定播。
  Future<void> setSpeed(int percent) =>
      _stay('改速度失敗', (clip) => clip.copyWith(speed: percent));

  /// 改打開那段的音量（整數百分比）。
  Future<void> setVolume(int percent) =>
      _stay('改音量失敗', (clip) => clip.copyWith(volume: percent));

  Future<void> _stay(String what, Clip Function(Clip) change) async {
    if (state.busy) return;
    state = const EditState(busy: true);
    try {
      final shown = ref.read(importControllerProvider);
      if (shown is! ImportLoaded) return;
      final clips = ref.read(timelineControllerProvider).clips;
      if (shown.index >= clips.length) return;
      final changed = change(shown.clip);
      validateClip(changed, videoLength: shown.info.lengthInFrames);
      await _timeline.replaceAt(shown.index, changed, expected: shown.clip);
      if (!ref.mounted) return;
      ref.read(importControllerProvider.notifier).refreshClip(changed);
      state = const EditState();
    } catch (e, stack) {
      if (ref.mounted) {
        state = EditState(
          error: e is ClipException ? '$what：$e' : '$what：$e\n$stack',
        );
      }
    }
  }

  Future<void> undo() => _run('復原失敗', () => _timeline.undo());

  Future<void> redo() => _run('重做失敗', () => _timeline.redo());

  TimelineController get _timeline =>
      ref.read(timelineControllerProvider.notifier);

  /// 回整條時播放線停在第 [index] 段開頭往後 [offset] 格。
  void _jump(int index, int offset, [List<Clip>? order]) {
    final clips = order ?? ref.read(timelineControllerProvider).clips;
    final before = Sequence(clips.sublist(0, index)).totalFrames;
    ref.read(sequenceControllerProvider.notifier).jumpTo(before + offset);
  }

  Future<void> _run(String what, Future<void> Function() action) async {
    if (state.busy) return;
    state = const EditState(busy: true);
    try {
      await action();
    } catch (e, stack) {
      if (ref.mounted) {
        state = EditState(
          error: e is ClipException ? '$what：$e' : '$what：$e\n$stack',
        );
      }
      return;
    }
    if (!ref.mounted) return;
    ref.read(importControllerProvider.notifier).reset();
    state = const EditState();
  }
}
