/// 整條時間軸的預覽：什麼時候開關播放器、播放、拖動。
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../logic/clip.dart';
import '../logic/sequence.dart';
import '../logic/timeline.dart';
import '../media/audio_focus.dart';
import '../media/preview_player.dart';
import '../media/sequence_player.dart';
import 'gif_previews.dart';
import 'import_controller.dart';
import 'still_player_factory.dart';
import 'timeline_controller.dart';

/// 接續播放用的播放器要能兩個同時出聲，不然第二個起播會讓第一個停掉。
final sequencePlayerFactoryProvider = Provider<PreviewPlayerFactory>(
  (ref) =>
      (source) => VideoPlayerPreview(source, mixWithOthers: true),
);

/// 等畫面換好（測試時換掉）。
final sequenceAfterFrameProvider = Provider<Future<void> Function()>(
  (ref) =>
      () => WidgetsBinding.instance.endOfFrame,
);

final audioFocusProvider = Provider<AudioFocus>((ref) => ChannelAudioFocus());

/// 多久看一次播放位置（接縫要夠密）。
const sequenceTickInterval = Duration(milliseconds: 10);

class SequenceState {
  const SequenceState({
    this.player,
    this.frame = 0,
    this.totalFrames = 0,
    this.playing = false,
    this.scrub,
    this.scrubSource,
    this.error,
    this.view,
    this.standbyView,
    this.aspect,
    this.notice,
  });

  /// 整條沒有開著（正在看單段、沒有片段、剪點不合理）時是 null。
  final SequencePlayer? player;
  final int frame;
  final int totalFrames;
  final bool playing;

  /// 正在拖（或放手後還在跳）時的位置。
  final int? scrub;

  /// 拖邊緣改長短時，縮圖要顯示「第幾段的原片第幾格」。可以超出這段原本的
  /// 範圍（把剪掉的部分拉回來）。沒在拖邊緣時是 null。
  final (int, int)? scrubSource;

  /// 目前這段播不了的完整錯誤。
  final String? error;
  final PreviewPlayer? view;
  final PreviewPlayer? standbyView;
  final double? aspect;

  /// 整條層級的問題（不能播放、剪點不合理）。
  final String? notice;

  /// 播放線該在哪裡。
  int get shownFrame => scrub ?? frame;

  List<Object?> get _fields => [
    player,
    frame,
    totalFrames,
    playing,
    scrub,
    scrubSource,
    error,
    view,
    standbyView,
    aspect,
    notice,
  ];

