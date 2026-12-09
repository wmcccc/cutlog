import 'package:app/logic/recording_state.dart';
import 'package:flutter_test/flutter_test.dart';

/// 從 [from] 依序送事件，回傳最後的狀態和「所有」要做的事。
(RecordingState, List<Type>) run(
  List<RecordingEvent> events, {
  RecordingState from = const RecordingState(),
}) {
  var state = from;
  final effects = <Type>[];
  for (final event in events) {
    final (next, todo) = handleRecordingEvent(state, event);
    state = next;
    effects.addAll(todo.map((e) => e.runtimeType));
  }
  return (state, effects);
}

/// 走到某個階段需要的事件。
const ready = <RecordingEvent>[CameraReady()];
const starting = <RecordingEvent>[...ready, Pressed(1)];
const recording = <RecordingEvent>[...starting, RecordingStarted()];
const stopping = <RecordingEvent>[...recording, Released(1)];
const saving = <RecordingEvent>[...stopping, RecordingStopped('/c/a.mp4')];

RecordingState at(List<RecordingEvent> events) => run(events).$1;

/// 在 [before] 之後再送 [event]：回傳新狀態和這一步要做的事。
(RecordingState, List<RecordingEffect>) step(
  List<RecordingEvent> before,
  RecordingEvent event,
) => handleRecordingEvent(at(before), event);

List<Type> types(List<RecordingEffect> effects) =>
    effects.map((e) => e.runtimeType).toList();

/// 這件事完全沒有作用。
void expectIgnored(List<RecordingEvent> before, RecordingEvent event) {
  final old = at(before);
  final (next, effects) = handleRecordingEvent(old, event);
  expect(next.phase, old.phase, reason: '$event');
  expect(next.pointer, old.pointer, reason: '$event');
  expect(next.stopReason, old.stopReason, reason: '$event');
  expect(next.cameraAvailable, old.cameraAvailable, reason: '$event');
  expect(effects, isEmpty, reason: '$event');
}

