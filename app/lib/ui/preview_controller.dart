import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../logic/clip.dart';
import '../logic/trim.dart';
import '../media/preview_player.dart';
import 'import_controller.dart';
import 'still_player_factory.dart';
import 'timeline_controller.dart';
import 'trim_controller.dart';

/// 預覽的狀態。
sealed class PreviewState {
  const PreviewState();
}

/// 沒有影片可以預覽。
class PreviewNone extends PreviewState {
  const PreviewNone();
}

/// 播放器開啟中。
class PreviewOpening extends PreviewState {
  const PreviewOpening(this.path);

  final String path;
}

/// 可以播放了。
class PreviewReady extends PreviewState {
  const PreviewReady({
    required this.path,
    required this.player,
    required this.status,
    this.scrub,
    this.canvasAspect,
  });

  final String path;
  final PreviewPlayer player;
  final PreviewStatus status;

  /// 整條時間軸的畫面比例（第一個有大小的片段）。黑白自己沒有大小，要靠它。
  final double? canvasAspect;

  /// 正在拖動（或放手後還在跳轉）時的位置；平常是 null。
  final Duration? scrub;

  /// 播到最後、停下來了。
  bool get ended =>
      !status.isPlaying &&
      status.duration > Duration.zero &&
      status.position >= status.duration;

  /// 畫面寬高比（已經確定不是 0）。
  /// 黑白沒有大小：用整條的畫面比例；整條都是黑白就 9:16（跟匯出一樣）。
  double get aspectRatio => status.width <= 0 || status.height <= 0
      ? canvasAspect ?? 9 / 16
      : status.width / status.height;
}

/// 開不了或播放中出錯；[message] 是完整錯誤。
class PreviewFailed extends PreviewState {
  const PreviewFailed({required this.path, required this.message});

  final String path;
  final String message;
}

final previewPlayerFactoryProvider = Provider<PreviewPlayerFactory>(
  (ref) => VideoPlayerPreview.new,
);

final previewControllerProvider =
    NotifierProvider<PreviewController, PreviewState>(PreviewController.new);

/// 跟著匯入的結果開關播放器。
///
/// 同一時間只開一個播放器：換影片、匯入失敗、被丟掉時，舊的一定關掉。
class PreviewController extends Notifier<PreviewState> {
  /// 每開一次加 1；await 回來時編號不同，就表示已經換成別支或被丟掉。
  int _session = 0;
  PreviewPlayer? _player;

  /// 目前跟著的匯入結果。按取消時匯入會放回同一個物件，這時不重開。
  ImportLoaded? _followed;

  /// 每開始拖一次加 1；舊的跳轉回來時編號不同就什麼都不做。
  int _drag = 0;

  /// 手指還按著拖動軸。
  bool _dragging = false;

  /// 拖之前在播放，放手跳完要繼續播。
  bool _resume = false;

  /// 是我們叫它播的、還沒停：播到剪點結尾要停下來。
  bool _rangePlaying = false;

  /// 每要求暫停一次加 1；跳轉途中被要求暫停，跳完就不要播。
  int _pauses = 0;

  @override
  PreviewState build() {
    ref.listen<ImportState>(importControllerProvider, (_, next) {
      _follow(next);
    });
    ref.onDispose(() {
      _session++;
      final old = _player;
      _player = null;
      if (old != null) unawaited(_closeQuietly(old));
    });

    final current = ref.read(importControllerProvider);
    if (current is ImportLoaded) {
      _followed = current;
      final session = ++_session;
      scheduleMicrotask(() {
        if (session == _session) unawaited(_open(current.path));
      });
      return PreviewOpening(current.path);
    }
    return const PreviewNone();
  }

  void _follow(ImportState next) {
    switch (next) {
      case ImportLoaded(:final path):
        if (identical(next, _followed)) return;
        final before = _followed;
        _followed = next;
        // 同一段只改了速度或音量：不重開，直接換設定
        if (before != null &&
            before.index == next.index &&
            before.path == next.path &&
            _player != null &&
            state is PreviewReady) {
          unawaited(_applyClip(_session, _player!, next.clip));
          return;
        }
        unawaited(_open(path));
      case ImportLoading():
        break; // 還在選：先留著舊的（使用者可能按取消）
      case ImportIdle() || ImportFailed():
        _followed = null;
        _session++;
        unawaited(_closeCurrent());
        state = const PreviewNone();
    }
  }

