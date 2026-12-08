import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../media/preview_player.dart';
import 'import_controller.dart';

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
  });

  final String path;
  final PreviewPlayer player;
  final PreviewStatus status;

  /// 播到最後、停下來了。
  bool get ended =>
      !status.isPlaying &&
      status.duration > Duration.zero &&
      status.position >= status.duration;

  /// 畫面寬高比（已經確定不是 0）。
  double get aspectRatio => status.width / status.height;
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
        _followed = next;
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
    await _closeCurrent();
    if (!_isCurrent(session)) return;
    state = PreviewOpening(path);

    final player = ref.read(previewPlayerFactoryProvider)(path);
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
    final problem = _problemOf(status);
    if (problem != null) {
      await _closeQuietly(player);
      if (!_isCurrent(session)) return;
      state = PreviewFailed(path: path, message: '$problem\n檔案：$path');
      return;
    }

    _player = player;
    player.addListener(() => _onPlayerChanged(session, player));
    state = PreviewReady(path: path, player: player, status: status);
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
    state = PreviewReady(path: current.path, player: player, status: status);
  }

  bool _isCurrent(int session) => ref.mounted && session == _session;

  /// 播放中就暫停；暫停中就播放（播完了先跳回開頭）。
  Future<void> togglePlay() async {
    final current = state;
    if (current is! PreviewReady) return;
    final player = current.player;
    final session = _session;
    try {
      if (player.status.isPlaying) {
        await player.pause();
      } else {
        if (current.ended) await player.seekTo(Duration.zero);
        await player.play();
      }
    } catch (e, stack) {
      _fail(session, player, current.path, '播放控制失敗', e, stack);
    }
  }

  /// app 切到背景時呼叫：播放中就暫停，回來也不自動播。
  Future<void> pauseForBackground() async {
    final current = state;
    if (current is! PreviewReady) return;
    final player = current.player;
    if (!player.status.isPlaying) return;
    final session = _session;
    try {
      await player.pause();
    } catch (e, stack) {
      _fail(session, player, current.path, '切到背景時暫停失敗', e, stack);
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
