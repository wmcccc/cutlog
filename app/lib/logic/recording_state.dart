/// 錄影鈕的狀態機：目前在哪一步、收到一件事之後要變成怎樣、要叫相機做什麼。
/// 這裡不碰相機和畫面，只做判斷，所以能在電腦上把各種時序測完。
library;

enum RecordingPhase {
  notReady,
  ready,
  switching,
  starting,
  recording,
  stopping,
  saving,
}

/// 為什麼停止。
enum StopReason { released, timeLimit, interrupted }

class RecordingState {
  const RecordingState({
    this.phase = RecordingPhase.notReady,
    this.pointer,
    this.stopReason,
    this.cameraAvailable = false,
    this.queuedPointer,
  });

  final RecordingPhase phase;

  /// 開始這次錄影的那根手指。
  final int? pointer;

  /// 停止的原因；「開始中」就有值，代表一開始錄就要馬上停。
  final StopReason? stopReason;

  /// 相機現在能不能用（中斷時會被收走，但手上的檔案還要收完）。
  final bool cameraAvailable;

  /// 上一段還在停止、收檔時又按下的手指：收好檔還按著就開始錄下一段，
  /// 先放開就忘掉（手機實測收檔約 0.2 秒，這時按下以前會被丟掉）。
  final int? queuedPointer;

  /// 切換鏡頭鈕能不能按。
  bool get canSwitchCamera => phase == RecordingPhase.ready;
}

/// 發生的事。
sealed class RecordingEvent {
  const RecordingEvent();
}

class CameraReady extends RecordingEvent {
  const CameraReady();
}

class Pressed extends RecordingEvent {
  const Pressed(this.pointer);
  final int pointer;
}

/// 手指離開螢幕，或被系統取消。
class Released extends RecordingEvent {
  const Released(this.pointer);
  final int pointer;
}

class RecordingStarted extends RecordingEvent {
  const RecordingStarted();
}

class TimeLimitReached extends RecordingEvent {
  const TimeLimitReached();
}

/// 來電、切到背景、關螢幕：相機要被收走了。
class Interrupted extends RecordingEvent {
  const Interrupted();
}

class RecordingStopped extends RecordingEvent {
  const RecordingStopped(this.path);
  final String path;
}

class RecordingSaved extends RecordingEvent {
  const RecordingSaved();
}

class SaveFailed extends RecordingEvent {
  const SaveFailed(this.message);
  final String message;
}

class SwitchRequested extends RecordingEvent {
  const SwitchRequested();
}

/// 開相機、開始錄、停止、切換鏡頭任一步出錯。
class CameraFailed extends RecordingEvent {
  const CameraFailed(this.message);
  final String message;
}

/// 要叫外面做的事。
sealed class RecordingEffect {
  const RecordingEffect();
}

class StartCamera extends RecordingEffect {
  const StartCamera();
}

class StopCamera extends RecordingEffect {
  const StopCamera();
}

class StartLimitTimer extends RecordingEffect {
  const StartLimitTimer();
}

class CancelLimitTimer extends RecordingEffect {
  const CancelLimitTimer();
}

class SaveRecording extends RecordingEffect {
  const SaveRecording(this.path, this.reason);
  final String path;
  final StopReason reason;
}

class SwitchCamera extends RecordingEffect {
  const SwitchCamera();
}

class ResetZoom extends RecordingEffect {
  const ResetZoom();
}

class ShowError extends RecordingEffect {
  const ShowError(this.message);
  final String message;
}

/// 單段最長錄多久。
const Duration recordingLimit = Duration(seconds: 60);

