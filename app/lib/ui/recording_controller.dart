/// 拍攝頁的「大腦」：把錄影鈕狀態機、相機、收檔、讀長度、時間軸串起來。
/// 不碰畫面；畫面只讀 [RecordingUiState]、叫這裡的方法。
library;

import 'dart:async';

import 'package:camera/camera.dart' show ResolutionPreset;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show DeviceOrientation;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../logic/clip.dart';
import '../logic/frame_time.dart';
import '../logic/recorded_clip.dart';
import '../logic/recording_state.dart';
import '../logic/zoom.dart';
import '../media/camera_device.dart';
import '../media/camera_session.dart';
import '../media/plugin_camera_device.dart';
import '../media/video_info.dart';
import '../media/video_keeper.dart';
import 'import_controller.dart';
import 'phone_orientation.dart';
import 'timeline_controller.dart';

/// 錄影設定：CameraX、1080p、30fps、預設位元率（R1 定案，`specs/02-recording.md`）。
const recordingSettings = RecordingSettings(
  resolution: ResolutionPreset.veryHigh,
  fps: 30,
);

final cameraSessionProvider = Provider<CameraSession>((ref) {
  final session = CameraSession(PluginCameraDevice(recordingSettings));
  ref.onDispose(() {
    session.close().catchError((Object error, StackTrace stack) {
      debugPrint('關相機失敗：$error\n$stack');
    });
  });
  return session;
});

/// 拍攝頁要顯示的東西。
class RecordingUiState {
  const RecordingUiState({
    this.machine = const RecordingState(),
    this.lens = CameraLens.back,
    this.hasSecondLens = false,
    this.elapsed = Duration.zero,
    this.zoom = 1.0,
    this.error,
    this.notice,
    this.missingPermission,
  });

  final RecordingState machine;

  /// 打不開相機是因為缺這個權限；不是權限問題（或打開成功了）就是 null。
  final CameraPermission? missingPermission;
  final CameraLens lens;

  /// 手機有兩個鏡頭，才有得切換。
  final bool hasSecondLens;

  /// 這一段已經錄了多久（只用來顯示）。
  final Duration elapsed;
  final double zoom;

  /// 完整的錯誤訊息；沒事是 null。
  final String? error;

  /// 一般提示（不是錯誤），例：「按住才會錄影」。
  final String? notice;

  RecordingPhase get phase => machine.phase;
  bool get canSwitchCamera => machine.canSwitchCamera && hasSecondLens;

  static const _unset = Object();

  /// [error]、[notice] 傳 null 代表清掉；不傳代表不變。
  RecordingUiState copyWith({
    RecordingState? machine,
    CameraLens? lens,
    bool? hasSecondLens,
    Duration? elapsed,
    double? zoom,
    Object? error = _unset,
    Object? notice = _unset,
    Object? missingPermission = _unset,
  }) => RecordingUiState(
    missingPermission: identical(missingPermission, _unset)
        ? this.missingPermission
        : missingPermission as CameraPermission?,
    machine: machine ?? this.machine,
    lens: lens ?? this.lens,
    hasSecondLens: hasSecondLens ?? this.hasSecondLens,
    elapsed: elapsed ?? this.elapsed,
    zoom: zoom ?? this.zoom,
    error: identical(error, _unset) ? this.error : error as String?,
    notice: identical(notice, _unset) ? this.notice : notice as String?,
  );
}

final recordingControllerProvider =
    NotifierProvider<RecordingController, RecordingUiState>(
      RecordingController.new,
    );

/// 已錄時間更新的間隔（只影響畫面上的數字，60 秒上限用另一個計時器）。
const _tickInterval = Duration(milliseconds: 100);

class RecordingController extends Notifier<RecordingUiState> {
  Timer? _limitTimer;
  Timer? _tickTimer;

  /// [interrupt] 被叫過幾次；開相機前後比較，就知道開的途中有沒有被中斷。
  int _interruptions = 0;

  CameraSession get _session => ref.read(cameraSessionProvider);