  Future<void> _open(String path) async {
    final session = ++_session;
    // 先讓畫面放掉舊播放器再關：關了以後畫面又重畫的話，
    // `video_player` 會丟「No active player with ID」
    final closing = _closeCurrent();
    state = PreviewOpening(path);
    await closing;
    if (!_isCurrent(session)) return;

    // 黑白、照片、定格：用靜止畫面的播放器，時間自己走
    final still = _followed?.path == path ? _followed?.clip : null;
    final player = still != null && still.isStill
        ? ref.read(stillPlayerFactoryProvider)(still)
        : ref.read(previewPlayerFactoryProvider)(path);
    try {
      await player.open();
    } catch (e, stack) {
      await _closeQuietly(player);
      if (!_isCurrent(session)) return;
      state = PreviewFailed(
        path: path,
        message: '預覽播放器開不了\n檔案：$path\n$e\n$stack',
      );
      return;
    }
    if (!_isCurrent(session)) {
      await _closeQuietly(player);
      return;
    }

    final status = player.status;
    final problem = still != null && still.isSolid ? null : _problemOf(status);
    if (problem != null) {
      await _closeQuietly(player);
      if (!_isCurrent(session)) return;
      state = PreviewFailed(path: path, message: '$problem\n檔案：$path');
      return;
    }

    // 黑白沒有大小：跟整條的畫面比例（第一個有大小的片段）
    final canvasAspect = still != null && still.isSolid
        ? await _timelineAspect()
        : null;
    if (!_isCurrent(session)) {
      await _closeQuietly(player);
      return;
    }

    _player = player;
    player.addListener(() => _onPlayerChanged(session, player));
    state = PreviewReady(
      path: path,
      player: player,
      status: status,
      canvasAspect: canvasAspect,
    );

    // 預設值（1 倍、100%）不用叫播放器
    final clip = _clipOf(path);
    if (clip != null &&
        (clip.speed != defaultSpeed || clip.volume != defaultVolume)) {
      await _applyClip(session, player, clip);
    }

    // 讀回的剪點開頭不是 0：停在開頭
    final start = _range(path)?.start;
    if (start != null && start > Duration.zero) {
      try {
        await player.seekTo(start);
      } catch (e, stack) {
        _fail(session, player, path, '跳到剪點開頭失敗', e, stack);
      }
    }
  }

  /// 時間軸上第一個有大小、打得開的片段的寬高比；都沒有就 null。
  Future<double?> _timelineAspect() async {
    final timeline = ref.read(timelineControllerProvider);
    if (!timeline.ready) return null;
    for (final clip in timeline.clips) {
      if (clip.isSolid) continue;
      final probe = clip.isStill
          ? ref.read(stillPlayerFactoryProvider)(clip)
          : ref.read(previewPlayerFactoryProvider)(clip.file);
      try {
        await probe.open();
        final s = probe.status;
        if (s.width > 0 && s.height > 0) return s.width / s.height;
      } catch (_) {
        // 打不開就看下一段；只是為了知道比例
      } finally {
        await _closeQuietly(probe);
      }
    }
    return null;
  }

  Clip? _clipOf(String path) {
    final trim = ref.read(trimControllerProvider);
    return trim is TrimReady && trim.path == path ? trim.clip : null;
  }

  /// 這一段的速度和音量（放大另外設，見 [PreviewPlayer.setGain]）。
  Future<void> _applyClip(int session, PreviewPlayer player, Clip? clip) async {
    if (clip == null) return;
    try {
      await player.setSpeed(clip.speed / 100);
      await player.setGain(clip.volume > 100 ? clip.volume / 100 : 1);
      await player.setVolume(clip.volume >= 100 ? 1 : clip.volume / 100);
    } catch (e, stack) {
      _fail(session, player, clip.file, '設定速度和音量失敗', e, stack);
    }
  }

  /// [path] 這支影片的剪點範圍；還沒有剪點是 null。
  ({Duration start, Duration end})? _range(String path) {
    final trim = ref.read(trimControllerProvider);
    if (trim is! TrimReady || trim.path != path) return null;
    return (
      start: frameToDuration(trim.clip.start),
      end: frameToDuration(trim.clip.end),
    );
  }

  /// 位置不在剪點範圍裡（播放要從開頭開始）。
  static bool _outside(
    ({Duration start, Duration end}) range,
    Duration position,
  ) => position < range.start || position >= range.end;

  /// 播到剪點結尾：暫停並跳回開頭。
  void _stopAtEnd(int session, PreviewPlayer player) {
    if (!_rangePlaying) return;
    final current = state;
    if (current is! PreviewReady || !identical(player, current.player)) return;
    final range = _range(current.path);
    if (range == null) return;
    final status = player.status;
    // 播放器的總長度可能比剪點結尾短一點，播到底就算到了
    final end = status.duration > Duration.zero && status.duration < range.end
        ? status.duration
        : range.end;
    if (status.position < end) return;
    _rangePlaying = false;
    unawaited(() async {
      try {
        await player.pause();
        if (!_isCurrent(session)) return;
        await player.seekTo(range.start);
      } catch (e, stack) {
        _fail(session, player, current.path, '播到剪點結尾時停不下來', e, stack);
      }
    }());
  }

  static String? _problemOf(PreviewStatus status) {
    if (status.error != null) return '播放器回報錯誤：${status.error}';
    if (status.width <= 0 || status.height <= 0) {
      return '播放器讀不到畫面大小（寬 ${_n(status.width)}、高 ${_n(status.height)}）';
    }
    return null;
  }

  static String _n(double v) =>
      v == v.roundToDouble() ? v.toInt().toString() : v.toString();