  @override
  bool operator ==(Object other) {
    if (other is! SequenceState) return false;
    final theirs = other._fields;
    final mine = _fields;
    for (var i = 0; i < mine.length; i++) {
      if (mine[i] != theirs[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hashAll(_fields);
}

/// 拖邊緣的過程中，整條「照目前拖的長度」的總格數；沒在拖是 null。
final trimTotalProvider = NotifierProvider<TrimTotal, int?>(TrimTotal.new);

class TrimTotal extends Notifier<int?> {
  @override
  int? build() => null;

  void show(int? frames) => state = frames;
}

final sequenceControllerProvider =
    NotifierProvider.autoDispose<SequenceController, SequenceState>(
      SequenceController.new,
    );

class SequenceController extends Notifier<SequenceState> {
  SequencePlayer? _player;
  List<Clip> _clips = const [];

  /// 關掉播放器後還記得停在哪。
  int _frame = 0;

  Timer? _ticker;
  int? _scrub;
  (int, int)? _scrubSource;
  int _drag = 0;
  bool _dragging = false;
  String? _notice;

  /// 每叫一次暫停加 1：等焦點的時候被叫停，就不要播。
  int _pauses = 0;
  bool _holdsFocus = false;
  late AudioFocus _focus;

  @override
  SequenceState build() {
    _focus = ref.watch(audioFocusProvider);
    _focus.onLost = () => unawaited(pause());
    ref.listen(importControllerProvider, (_, next) => _onSelect(next));
    ref.listen(timelineControllerProvider, (_, _) => _sync());
    ref.onDispose(() {
      _focus.onLost = null;
      _close();
    });
    scheduleMicrotask(() {
      if (ref.mounted) _sync();
    });
    return const SequenceState();
  }

  /// 下次開整條時播放線停在 [frame]（分割、刪除等改了時間軸之後用）。
  void jumpTo(int frame) => _frame = frame;

  ImportLoaded? _fresh;

  /// 剛匯入而選取的那一段：紅線對準它的開頭。
  void _onSelect(ImportState next) {
    if (next is! ImportLoaded || !next.fresh || identical(next, _fresh)) return;
    _fresh = next;
    final clips = ref.read(timelineControllerProvider).clips;
    if (next.index >= clips.length) return;
    _frame = Sequence(clips).startOf(next.index);
    final player = _player;
    if (player == null) return;
    unawaited(_guard(player, '跳到新片段失敗', () => player.seek(_frame)));
    _emit();
  }

  /// 照目前的時間軸決定要不要開播放器。
  void _sync() {
    final timeline = ref.read(timelineControllerProvider);
    final clips = timeline.ready ? timeline.clips : const <Clip>[];

    if (clips.isEmpty) {
      _close();
      _clips = const [];
      _notice = null;
      _emit();
      return;
    }
    if (sameClips(clips, _clips)) return;
    _close();
    _clips = clips;
    _open(clips);
  }

  void _open(List<Clip> clips) {
    _notice = null;
    for (var i = 0; i < clips.length; i++) {
      final clip = clips[i];
      if (clip.start < 0 || clip.end <= clip.start) {
        _notice =
            '第 ${i + 1} 段存的剪點不合理（開始 ${clip.start}、結尾 ${clip.end}），'
            '整條不能播\n檔案：${clip.file}';
        _emit();
        return;
      }
    }
    final makePlayer = ref.read(sequencePlayerFactoryProvider);
    final player = SequencePlayer(
      clips,
      // GIF 預覽播轉好的小檔（匯出才讀原檔）；索引裡沒有的照原檔播
      (source) => makePlayer(
        (ref.mounted ? ref.read(gifPreviewsProvider)[source] : null) ?? source,
      ),
      stills: ref.read(stillPlayerFactoryProvider),
      afterFrame: ref.read(sequenceAfterFrameProvider),
    );
    _player = player;
    _frame = _frame.clamp(0, Sequence(clips).totalFrames);
    final target = _frame;
    player.addListener(_changed);
    _emit();
    unawaited(_guard(player, '整條預覽開不起來', () => player.load(target)));
  }

  Future<void> _guard(
    SequencePlayer player,
    String what,
    Future<void> Function() work,
  ) async {
    try {
      await work();
    } catch (e, stack) {
      debugPrint('$what：$e\n$stack');
      if (!ref.mounted || !identical(player, _player)) return;
      _notice = '$what\n$e\n$stack';
      _emit();
    }
  }

  void _changed() {
    final player = _player;
    if (player == null || !ref.mounted) return;
    _frame = player.frame;
    if (!player.playing && _ticker != null) {
      // 播到最後自己停了
      _stopTicking();
      unawaited(_releaseFocus());
    }
    _emit();
  }

  void _emit() {
    final player = _player;
    state = SequenceState(
      player: player,
      frame: _frame,
      totalFrames: player?.sequence.totalFrames ?? 0,
      playing: player?.playing ?? false,
      scrub: _scrub,
      scrubSource: _scrubSource,
      error: player?.error,
      view: player?.view,
      standbyView: player?.standbyView,
      aspect: player?.canvasAspect,
      notice: _notice,
    );
  }

  /// 不能在 `onDispose` 裡改 state，所以這裡只收東西。
  void _close() {
    _pauses++;
    _drag++;
    _dragging = false;
    _scrub = null;
    _scrubSource = null;
    _stopTicking();
    unawaited(_releaseFocus());
    final player = _player;
    _player = null;
    if (player == null) return;
    player.removeListener(_changed);
    unawaited(() async {
      try {
        await player.pause();
        await player.close();
      } catch (e, stack) {
        debugPrint('整條預覽關閉失敗：$e\n$stack');
      }
    }());
  }

  void _stopTicking() {
    _ticker?.cancel();
    _ticker = null;
  }

  Future<void> _releaseFocus() async {
    if (!_holdsFocus) return;
    _holdsFocus = false;
    try {
      await _focus.release();
    } catch (e, stack) {
      debugPrint('放掉聲音焦點失敗：$e\n$stack');
    }
  }

  /// 播放中就暫停；停著就播。
  Future<void> toggle() async {
    final player = _player;
    if (player == null || _dragging || _scrub != null) return;
    if (player.playing) return pause();

    final asked = _pauses;
    String? notice;
    var granted = true;
    try {
      _holdsFocus = true;
      granted = await _focus.request();
    } catch (e, stack) {
      // 播得了，只是別的 app 的音樂不會停
      notice = '沒辦法讓別的 app 的音樂暫停\n$e\n$stack';
    }
    if (!ref.mounted || !identical(player, _player)) return;
    if (asked != _pauses) {
      _holdsFocus = true;
      return _releaseFocus();
    }
    if (!granted) {
      _holdsFocus = false;
      _notice = '現在不能播放：聲音被別的 app 佔用中（例如通話中）';
      _emit();
      return;
    }
    _notice = notice;
    _emit();
    await _guard(player, '播放失敗', player.play);
    if (!ref.mounted || !identical(player, _player) || !player.playing) return;
    _ticker ??= Timer.periodic(sequenceTickInterval, (_) {
      unawaited(_guard(player, '播放中出錯', player.tick));
    });
  }

  /// app 切到背景、離開剪輯頁、開始拖動時呼叫。
  Future<void> pause() async {
    _pauses++;
    _stopTicking();
    final player = _player;
    final released = _releaseFocus();
    if (player != null) await _guard(player, '暫停失敗', player.pause);
    await released;
  }

  Future<void> startScrub() async {
    if (_player == null) return;
    _drag++;
    _dragging = true;
    _scrub ??= _frame;
    _emit();
    await pause();
  }

  /// 拖動中只換位置（畫面顯示縮圖），不叫播放器跳。
  void scrubTo(int frame) {
    final player = _player;
    if (!_dragging || player == null) return;
    _scrub = frame.clamp(0, player.sequence.totalFrames);
    _emit();
  }

  /// 拖邊緣時：[global] 是時間軸上的位置（顯示秒數用），縮圖另外指定
  /// 第 [index] 段的原片第 [sourceFrame] 格（可以超出這段原本的範圍）。
  void scrubClipTo(int global, int index, int sourceFrame) {
    if (!_dragging || _player == null) return;
    _scrubSource = (index, sourceFrame);
    scrubTo(global);
  }

  /// 拖了又沒要跳（拖邊緣放回原位）：收掉縮圖，位置不變。
  void cancelScrub() {
    if (!_dragging) return;
    _dragging = false;
    _drag++;
    _scrub = null;
    _scrubSource = null;
    _emit();
  }

  /// 放手：跳過去停住，跳完才收掉縮圖。
  Future<void> endScrub() async {
    final player = _player;
    final target = _scrub;
    if (!_dragging || player == null || target == null) return;
    _dragging = false;
    _scrubSource = null;
    final drag = _drag;
    await _guard(player, '拖動後跳轉失敗', () => player.seek(target));
    if (!ref.mounted || drag != _drag || !identical(player, _player)) return;
    _scrub = null;
    _frame = player.frame;
    _emit();
  }
}
