/// 分割、刪除、復原、重做：改完時間軸後回到整條畫面。
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../logic/clip.dart';
import '../logic/sequence.dart';
import '../logic/timeline.dart';
import 'import_controller.dart';
import 'sequence_controller.dart';
import 'timeline_controller.dart';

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

  /// 把紅線那一格所在的段切成兩段（播放中先暫停）；切完紅線還在切點。
  Future<void> split() => _run('分割失敗', () async {
    await _sequence.pause();
    final clips = ref.read(timelineControllerProvider).clips;
    final at = ref.read(sequenceControllerProvider).shownFrame;
    final spot = Sequence(clips).locate(at);
    final clip = clips[spot.index];
    final after = splitClip(clips, spot.index, clip, spot.sourceFrame);
    _sequence.jumpTo(Sequence(after).startOf(spot.index + 1));
    await _timeline.split(spot.index, clip, spot.sourceFrame);
  });

  /// 刪掉選的那段；打不開的段也能刪。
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

  /// 在播放線插入黑或白的畫面（播放中先暫停）；做完回到整條，播放線停在它的開頭。
  Future<void> addSolid(ClipType type) =>
      _run('加${_solidName(type)}失敗', () async {
        if (type != ClipType.black && type != ClipType.white) {
          throw ArgumentError('只有黑、白可以直接加：$type');
        }
        await _sequence.pause();
        final frame = ref.read(sequenceControllerProvider).shownFrame;
        final added = type == ClipType.black
            ? Clip.black(frames: defaultStillFrames)
            : Clip.white(frames: defaultStillFrames);
        final clips = ref.read(timelineControllerProvider).clips;
        final inserted = insertAtPlayhead(clips, frame, added);
        _sequence.jumpTo(inserted.startFrame);
        await _timeline.insertAt(frame, added);
      });

  /// 紅線那一格（要是影片）做定格：從那格切開，中間插入定格，
  /// 紅線停在定格開頭。
  Future<void> freeze() => _run('定格失敗', () async {
    await _sequence.pause();
    final clips = ref.read(timelineControllerProvider).clips;
    final at = ref.read(sequenceControllerProvider).shownFrame;
    final spot = Sequence(clips).locate(at);
    final clip = clips[spot.index];
    if (clip.isStill) throw const ClipException('只有影片可以做定格');
    // 播到剪點結尾那一格時，停在最後一格
    final frame = spot.sourceFrame.clamp(clip.start, clip.end - 1);
    final inserted = insertFreeze(
      clips,
      spot.index,
      frame,
      frames: defaultStillFrames,
      expected: clip,
    );
    _sequence.jumpTo(inserted.startFrame);
    await _timeline.freezeAt(
      spot.index,
      clip,
      frame,
      frames: defaultStillFrames,
    );
  });

  static String _solidName(ClipType type) =>
      type == ClipType.black ? '黑畫面' : '白畫面';

  /// 改選的那段的速度（整數百分比）。改完選取留著，紅線停在同一個畫面。
  Future<void> setSpeed(int percent) =>
      _stay('改速度失敗', (clip) => clip.copyWith(speed: percent));

  /// 改選的那段的音量（整數百分比）。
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
      validateClip(changed, videoLength: shown.info?.lengthInFrames ?? 0);
      // 紅線停在同一個畫面：改完這段的長度變了，位置要重算
      await _sequence.pause();
      final at = ref.read(sequenceControllerProvider).shownFrame;
      final spot = Sequence(clips).locate(at);
      final after = replaceClip(clips, shown.index, changed);
      _sequence.jumpTo(Sequence(after).globalOf(spot.index, spot.sourceFrame));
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

  /// 拖邊緣放手：第 [index] 段（[expected] 是拖之前的）換成 [changed]。
  /// 改完選取留著，紅線移到拖的那一邊（[fromStart]：那段第一格；否則最後一格）。
  Future<void> resize(
    int index,
    Clip expected,
    Clip changed, {
    required bool fromStart,
  }) async {
    if (state.busy) return;
    state = const EditState(busy: true);
    try {
      final shown = ref.read(importControllerProvider);
      if (shown is! ImportLoaded) return;
      validateClip(changed, videoLength: shown.info?.lengthInFrames ?? 0);
      await _sequence.pause();
      final clips = ref.read(timelineControllerProvider).clips;
      final after = replaceClip(clips, index, changed);
      final seq = Sequence(after);
      _sequence.jumpTo(
        fromStart
            ? seq.startOf(index)
            : seq.startOf(index) + clipFrames(changed) - 1,
      );
      await _timeline.replaceAt(
        index,
        changed,
        expected: expected,
        fromStart: fromStart,
      );
      if (!ref.mounted) return;
      ref.read(importControllerProvider.notifier).refreshClip(changed);
      state = const EditState();
    } catch (e, stack) {
      if (ref.mounted) {
        state = EditState(
          error: e is ClipException ? '改長短失敗：$e' : '改長短失敗：$e\n$stack',
        );
      }
    }
  }

  Future<void> undo() => _run('復原失敗', () => _timeline.undo());

  Future<void> redo() => _run('重做失敗', () => _timeline.redo());

  SequenceController get _sequence =>
      ref.read(sequenceControllerProvider.notifier);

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
