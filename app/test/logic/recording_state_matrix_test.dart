import 'package:app/logic/recording_state.dart';
import 'package:flutter_test/flutter_test.dart';

/// 完整表格：每一種狀態 × 每一種事件，都寫出預期結果，確保沒有漏掉的組合。
/// 「不理」代表狀態完全不變、也不做任何事。

RecordingState s(
  RecordingPhase phase, {
  int? pointer,
  StopReason? reason,
  bool cam = true,
  int? queued,
}) => RecordingState(
  phase: phase,
  pointer: pointer,
  stopReason: reason,
  cameraAvailable: cam,
  queuedPointer: queued,
);

const p = RecordingPhase.values;
final notReady = s(RecordingPhase.notReady, cam: false);
final ready = s(RecordingPhase.ready);
final switching = s(RecordingPhase.switching);
final starting = s(RecordingPhase.starting, pointer: 1);
final startingReleased = s(
  RecordingPhase.starting,
  pointer: 1,
  reason: StopReason.released,
);
final startingInterrupted = s(
  RecordingPhase.starting,
  pointer: 1,
  reason: StopReason.interrupted,
  cam: false,
);
final recording = s(RecordingPhase.recording, pointer: 1);
final stopping = s(
  RecordingPhase.stopping,
  pointer: 1,
  reason: StopReason.released,
);
final stoppingInterrupted = s(
  RecordingPhase.stopping,
  pointer: 1,
  reason: StopReason.interrupted,
  cam: false,
);
final saving = s(
  RecordingPhase.saving,
  pointer: 1,
  reason: StopReason.released,
);
final savingNoCamera = s(
  RecordingPhase.saving,
  pointer: 1,
  reason: StopReason.released,
  cam: false,
);

// 放開後還在收檔時，又有手指按下（第 2 根）：記住，收好就開始錄
final stoppingQueued = s(
  RecordingPhase.stopping,
  pointer: 1,
  reason: StopReason.released,
  queued: 2,
);
final savingQueued = s(
  RecordingPhase.saving,
  pointer: 1,
  reason: StopReason.released,
  queued: 2,
);

final states = <String, RecordingState>{
  '還沒準備好': notReady,
  '可以錄': ready,
  '切換中': switching,
  '開始中': starting,
  '開始中（已放開）': startingReleased,
  '開始中（已中斷）': startingInterrupted,
  '錄影中': recording,
  '停止中': stopping,
  '停止中（已中斷）': stoppingInterrupted,
  '收檔中': saving,
  '收檔中（相機被收走）': savingNoCamera,
  '停止中（又按下）': stoppingQueued,
  '收檔中（又按下）': savingQueued,
};

const events = <String, RecordingEvent>{
  '相機好了': CameraReady(),
  '第 1 根手指按下': Pressed(1),
  '第 2 根手指按下': Pressed(2),
  '第 3 根手指按下': Pressed(3),
  '第 1 根手指放開': Released(1),
  '第 2 根手指放開': Released(2),
  '相機回報開始錄': RecordingStarted(),
  '60 秒到': TimeLimitReached(),
  '中斷': Interrupted(),
  '相機回報停好': RecordingStopped('/c/a.mp4'),
  '收檔完成': RecordingSaved(),
  '收檔失敗': SaveFailed('搬不動'),
  '按切換鏡頭': SwitchRequested(),
  '相機出錯': CameraFailed('壞了'),
};

/// 預期結果：新狀態和要做的事（只比類型）；null = 不理。
typedef Expect = (RecordingState, List<Type>)?;