  @override
  RecordingUiState build() {
    ref.onDispose(_cancelTimers);
    // 相機自己出錯（相機那邊已經關掉了）：錄到一半的檔案拿不到
    final subscription = _session.errors.listen((message) {
      unawaited(_dispatch(CameraFailed('相機出錯：$message')));
    });
    ref.onDispose(subscription.cancel);
    // 一開始就聽手機方向，按下錄影時才拿得到（不靠畫面有沒有在聽）
    ref.listen(phoneOrientationProvider, (_, _) {});
    return const RecordingUiState();
  }

  /// 打開相機。已經開著就不會重開（[CameraSession.open] 本來就這樣）。
  /// 失敗會顯示完整錯誤，再叫一次可以重試。
  Future<void> openCamera() async {
    final epoch = _interruptions;
    final wasAvailable = state.machine.cameraAvailable;
    try {
      await _session.open();
    } catch (e, stack) {
      if (!ref.mounted) return;
      final permission = e is CameraPermissionException ? e : null;
      state = state.copyWith(missingPermission: permission?.missing);
      await _dispatch(
        CameraFailed(
          permission != null
              ? _permissionMessage(permission)
              : _describe('開相機失敗', e, stack),
        ),
      );
      return;
    }
    if (!ref.mounted) return;
    // 開的途中被中斷（例：系統跳出權限對話框）：排在後面的「關相機」會把它收走，
    // 所以現在不能說相機可以用；等回到前景再由 resume 重開
    if (epoch != _interruptions) return;
    state = state.copyWith(
      lens: _session.lens,
      hasSecondLens: _session.canSwitchLens,
      // 本來就能用的時候（例：重複呼叫）不要清掉正在顯示的訊息
      error: wasAvailable ? state.error : null,
      missingPermission: wasAvailable ? state.missingPermission : null,
    );
    await _dispatch(const CameraReady());
  }

  String _permissionMessage(CameraPermissionException e) {
    final name = e.missing == CameraPermission.camera ? '相機' : '麥克風';
    return '缺少「$name」權限，無法錄影。\n'
        '請到手機「設定 → 應用程式 → cutlog → 權限」打開「$name」，'
        '再回到 app，會自動重開相機（也可以按下面的「重新開相機」）。\n'
        '（系統回報：${e.message}）';
  }

  /// 切到背景、關螢幕、來電：錄影中就先停下收檔（存下已錄的部分），再關相機。
  /// 順序由 [CameraSession.close] 守住：錄影中要求關閉，會等拿到檔案才真的關。
  Future<void> interrupt() async {
    _interruptions++;
    final handled = _dispatch(const Interrupted());
    final closed = _session.close().catchError((Object e, StackTrace stack) {
      if (!ref.mounted) return;
      state = state.copyWith(error: _describe('關相機失敗', e, stack));
    });
    await Future.wait([handled, closed]);
  }

  /// 回到前景：重新打開相機。不會自己開始錄。
  ///
  /// [leftApp] 是這次有沒有真的離開過 app（hidden／paused）。系統的權限對話框
  /// 只會讓 app 變 inactive 再回來；剛被拒絕就又問一次，會一直跳對話框，
  /// 所以缺權限時只有真的離開過（例：去設定打開權限）才重開。
  Future<void> resume({bool leftApp = true}) async {
    if (!leftApp && state.missingPermission != null) return;
    await openCamera();
  }

  /// 手指按下錄影鈕。
  void press(int pointer) {
    // 時間軸還沒讀完、在整理、或存檔壞掉：不能開始錄（錄好了也寫不進去）
    if (state.phase == RecordingPhase.ready &&
        !ref.read(timelineControllerProvider).ready) {
      return;
    }
    if (state.phase == RecordingPhase.ready) {
      state = state.copyWith(error: null, notice: null);
    }
    unawaited(_dispatch(Pressed(pointer)));
  }

  /// 手指離開螢幕，或被系統取消。
  void release(int pointer) => unawaited(_dispatch(Released(pointer)));