/// 送一件事進狀態機，回傳新狀態和要做的事。跟現在階段無關的事（過期的回報、
/// 多出來的手指）原樣回傳，什麼都不做。
(RecordingState, List<RecordingEffect>) handleRecordingEvent(
  RecordingState state,
  RecordingEvent event,
) {
  final phase = state.phase;
  (RecordingState, List<RecordingEffect>) ignore() => (state, const []);
  RecordingState idle({required bool camera}) => RecordingState(
    phase: camera ? RecordingPhase.ready : RecordingPhase.notReady,
    cameraAvailable: camera,
  );
  RecordingState to(
    RecordingPhase next, {
    StopReason? reason,
    bool? camera,
    int? queued,
    bool forgetQueued = false,
  }) {
    final cameraAvailable = camera ?? state.cameraAvailable;
    return RecordingState(
      phase: next,
      pointer: state.pointer,
      stopReason: reason ?? state.stopReason,
      cameraAvailable: cameraAvailable,
      // 相機被收走就不會再開始錄：一起忘掉
      queuedPointer: forgetQueued || !cameraAvailable
          ? null
          : queued ?? state.queuedPointer,
    );
  }

  /// 收好檔之後：有手指在等就直接開始錄下一段，不然回到可以錄。
  /// 兩種都先叫相機回 1 倍（每段都從 1 倍開始）。
  (RecordingState, List<RecordingEffect>) afterSave(
    List<RecordingEffect> before,
  ) {
    final queued = state.queuedPointer;
    if (state.cameraAvailable && queued != null) {
      return (
        RecordingState(
          phase: RecordingPhase.starting,
          pointer: queued,
          cameraAvailable: true,
        ),
        [...before, const ResetZoom(), const StartCamera()],
      );
    }
    return (
      idle(camera: state.cameraAvailable),
      [...before, if (state.cameraAvailable) const ResetZoom()],
    );
  }

  switch (event) {
    case CameraReady():
      return switch (phase) {
        RecordingPhase.notReady ||
        RecordingPhase.switching => (idle(camera: true), const [ResetZoom()]),
        // 手上這段還沒做完就回到前景：只記下相機回來了
        RecordingPhase.starting ||
        RecordingPhase.stopping ||
        RecordingPhase.saving => (to(phase, camera: true), const []),
        _ => ignore(),
      };

    case Pressed(:final pointer):
      // 上一段還在收：記住這根手指（已經有一根在等、相機被收走就不理）
      if ((phase == RecordingPhase.stopping ||
              phase == RecordingPhase.saving) &&
          state.cameraAvailable &&
          state.queuedPointer == null &&
          pointer != state.pointer) {
        return (to(phase, queued: pointer), const []);
      }
      if (phase != RecordingPhase.ready) return ignore();
      return (
        RecordingState(
          phase: RecordingPhase.starting,
          pointer: pointer,
          cameraAvailable: true,
        ),
        const [StartCamera()],
      );

    case Released(:final pointer):
      // 等著錄的手指還沒等到就放開：忘掉
      if (pointer == state.queuedPointer) {
        return (to(phase, forgetQueued: true), const []);
      }
      if (pointer != state.pointer) return ignore();
      if (phase == RecordingPhase.starting && state.stopReason == null) {
        return (to(phase, reason: StopReason.released), const []);
      }
      if (phase == RecordingPhase.recording) {
        return (
          to(RecordingPhase.stopping, reason: StopReason.released),
          const [CancelLimitTimer(), StopCamera()],
        );
      }
      return ignore();

    case RecordingStarted():
      if (phase != RecordingPhase.starting) return ignore();
      // 開始中就已經放開或被中斷：馬上停
      if (state.stopReason != null) {
        return (to(RecordingPhase.stopping), const [StopCamera()]);
      }
      return (to(RecordingPhase.recording), const [StartLimitTimer()]);

    case TimeLimitReached():
      if (phase != RecordingPhase.recording) return ignore();
      return (
        to(RecordingPhase.stopping, reason: StopReason.timeLimit),
        const [CancelLimitTimer(), StopCamera()],
      );

    case Interrupted():
      return switch (phase) {
        RecordingPhase.notReady => ignore(),
        RecordingPhase.ready ||
        RecordingPhase.switching => (idle(camera: false), const []),
        RecordingPhase.starting => (
          to(phase, reason: StopReason.interrupted, camera: false),
          const [],
        ),
        RecordingPhase.recording => (
          to(
            RecordingPhase.stopping,
            reason: StopReason.interrupted,
            camera: false,
          ),
          const [CancelLimitTimer(), StopCamera()],
        ),
        RecordingPhase.stopping ||
        RecordingPhase.saving => (to(phase, camera: false), const []),
      };

    case RecordingStopped(:final path):
      if (phase != RecordingPhase.stopping) return ignore();
      return (
        to(RecordingPhase.saving),
        [SaveRecording(path, state.stopReason!)],
      );

    // 每次回到「可以錄」都叫相機回 1 倍（每段都從 1 倍開始），
    // 不靠「新開的相機剛好是 1 倍」這種假設
    case RecordingSaved():
      if (phase != RecordingPhase.saving) return ignore();
      return afterSave(const []);

    case SaveFailed(:final message):
      if (phase != RecordingPhase.saving) return ignore();
      return afterSave([ShowError(message)]);

    case SwitchRequested():
      if (!state.canSwitchCamera) return ignore();
      return (to(RecordingPhase.switching), const [SwitchCamera()]);

    case CameraFailed(:final message):
      // 檔案已經到手的話，照常收完
      if (phase == RecordingPhase.saving) {
        return (to(phase, camera: false), [ShowError(message)]);
      }
      return (
        idle(camera: false),
        [
          if (phase == RecordingPhase.recording) const CancelLimitTimer(),
          ShowError(message),
        ],
      );
  }
}