Map<String, Map<String, Expect>> table() => {
  '還沒準備好': {
    '相機好了': (ready, [ResetZoom]),
    '相機出錯': (notReady, [ShowError]),
  },
  '可以錄': {
    '第 1 根手指按下': (starting, [StartCamera]),
    '第 2 根手指按下': (s(RecordingPhase.starting, pointer: 2), [StartCamera]),
    '第 3 根手指按下': (s(RecordingPhase.starting, pointer: 3), [StartCamera]),
    '中斷': (notReady, []),
    '按切換鏡頭': (switching, [SwitchCamera]),
    '相機出錯': (notReady, [ShowError]),
  },
  '切換中': {
    '相機好了': (ready, [ResetZoom]),
    '中斷': (notReady, []),
    '相機出錯': (notReady, [ShowError]),
  },
  '開始中': {
    '第 1 根手指放開': (startingReleased, []),
    '相機回報開始錄': (recording, [StartLimitTimer]),
    '中斷': (startingInterrupted, []),
    '相機出錯': (notReady, [ShowError]),
  },
  '開始中（已放開）': {
    '相機回報開始錄': (stopping, [StopCamera]),
    '中斷': (startingInterrupted, []),
    '相機出錯': (notReady, [ShowError]),
  },
  '開始中（已中斷）': {
    '相機好了': (
      s(RecordingPhase.starting, pointer: 1, reason: StopReason.interrupted),
      [],
    ),
    '相機回報開始錄': (stoppingInterrupted, [StopCamera]),
    '相機出錯': (notReady, [ShowError]),
  },
  '錄影中': {
    '第 1 根手指放開': (stopping, [CancelLimitTimer, StopCamera]),
    '60 秒到': (
      s(RecordingPhase.stopping, pointer: 1, reason: StopReason.timeLimit),
      [CancelLimitTimer, StopCamera],
    ),
    '中斷': (stoppingInterrupted, [CancelLimitTimer, StopCamera]),
    '相機出錯': (notReady, [CancelLimitTimer, ShowError]),
  },
  '停止中': {
    '第 2 根手指按下': (stoppingQueued, []),
    '第 3 根手指按下': (
      s(
        RecordingPhase.stopping,
        pointer: 1,
        reason: StopReason.released,
        queued: 3,
      ),
      [],
    ),
    '中斷': (
      s(
        RecordingPhase.stopping,
        pointer: 1,
        reason: StopReason.released,
        cam: false,
      ),
      [],
    ),
    '相機回報停好': (saving, [SaveRecording]),
    '相機出錯': (notReady, [ShowError]),
  },
  '停止中（已中斷）': {
    '相機好了': (
      s(RecordingPhase.stopping, pointer: 1, reason: StopReason.interrupted),
      [],
    ),
    '相機回報停好': (
      s(
        RecordingPhase.saving,
        pointer: 1,
        reason: StopReason.interrupted,
        cam: false,
      ),
      [SaveRecording],
    ),
    '相機出錯': (notReady, [ShowError]),
  },
  '收檔中': {
    '第 2 根手指按下': (savingQueued, []),
    '第 3 根手指按下': (
      s(
        RecordingPhase.saving,
        pointer: 1,
        reason: StopReason.released,
        queued: 3,
      ),
      [],
    ),
    '中斷': (savingNoCamera, []),
    '收檔完成': (ready, [ResetZoom]),
    '收檔失敗': (ready, [ShowError, ResetZoom]),
    '相機出錯': (savingNoCamera, [ShowError]),
  },
  '收檔中（相機被收走）': {
    '相機好了': (saving, []),
    '收檔完成': (notReady, []),
    '收檔失敗': (notReady, [ShowError]),
    '相機出錯': (savingNoCamera, [ShowError]),
  },
  '停止中（又按下）': {
    '第 2 根手指放開': (stopping, []),
    // 被收走相機就不會再開始錄：忘掉這次按下
    '中斷': (
      s(
        RecordingPhase.stopping,
        pointer: 1,
        reason: StopReason.released,
        cam: false,
      ),
      [],
    ),
    '相機回報停好': (savingQueued, [SaveRecording]),
    '相機出錯': (notReady, [ShowError]),
  },
  '收檔中（又按下）': {
    '第 2 根手指放開': (saving, []),
    '中斷': (savingNoCamera, []),
    // 回 1 倍先送、再開始錄（每段都從 1 倍開始）
    '收檔完成': (s(RecordingPhase.starting, pointer: 2), [ResetZoom, StartCamera]),
    // 上一段的錯誤照樣顯示，新的一段照樣開始錄
    '收檔失敗': (
      s(RecordingPhase.starting, pointer: 2),
      [ShowError, ResetZoom, StartCamera],
    ),
    '相機出錯': (savingNoCamera, [ShowError]),
  },
};