void main() {
  group('一般流程', () {
    test('一開始是還沒準備好', () {
      expect(const RecordingState().phase, RecordingPhase.notReady);
    });

    test('相機好了 → 可以錄', () {
      expect(at(ready).phase, RecordingPhase.ready);
    });

    test('按下 → 開始中，叫相機開始錄', () {
      final (state, effects) = step(ready, const Pressed(1));
      expect(state.phase, RecordingPhase.starting);
      expect(types(effects), [StartCamera]);
    });

    test('相機回報開始錄了 → 錄影中，從這時開始算 60 秒', () {
      final (state, effects) = step(starting, const RecordingStarted());
      expect(state.phase, RecordingPhase.recording);
      expect(types(effects), [StartLimitTimer]);
    });

    test('放開 → 停止中，停相機、取消計時', () {
      final (state, effects) = step(recording, const Released(1));
      expect(state.phase, RecordingPhase.stopping);
      expect(state.stopReason, StopReason.released);
      expect(types(effects), [CancelLimitTimer, StopCamera]);
    });

    test('拿到檔案 → 收檔中，存檔', () {
      final (state, effects) = step(
        stopping,
        const RecordingStopped('/c/a.mp4'),
      );
      expect(state.phase, RecordingPhase.saving);
      expect(types(effects), [SaveRecording]);
      final save = effects.first as SaveRecording;
      expect(save.path, '/c/a.mp4');
      expect(save.reason, StopReason.released);
    });

    test('收檔完 → 可以錄、變焦回 1 倍，可以再錄下一段', () {
      final (state, done) = step(saving, const RecordingSaved());
      expect(types(done), [ResetZoom]);
      expect(state.phase, RecordingPhase.ready);
      expect(state.pointer, isNull);
      expect(state.stopReason, isNull);
      final (again, effects) = handleRecordingEvent(state, const Pressed(2));
      expect(again.phase, RecordingPhase.starting);
      expect(types(effects), [StartCamera]);
    });

    test('單段上限是 60 秒', () {
      expect(recordingLimit, const Duration(seconds: 60));
    });
  });

  group('手指的時序', () {
    test('還沒真的開始錄就放開：記下來，一開始錄就馬上停', () {
      final (waiting, none) = step(starting, const Released(1));
      expect(waiting.phase, RecordingPhase.starting);
      expect(none, isEmpty);
      final (state, effects) = handleRecordingEvent(
        waiting,
        const RecordingStarted(),
      );
      expect(state.phase, RecordingPhase.stopping);
      expect(state.stopReason, StopReason.released);
      expect(types(effects), [StopCamera]);
    });

    test('第二根手指按下：不理它', () {
      for (final before in [starting, recording]) {
        expectIgnored(before, const Pressed(2));
      }
    });

    test('第二根手指放開：不能停掉第一根手指的錄影', () {
      for (final before in [starting, recording]) {
        expectIgnored(before, const Released(2));
      }
    });

    test('停止中、收檔中又按下：不理（要放開再按）', () {
      expectIgnored(stopping, const Pressed(2));
      expectIgnored(saving, const Pressed(2));
    });

    // 2026-12-09 規則改了（使用者選 A）：以前收檔中按下直接丟掉
    test('收檔中按下、收好時還按著：開始錄下一段；之後放開照常停', () {
      final (state, effects) = run([
        ...saving,
        const Pressed(2),
        const RecordingSaved(),
        const Released(2),
      ]);
      expect(effects.where((t) => t == StartCamera), hasLength(2));
      expect(state.phase, RecordingPhase.starting);
      expect(state.stopReason, StopReason.released, reason: '一開始錄就馬上停');
      final (end, more) = run([
        ...saving,
        const Pressed(2),
        const RecordingSaved(),
        const Released(2),
        const RecordingStarted(),
      ]);
      expect(end.phase, RecordingPhase.stopping);
      expect(more.where((t) => t == StopCamera), hasLength(2));
    });

    test('收檔中按下、收好前就放開：不開始錄', () {
      final (state, effects) = run([
        ...saving,
        const Pressed(2),
        const Released(2),
        const RecordingSaved(),
      ]);
      expect(state.phase, RecordingPhase.ready);
      expect(effects.where((t) => t == StartCamera), hasLength(1));
    });

    test('收檔中兩根手指先後按下：只記第一根；第一根放開後第二根不會補上', () {
      final (state, effects) = run([
        ...saving,
        const Pressed(2),
        const Pressed(3),
        const Released(2),
        const RecordingSaved(),
      ]);
      expect(state.phase, RecordingPhase.ready);
      expect(effects.where((t) => t == StartCamera), hasLength(1));
    });

    test('60 秒到自動停、手指還按著時另一根按下：收好就用那根開始錄', () {
      final (state, _) = run([
        ...ready,
        const Pressed(1),
        const RecordingStarted(),
        const TimeLimitReached(),
        const Pressed(2),
        const Released(1),
        const RecordingStopped('/c/a.mp4'),
        const RecordingSaved(),
      ]);
      expect(state.phase, RecordingPhase.starting);
      expect(state.pointer, 2);
    });

    test('連按很多次，相機只被叫開始一次、停一次', () {
      final (_, effects) = run([
        ...ready,
        const Pressed(1),
        const Released(1),
        const Pressed(1),
        const Released(1),
        const Pressed(1),
        const RecordingStarted(),
        const Released(1),
      ]);
      expect(effects.where((t) => t == StartCamera), hasLength(1));
      expect(effects.where((t) => t == StopCamera), hasLength(1));
    });

    test('相機還沒好就按：不理', () {
      expectIgnored(const [], const Pressed(1));
      expectIgnored(const [], const Released(1));
    });
  });

  group('60 秒到', () {
    test('停下來，原因是時間到', () {
      final (state, effects) = step(recording, const TimeLimitReached());
      expect(state.phase, RecordingPhase.stopping);
      expect(state.stopReason, StopReason.timeLimit);
      expect(types(effects), [CancelLimitTimer, StopCamera]);
    });

    test('時間到之後才放開：不會停第二次，原因仍是時間到', () {
      expectIgnored([
        ...recording,
        const TimeLimitReached(),
      ], const Released(1));
    });

    test('放開的同一瞬間時間到：不會停第二次', () {
      expectIgnored(stopping, const TimeLimitReached());
    });

    test('時間到、存完之後手指還按著：不會自己接著錄', () {
      final (state, effects) = run([
        ...recording,
        const TimeLimitReached(),
        const RecordingStopped('/c/a.mp4'),
        const RecordingSaved(),
      ]);
      expect(state.phase, RecordingPhase.ready);
      expect(effects.where((t) => t == StartCamera), hasLength(1));
    });

    test('不在錄影中收到時間到（過期的計時器）：不理', () {
      for (final before in [ready, starting, saving]) {
        expectIgnored(before, const TimeLimitReached());
      }
    });
  });

  group('被中斷', () {
    test('可以錄時中斷 → 還沒準備好', () {
      expect(
        at([...ready, const Interrupted()]).phase,
        RecordingPhase.notReady,
      );
    });

    test('錄影中中斷：停止並收檔，收完是還沒準備好', () {
      final (state, effects) = step(recording, const Interrupted());
      expect(state.phase, RecordingPhase.stopping);
      expect(state.stopReason, StopReason.interrupted);
      expect(types(effects), [CancelLimitTimer, StopCamera]);

      final (saving, todo) = handleRecordingEvent(
        state,
        const RecordingStopped('/c/a.mp4'),
      );
      // 相機已經被收走，不去動變焦
      expect(types(todo), [SaveRecording]);
      expect((todo.single as SaveRecording).reason, StopReason.interrupted);
      final (done, _) = handleRecordingEvent(saving, const RecordingSaved());
      expect(done.phase, RecordingPhase.notReady);
    });

    test('開始中中斷：一開始錄就馬上停', () {
      final (state, effects) = run([
        ...starting,
        const Interrupted(),
        const RecordingStarted(),
      ]);
      expect(state.phase, RecordingPhase.stopping);
      expect(state.stopReason, StopReason.interrupted);
      expect(effects.where((t) => t == StopCamera), hasLength(1));
      expect(effects, isNot(contains(StartLimitTimer)));
    });

    test('開始中先放開再中斷：算中斷', () {
      final state = at([...starting, const Released(1), const Interrupted()]);
      expect(state.stopReason, StopReason.interrupted);
    });

    test('開始中先中斷再放開：還是算中斷', () {
      final state = at([...starting, const Interrupted(), const Released(1)]);
      expect(state.stopReason, StopReason.interrupted);
    });

    test('停止中、收檔中中斷：照常收完，原因不變，收完是還沒準備好', () {
      for (final before in [stopping, saving]) {
        final (state, effects) = step(before, const Interrupted());
        expect(state.phase, at(before).phase);
        expect(state.stopReason, StopReason.released);
        expect(state.cameraAvailable, isFalse);
        expect(effects, isEmpty);
      }
      final done = at([...saving, const Interrupted(), const RecordingSaved()]);
      expect(done.phase, RecordingPhase.notReady);
    });

    test('收檔還沒做完就回到前景：收完直接可以錄', () {
      final done = at([
        ...saving,
        const Interrupted(),
        const CameraReady(),
        const RecordingSaved(),
      ]);
      expect(done.phase, RecordingPhase.ready);
    });

    test('收檔中回到前景：不會打斷收檔', () {
      final (state, effects) = step([
        ...saving,
        const Interrupted(),
      ], const CameraReady());
      expect(state.phase, RecordingPhase.saving);
      expect(effects, isEmpty);
    });

    test('開始中中斷、還沒開始錄就回到前景：收完要能再錄，不能卡住', () {
      final done = at([
        ...starting,
        const Interrupted(),
        const CameraReady(),
        const RecordingStarted(),
        const RecordingStopped('/c/a.mp4'),
        const RecordingSaved(),
      ]);
      expect(done.phase, RecordingPhase.ready);
    });

    test('切換鏡頭中中斷 → 還沒準備好', () {
      final state = at([
        ...ready,
        const SwitchRequested(),
        const Interrupted(),
      ]);
      expect(state.phase, RecordingPhase.notReady);
    });
  });

  group('切換鏡頭', () {
    test('可以錄時切換 → 切換中，切好回到可以錄', () {
      final (state, effects) = step(ready, const SwitchRequested());
      expect(state.phase, RecordingPhase.switching);
      expect(types(effects), [SwitchCamera]);
      final (done, _) = handleRecordingEvent(state, const CameraReady());
      expect(done.phase, RecordingPhase.ready);
    });

    test('只有「可以錄」時切換鈕能按', () {
      expect(at(ready).canSwitchCamera, isTrue);
      for (final before in [
        <RecordingEvent>[],
        starting,
        recording,
        stopping,
        saving,
        [...ready, const SwitchRequested()],
      ]) {
        expect(at(before).canSwitchCamera, isFalse);
      }
    });

    test('其他階段按切換：不理（含連按）', () {
      for (final before in [
        <RecordingEvent>[],
        starting,
        recording,
        stopping,
        saving,
        [...ready, const SwitchRequested()],
      ]) {
        expectIgnored(before, const SwitchRequested());
      }
    });

    test('切換還沒做完就按錄影：不理', () {
      expectIgnored([...ready, const SwitchRequested()], const Pressed(1));
    });
  });

  group('出錯', () {
    test('開相機、切換、開始、錄影中、停止出錯：顯示完整訊息，回到還沒準備好', () {
      for (final before in [
        <RecordingEvent>[],
        ready,
        [...ready, const SwitchRequested()],
        starting,
        recording,
        stopping,
      ]) {
        final (state, effects) = step(before, const CameraFailed('壞了\n第二行'));
        expect(state.phase, RecordingPhase.notReady);
        expect(state.pointer, isNull);
        expect(state.stopReason, isNull);
        expect(effects.whereType<ShowError>().single.message, '壞了\n第二行');
        expect(
          effects.whereType<CancelLimitTimer>(),
          hasLength(before == recording ? 1 : 0),
        );
      }
    });

    test('收檔中相機出錯：不打斷收檔，但收完是還沒準備好', () {
      final (state, effects) = step(saving, const CameraFailed('x'));
      expect(state.phase, RecordingPhase.saving);
      expect(types(effects), [ShowError]);
      final (done, _) = handleRecordingEvent(state, const RecordingSaved());
      expect(done.phase, RecordingPhase.notReady);
    });

    test('收檔失敗：顯示完整訊息，相機還在就可以再錄（變焦回 1 倍）', () {
      final (state, effects) = step(saving, const SaveFailed('搬不動'));
      expect(state.phase, RecordingPhase.ready);
      expect(effects.whereType<ShowError>().single.message, '搬不動');
      expect(types(effects), [ShowError, ResetZoom]);
    });
  });

  group('過期的回報', () {
    test('沒在等的時候收到相機回報：不理', () {
      for (final before in [ready, recording, saving]) {
        expectIgnored(before, const RecordingStarted());
      }
      for (final before in [ready, starting, recording, saving]) {
        expectIgnored(before, const RecordingStopped('/c/late.mp4'));
      }
      for (final before in [ready, starting, recording, stopping]) {
        expectIgnored(before, const RecordingSaved());
        expectIgnored(before, const SaveFailed('x'));
      }
    });
  });
}