  Future<void> switchCamera() async {
    if (!state.canSwitchCamera) return;
    await _dispatch(const SwitchRequested());
  }

  /// 按住時手指往上滑了 [upward] 像素（往下是負的）。沒在錄就不做事。
  void dragZoom(double upward, {required double fullDistance}) {
    final phase = state.phase;
    if (phase != RecordingPhase.starting && phase != RecordingPhase.recording) {
      return;
    }
    if (!state.machine.cameraAvailable) return;
    final double zoom;
    try {
      zoom = zoomForDrag(
        upward,
        minZoom: _session.minZoom,
        maxZoom: _session.maxZoom,
        fullDistance: fullDistance,
      );
    } catch (e, stack) {
      state = state.copyWith(error: _describe('算不出變焦倍數', e, stack));
      return;
    }
    unawaited(_applyZoom(zoom));
  }

  // ── 狀態機 ────────────────────────────────────────────────

  /// 送一件事進狀態機，立刻更新狀態，再把要做的事做完。
  Future<void> _dispatch(RecordingEvent event) async {
    if (!ref.mounted) return;
    final (next, effects) = handleRecordingEvent(state.machine, event);
    state = state.copyWith(machine: next);
    await Future.wait([for (final effect in effects) _run(effect)]);
  }

  Future<void> _run(RecordingEffect effect) async {
    switch (effect) {
      case StartCamera():
        await _startRecording();
      case StopCamera():
        await _stopRecording();
      case StartLimitTimer():
        _startTimers();
      case CancelLimitTimer():
        _cancelTimers();
        state = state.copyWith(elapsed: Duration.zero);
      case SaveRecording(:final path, :final reason):
        await _save(path, reason);
      case SwitchCamera():
        await _switchLens();
      case ResetZoom():
        await _resetZoom();
      case ShowError(:final message):
        state = state.copyWith(error: message);
    }
  }

  // ── 計時 ─────────────────────────────────────────────────

  void _startTimers() {
    _cancelTimers();
    state = state.copyWith(elapsed: Duration.zero);
    _limitTimer = Timer(recordingLimit, () {
      unawaited(_dispatch(const TimeLimitReached()));
    });
    _tickTimer = Timer.periodic(_tickInterval, (_) {
      if (!ref.mounted) return;
      state = state.copyWith(elapsed: state.elapsed + _tickInterval);
    });
  }

  void _cancelTimers() {
    _limitTimer?.cancel();
    _tickTimer?.cancel();
    _limitTimer = null;
    _tickTimer = null;
  }

  // ── 相機動作 ─────────────────────────────────────────────

  Future<void> _startRecording() async {
    // 按下這一刻手機怎麼拿，整段就照這個方向（錄到一半轉手機不會變，跟手機內建相機一樣）。
    // 還沒收到感應器的角度、或讀不到感應器（拍攝頁會顯示錯誤）時當直拿。
    final orientation =
        ref.read(phoneOrientationProvider).value ??
        DeviceOrientation.portraitUp;
    try {
      await _session.startRecording(orientation);
    } catch (e, stack) {
      await _dispatch(CameraFailed(_describe('開始錄影失敗', e, stack)));
      return;
    }
    await _dispatch(const RecordingStarted());
  }

  Future<void> _stopRecording() async {
    final String path;
    try {
      path = await _session.stopRecording();
    } catch (e, stack) {
      await _dispatch(CameraFailed(_describe('停止錄影失敗', e, stack)));
      return;
    }
    await _dispatch(RecordingStopped(path));
  }

  Future<void> _switchLens() async {
    try {
      await _session.switchLens();
    } catch (e, stack) {
      await _dispatch(CameraFailed(_describe('切換鏡頭失敗', e, stack)));
      return;
    }
    if (!ref.mounted) return;
    state = state.copyWith(lens: _session.lens);
    await _dispatch(const CameraReady());
  }