  void _onPlayerChanged(int session, PreviewPlayer player) {
    if (!_isCurrent(session) || !identical(player, _player)) return;
    final current = state;
    if (current is! PreviewReady) return;
    final status = player.status;
    if (status.error != null) {
      _session++;
      _player = null;
      unawaited(_closeQuietly(player));
      state = PreviewFailed(
        path: current.path,
        message: '播放中出錯：${status.error}\n檔案：${current.path}',
      );
      return;
    }
    state = PreviewReady(
      path: current.path,
      player: player,
      status: status,
      scrub: current.scrub,
      canvasAspect: current.canvasAspect,
    );
    _stopAtEnd(session, player);
  }

  bool _isCurrent(int session) => ref.mounted && session == _session;

  /// 播放中就暫停；暫停中就播放（播完了先跳回開頭）。
  Future<void> togglePlay() async {
    final current = state;
    if (current is! PreviewReady || current.scrub != null) return;
    final player = current.player;
    final session = _session;
    final pauses = _pauses;
    try {
      if (player.status.isPlaying) {
        _rangePlaying = false;
        await player.pause();
      } else {
        final range = _range(current.path);
        if (range != null &&
            (current.ended || _outside(range, player.status.position))) {
          await player.seekTo(range.start);
        } else if (current.ended) {
          await player.seekTo(Duration.zero);
        }
        if (pauses != _pauses) return;
        _rangePlaying = true;
        await player.play();
      }
    } catch (e, stack) {
      _fail(session, player, current.path, '播放控制失敗', e, stack);
    }
  }

  /// 手指按下拖動軸：播放中先暫停。
  Future<void> startScrub() async {
    final current = state;
    if (current is! PreviewReady) return;
    final player = current.player;
    final session = _session;
    _drag++;
    _dragging = true;
    final playing = player.status.isPlaying;
    _resume = _resume || playing;
    _rangePlaying = false;
    _setScrub(current.scrub ?? player.status.position);
    if (!playing) return;
    try {
      await player.pause();
    } catch (e, stack) {
      _fail(session, player, current.path, '拖動前暫停失敗', e, stack);
    }
  }

  /// 拖動中：只換位置（畫面顯示縮圖），不叫播放器跳。
  void scrubTo(Duration position) {
    final current = state;
    if (!_dragging || current is! PreviewReady) return;
    final end = current.status.duration;
    _setScrub(
      position < Duration.zero
          ? Duration.zero
          : position > end
          ? end
          : position,
    );
  }

  /// 放手：跳過去，跳完才收掉縮圖。
  Future<void> endScrub() async {
    final current = state;
    if (!_dragging || current is! PreviewReady) return;
    final target = current.scrub!;
    final player = current.player;
    final session = _session;
    final drag = _drag;
    _dragging = false;
    // 跳完之前又開始拖、或換了影片，這次就作廢
    bool stale() => !_isCurrent(session) || drag != _drag;
    final pauses = _pauses;
    try {
      await player.seekTo(target);
      if (stale()) return;
      // 在結尾按播放，套件會跳回 0 秒，所以停在結尾
      final resume = _resume && target < player.status.duration;
      _resume = false;
      if (resume) {
        final range = _range(current.path);
        if (range != null && _outside(range, target)) {
          await player.seekTo(range.start);
          if (stale()) return;
        }
        if (pauses == _pauses) {
          _rangePlaying = true;
          await player.play();
        }
      }
    } catch (e, stack) {
      _fail(session, player, current.path, '拖動後跳轉失敗', e, stack);
      return;
    }
    if (stale()) return;
    _setScrub(null);
  }

  void _setScrub(Duration? scrub) {
    final current = state;
    if (current is! PreviewReady) return;
    state = PreviewReady(
      path: current.path,
      player: current.player,
      status: current.player.status,
      scrub: scrub,
      canvasAspect: current.canvasAspect,
    );
  }

  /// app 切到背景、開始匯出時呼叫：播放中就暫停，之後也不自動播。
  Future<void> pause() async {
    _pauses++;
    _resume = false;
    _rangePlaying = false;
    final current = state;
    if (current is! PreviewReady) return;
    final player = current.player;
    if (!player.status.isPlaying) return;
    final session = _session;
    try {
      await player.pause();
    } catch (e, stack) {
      _fail(session, player, current.path, '暫停失敗', e, stack);
    }
  }

  void _fail(
    int session,
    PreviewPlayer player,
    String path,
    String what,
    Object e,
    StackTrace stack,
  ) {
    if (!_isCurrent(session) || !identical(player, _player)) return;
    _session++;
    _player = null;
    unawaited(_closeQuietly(player));
    state = PreviewFailed(path: path, message: '$what\n檔案：$path\n$e\n$stack');
  }

  Future<void> _closeCurrent() async {
    _dragging = false;
    _resume = false;
    _rangePlaying = false;
    final old = _player;
    _player = null;
    if (old != null) await _closeQuietly(old);
  }

  /// 關播放器；關不掉只記錄，不讓 app 當掉（畫面已經不用它了）。
  static Future<void> _closeQuietly(PreviewPlayer player) async {
    try {
      await player.close();
    } catch (e, stack) {
      debugPrint('預覽播放器關閉失敗：$e\n$stack');
    }
  }
}