void main() {
  test('表格涵蓋所有階段', () {
    expect(
      states.values.map((e) => e.phase).toSet(),
      RecordingPhase.values.toSet(),
    );
    expect(p, hasLength(7));
  });

  final expected = table();
  for (final MapEntry(key: stateName, value: state) in states.entries) {
    for (final MapEntry(key: eventName, value: event) in events.entries) {
      final Expect want = expected[stateName]![eventName];
      test(
        '$stateName × $eventName → ${want == null ? '不理' : want.$1.phase.name}',
        () {
          final (next, effects) = handleRecordingEvent(state, event);
          final (wantState, wantEffects) = want ?? (state, const <Type>[]);
          expect(next.phase, wantState.phase, reason: 'phase');
          expect(next.pointer, wantState.pointer, reason: 'pointer');
          expect(next.stopReason, wantState.stopReason, reason: 'stopReason');
          expect(
            next.queuedPointer,
            wantState.queuedPointer,
            reason: 'queuedPointer',
          );
          expect(
            next.cameraAvailable,
            wantState.cameraAvailable,
            reason: 'cameraAvailable',
          );
          expect(effects.map((e) => e.runtimeType).toList(), wantEffects);
        },
      );
    }
  }

  test('存檔時帶著正確的路徑和停止原因（三種原因都要對）', () {
    for (final reason in StopReason.values) {
      final (_, effects) = handleRecordingEvent(
        s(RecordingPhase.stopping, pointer: 1, reason: reason),
        const RecordingStopped('/c/x y.mp4'),
      );
      final save = effects.whereType<SaveRecording>().single;
      expect(save.path, '/c/x y.mp4');
      expect(save.reason, reason);
    }
  });

  test('錯誤訊息原樣傳出去（含換行），不截短', () {
    final long = '第一行\n第二行\n${'很長' * 500}';
    for (final state in [ready, recording, saving]) {
      final (_, effects) = handleRecordingEvent(state, CameraFailed(long));
      expect(effects.whereType<ShowError>().single.message, long);
    }
    final (_, effects) = handleRecordingEvent(saving, SaveFailed(long));
    expect(effects.whereType<ShowError>().single.message, long);
  });

  test('每次回到「可以錄」都會叫相機回 1 倍（放開、時間到、中斷回來、切換鏡頭後）', () {
    (RecordingState, List<Type>) go(
      RecordingState from,
      List<RecordingEvent> evs,
    ) {
      var st = from;
      final all = <Type>[];
      for (final e in evs) {
        final (n, fx) = handleRecordingEvent(st, e);
        st = n;
        all.addAll(fx.map((f) => f.runtimeType));
      }
      return (st, all);
    }

    const save = [RecordingStopped('/c/a.mp4'), RecordingSaved()];
    for (final path in <List<RecordingEvent>>[
      [const Released(1), ...save],
      [const TimeLimitReached(), ...save],
      [const Interrupted(), const CameraReady(), ...save],
      [const Interrupted(), ...save, const CameraReady()],
    ]) {
      final (end, fx) = go(recording, path);
      expect(end.phase, RecordingPhase.ready, reason: '$path');
      expect(fx.last, ResetZoom, reason: '$path');
    }
    final (end, fx) = go(ready, const [SwitchRequested(), CameraReady()]);
    expect(end.phase, RecordingPhase.ready);
    expect(fx.last, ResetZoom);
  });
}