  Future<void> _applyZoom(double zoom) async {
    try {
      await _session.setZoom(zoom);
    } catch (e, stack) {
      if (!ref.mounted) return;
      // 變焦失敗不該中斷錄影：只顯示錯誤
      state = state.copyWith(error: _describe('設定變焦失敗', e, stack));
      return;
    }
    if (!ref.mounted) return;
    state = state.copyWith(zoom: zoom);
  }

  Future<void> _resetZoom() async {
    try {
      await _session.resetZoom();
    } catch (e, stack) {
      if (!ref.mounted) return;
      state = state.copyWith(error: _describe('相機回 1 倍失敗', e, stack));
      return;
    }
    if (!ref.mounted) return;
    state = state.copyWith(
      zoom: _session.isOpen
          ? 1.0.clamp(_session.minZoom, _session.maxZoom)
          : 1.0,
    );
  }

  // ── 錄好的檔案 ───────────────────────────────────────────

  /// 搬進 `videos/` → 讀長度 → 太短就丟掉，夠長就加到時間軸最後面。
  /// 任何一步失敗都不留下沒人管的檔案，也不把錯誤藏起來。
  Future<void> _save(String path, StopReason reason) async {
    final keeper = ref.read(videoKeeperProvider);

    final String kept;
    try {
      kept = await keeper.keepRecording(path);
    } catch (e, stack) {
      // 還沒搬進來：原檔留在相機的快取區，下次開 app 會清掉
      await _dispatch(
        SaveFailed('${_describe('錄好的影片收不進 app 資料夾', e, stack)}\n錄影檔：$path'),
      );
      return;
    }
    if (!ref.mounted) return;

    final VideoInfo info;
    try {
      info = await readVideoInfo(ref.read(mediaRunnerProvider), kept);
    } catch (e, stack) {
      final problem = await keeper.release(kept);
      await _dispatch(
        SaveFailed(_withProblem(_describe('讀不了錄好的影片，已丟掉', e, stack), problem)),
      );
      return;
    }
    if (!ref.mounted) return;

    final Clip? clip;
    try {
      clip = recordedClip(kept, lengthInFrames: info.lengthInFrames);
    } catch (e, stack) {
      final problem = await keeper.release(kept);
      await _dispatch(
        SaveFailed(_withProblem(_describe('錄好的影片長度不能用', e, stack), problem)),
      );
      return;
    }

    if (clip == null) {
      final problem = await keeper.release(kept);
      if (!ref.mounted) return;
      state = state.copyWith(notice: '按住才會錄影（這段太短，沒有留下）');
      await _dispatch(
        problem == null ? const RecordingSaved() : SaveFailed(problem),
      );
      return;
    }

    try {
      await ref.read(timelineControllerProvider.notifier).append(clip);
    } catch (e, stack) {
      final problem = await keeper.release(kept);
      await _dispatch(
        SaveFailed(_withProblem(_describe('存進時間軸失敗，影片已丟掉', e, stack), problem)),
      );
      return;
    }
    if (!ref.mounted) return;

    state = state.copyWith(notice: _noticeFor(reason, clip));
    await _dispatch(const RecordingSaved());
  }

  String? _noticeFor(StopReason reason, Clip clip) => switch (reason) {
    StopReason.released => null,
    StopReason.timeLimit => '已錄滿 ${recordingLimit.inSeconds} 秒，這段已存下',
    StopReason.interrupted =>
      '錄影被中斷，已存下 ${frameToSeconds(clip.end - clip.start).toStringAsFixed(1)} 秒',
  };

  String _withProblem(String message, String? problem) =>
      problem == null ? message : '$message\n$problem';

  /// 把例外轉成給人看的完整訊息。自己丟的例外訊息本來就完整，不再附堆疊。
  String _describe(String what, Object error, StackTrace stack) {
    final known =
        error is CameraSessionException ||
        error is VideoKeepException ||
        error is MediaProbeException ||
        error is ClipException;
    return known ? '$what：$error' : '$what：$error\n$stack';
  }
}
