import 'dart:async';

import 'package:app/logic/clip.dart';
import 'package:app/logic/timeline_json.dart';
import 'package:app/logic/recording_state.dart';
import 'package:app/media/camera_device.dart';
import 'package:app/media/camera_session.dart';
import 'package:app/ui/import_controller.dart';
import 'package:app/ui/phone_orientation.dart';
import 'package:app/ui/recording_controller.dart';
import 'package:app/ui/timeline_controller.dart';
import 'package:flutter/services.dart' show DeviceOrientation;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../media/fake_camera_device.dart';
import '../media/fake_media_runner.dart';
import '../media/fake_phone_orientation.dart';
import 'fake_trim.dart';

const keptPath = '/videos/rec_1.mp4';

/// 一組假的零件，加上一個接好它們的容器。
class Rig {
  Rig({String duration = '3.000000'}) : probeDuration = duration {
    keeper.rename = (_) => keptPath;
    container = ProviderContainer.test(
      overrides: [
        ...trimOverrides(
          store: store,
          keeper: keeper,
          orientation: orientation,
        ),
        mediaRunnerProvider.overrideWithValue(runner),
        cameraSessionProvider.overrideWithValue(CameraSession(camera)),
      ],
    );
  }

  final camera = FakeCameraDevice();
  final orientation = FakePhoneOrientation();
  final store = FakeTimelineStore();
  final keeper = FakeVideoKeeper();

  /// ffprobe 回報的影像長度（秒）；每次讀都用當時的值。
  String probeDuration;

  /// true 時 ffprobe 回報「沒有影像串流」。
  bool probeNoVideo = false;

  late final runner = FakeMediaRunner(
    onFfmpeg: (args, control) async => throw StateError('不該執行 FFmpeg'),
    onProbe: (args) => okResult(
      args,
      probeJson(duration: probeDuration, video: !probeNoVideo),
    ),
  );
  late final ProviderContainer container;

  RecordingUiState get state => container.read(recordingControllerProvider);
  RecordingController get controller =>
      container.read(recordingControllerProvider.notifier);

  Future<void> open() async {
    await controller.openCamera();
    await pumpEventQueue();
  }

  Future<void> press([int pointer = 1]) async {
    controller.press(pointer);
    await pumpEventQueue();
  }

  Future<void> release([int pointer = 1]) async {
    controller.release(pointer);
    await pumpEventQueue();
  }

  /// 開相機、按住、放開，一整段做完。
  Future<void> record() async {
    await open();
    await press();
    await release();
  }

  Clip get lastClip => store.stored!.last;
}

void expectError(RecordingUiState state, List<String> keywords) {
  expect(state.error, isNotNull, reason: '應該顯示錯誤');
  for (final keyword in keywords) {
    expect(state.error, contains(keyword));
  }
}

void main() {
  group('A. 開相機', () {
    test('1. 一開始：沒開相機、沒訊息、1 倍', () {
      final r = Rig();
      expect(r.state.phase, RecordingPhase.notReady);
      expect(r.state.error, isNull);
      expect(r.state.notice, isNull);
      expect(r.state.zoom, 1.0);
      expect(r.state.elapsed, Duration.zero);
      expect(r.camera.calls, isEmpty);
    });

    test('2. 開相機成功 → 可以錄；叫相機回 1 倍', () async {
      final r = Rig();
      await r.open();
      expect(r.state.phase, RecordingPhase.ready);
      expect(r.state.lens, CameraLens.back);
      expect(r.camera.calls, contains('open back'));
      expect(r.camera.calls, contains('zoom 1.0'));
    });

    test('3. 兩個鏡頭都有 → 可以切換；只有一個 → 不能切換', () async {
      final both = Rig();
      await both.open();
      expect(both.state.canSwitchCamera, isTrue);

      final single = Rig();
      single.camera.available = {CameraLens.back};
      await single.open();
      expect(single.state.phase, RecordingPhase.ready);
      expect(single.state.canSwitchCamera, isFalse);
    });

    test('4. 手機找不到任何相機 → 顯示完整錯誤、不能錄', () async {
      final r = Rig();
      r.camera.available = {};
      await r.open();
      expectError(r.state, ['找不到任何相機']);
      expect(r.state.phase, RecordingPhase.notReady);
    });

    test('5. 開相機失敗（例：沒權限）→ 錯誤訊息完整；再開一次可以恢復', () async {
      final r = Rig();
      r.camera.errors['open back'] = Exception('CameraAccessDenied 沒有相機權限');
      await r.open();
      expectError(r.state, ['CameraAccessDenied', '沒有相機權限']);
      expect(r.state.phase, RecordingPhase.notReady);

      r.camera.errors.remove('open back');
      await r.open();
      expect(r.state.phase, RecordingPhase.ready);
      expect(r.state.error, isNull, reason: '開成功後舊的錯誤要清掉');
    });

    test('6. 還沒開好就按錄影鈕 → 什麼都不做', () async {
      final r = Rig();
      await r.press();
      expect(r.state.phase, RecordingPhase.notReady);
      expect(r.camera.calls, isNot(contains('start')));
    });
  });

  group('B. 錄一段', () {
    test('7. 按下 → 錄影中；放開 → 存進時間軸、回到可以錄', () async {
      final r = Rig(); // 3 秒 = 180 格
      await r.open();
      await r.press();
      expect(r.state.phase, RecordingPhase.recording);
      await r.release();

      expect(r.state.phase, RecordingPhase.ready);
      expect(r.state.error, isNull);
      expect(r.camera.calls, containsAllInOrder(['start', 'stop']));
      expect(r.keeper.kept, ['/cache/REC1.mp4']);
      expect(r.store.stored, hasLength(1));
      expect(r.lastClip.file, keptPath);
      expect(r.lastClip.start, 0);
      expect(r.lastClip.end, 180);
    });

    test('8. 長度不是整格：2.5 秒 → 150 格；60.024fps 的 1.1 秒 → 66 格', () async {
      final a = Rig(duration: '2.500000');
      await a.record();
      expect(a.lastClip.end, 150);

      final b = Rig(duration: '1.100000');
      await b.record();
      expect(b.lastClip.end, 66);
    });

    test('9. 時間軸原本有片段 → 新的加在最後面，舊的不動', () async {
      final r = Rig();
      r.store.stored = const [
        Clip(file: '/videos/video_old.mp4', start: 5, end: 99),
      ];
      await r.record();
      expect(r.store.stored, hasLength(2));
      expect(r.store.stored!.first.file, '/videos/video_old.mp4');
      expect(r.store.stored!.first.start, 5);
      expect(r.lastClip.file, keptPath);
    });

    test('10. 連錄兩段 → 兩段都在、順序照錄的先後', () async {
      final r = Rig();
      await r.record();
      r.keeper.rename = (_) => '/videos/rec_2.mp4';
      await r.press();
      await r.release();
      expect(r.store.stored!.map((c) => c.file), [
        keptPath,
        '/videos/rec_2.mp4',
      ]);
    });

    test('11. 錄的途中不再改時間軸；開始中就放開 → 還是照常存下', () async {
      final r = Rig();
      await r.open();
      final gate = r.camera.hold('start');
      r.controller.press(1);
      await pumpEventQueue();
      expect(r.state.phase, RecordingPhase.starting);
      r.controller.release(1);
      await pumpEventQueue();
      expect(r.camera.calls, isNot(contains('stop')), reason: '還沒開始錄，不能先停');
      gate.complete();
      await pumpEventQueue();
      expect(r.camera.calls, containsAllInOrder(['start', 'stop']));
      expect(r.state.phase, RecordingPhase.ready);
      expect(r.store.stored, hasLength(1));
    });

    test('12. 第二根手指按下、放開都不影響；原本那根放開才停', () async {
      final r = Rig();
      await r.open();
      await r.press(1);
      await r.press(2);
      await r.release(2);
      expect(r.state.phase, RecordingPhase.recording);
      expect(r.camera.calls.where((c) => c == 'start'), hasLength(1));
      await r.release(1);
      expect(r.state.phase, RecordingPhase.ready);
    });

    test('13. 錄完後相機回 1 倍', () async {
      final r = Rig();
      await r.open();
      await r.press();
      r.controller.dragZoom(150, fullDistance: 300);
      await pumpEventQueue();
      expect(r.state.zoom, 4.5);
      await r.release();
      expect(r.state.zoom, 1.0);
      expect(r.camera.handles.last.zoom, 1.0);
    });

    // 手機實測（2026-12-09）：放開後約 0.2 秒才收好檔，這時又按下會被丟掉，
    // 連錄 4 段只錄到 2 段。使用者決定：記住，收好就開始錄（手指還按著才錄）。
    group('13a. 放開後還在收檔就又按下', () {
      test('手指一直按著 → 收好上一段就開始錄下一段，兩段都存下', () async {
        final r = Rig();
        await r.open();
        await r.press(1);
        final gate = r.camera.hold('stop');
        await r.release(1);
        expect(r.state.phase, RecordingPhase.stopping);
        await r.press(2);
        expect(r.camera.calls.where((c) => c == 'start'), hasLength(1));
        gate.complete();
        await pumpEventQueue();
        expect(r.camera.calls.where((c) => c == 'start'), hasLength(2));
        expect(r.state.phase, RecordingPhase.recording);
        expect(r.store.stored, hasLength(1));
        r.keeper.rename = (_) => '/videos/rec_2.mp4';
        await r.release(2);
        expect(r.state.phase, RecordingPhase.ready);
        expect(r.store.stored!.map((c) => c.file), [
          keptPath,
          '/videos/rec_2.mp4',
        ]);
      });

      test('收好之前手指就放開 → 不開始錄', () async {
        final r = Rig();
        await r.open();
        await r.press(1);
        final gate = r.camera.hold('stop');
        await r.release(1);
        await r.press(2);
        await r.release(2);
        gate.complete();
        await pumpEventQueue();
        expect(r.camera.calls.where((c) => c == 'start'), hasLength(1));
        expect(r.state.phase, RecordingPhase.ready);
        expect(r.store.stored, hasLength(1));
      });

      test('上一段變焦過 → 先送回 1 倍，再開始錄', () async {
        final r = Rig();
        await r.open();
        await r.press(1);
        r.controller.dragZoom(150, fullDistance: 300);
        await pumpEventQueue();
        final gate = r.camera.hold('stop');
        await r.release(1);
        await r.press(2);
        gate.complete();
        await pumpEventQueue();
        final calls = r.camera.calls;
        expect(
          calls.lastIndexOf('zoom 1.0'),
          lessThan(calls.lastIndexOf('start')),
        );
        expect(r.state.phase, RecordingPhase.recording);
        expect(r.state.zoom, 1.0);
        await r.release(2);
      });

      test('上一段存不進去 → 錯誤照樣顯示，下一段照樣開始錄', () async {
        final r = Rig();
        await r.open();
        await r.press(1);
        final gate = r.camera.hold('stop');
        await r.release(1);
        await r.press(2);
        r.probeNoVideo = true;
        gate.complete();
        await pumpEventQueue();
        expectError(r.state, ['讀不了錄好的影片']);
        expect(r.state.phase, RecordingPhase.recording);
        r.probeNoVideo = false;
        await r.release(2);
        expect(r.store.stored, hasLength(1));
      });

      test('等收檔時被中斷（切背景）→ 上一段照存，不開始錄', () async {
        final r = Rig();
        await r.open();
        await r.press(1);
        final gate = r.camera.hold('stop');
        await r.release(1);
        await r.press(2);
        final interrupted = r.controller.interrupt();
        gate.complete();
        await interrupted;
        await pumpEventQueue();
        expect(r.camera.calls.where((c) => c == 'start'), hasLength(1));
        expect(r.state.phase, RecordingPhase.notReady);
        expect(r.store.stored, hasLength(1));
      });
    });
  });

  group('C. 太短的片段', () {
    test('14. 9 格 → 丟掉：檔案刪掉、不進時間軸、提示按住才會錄影', () async {
      final r = Rig(duration: '0.150000');
      await r.record();
      expect(r.store.stored, isNull);
      expect(r.keeper.released, [keptPath]);
      expect(r.state.notice, contains('按住才會錄影'));
      expect(r.state.error, isNull);
      expect(r.state.phase, RecordingPhase.ready);
    });

    test('15. 剛好 10 格 → 留下、沒有提示', () async {
      final r = Rig(duration: '0.166667');
      await r.record();
      expect(r.lastClip.end, 10);
      expect(r.keeper.released, isEmpty);
      expect(r.state.notice, isNull);
    });

    test('16. 太短、而且刪檔失敗 → 兩件事都要講（提示 + 完整錯誤）', () async {
      final r = Rig(duration: '0.050000');
      r.keeper.releaseProblem = '刪不掉舊影片：$keptPath';
      await r.record();
      expect(r.state.notice, contains('按住才會錄影'));
      expectError(r.state, ['刪不掉舊影片', keptPath]);
    });

    test('17. 沒有影像（只有聲音）→ 丟掉並顯示 ffprobe 完整錯誤', () async {
      final r = Rig();
      r.probeNoVideo = true;
      await r.record();
      expectError(r.state, ['影像串流', keptPath, 'ffprobe']);
      expect(r.keeper.released, [keptPath]);
      expect(r.store.stored, isNull);
      expect(r.state.phase, RecordingPhase.ready);
    });
  });

  group('D. 失敗', () {
    test('18. 開始錄失敗 → 完整錯誤、相機當成不能用、不卡在「開始中」', () async {
      final r = Rig();
      await r.open();
      r.camera.errors['start'] = Exception('空間不夠');
      await r.press();
      expectError(r.state, ['空間不夠']);
      expect(r.state.phase, RecordingPhase.notReady);
      expect(r.camera.openHandles, isEmpty, reason: '出錯就關掉相機');

      // 修好之後重開就能錄
      r.camera.errors.remove('start');
      await r.open();
      await r.press();
      await r.release();
      expect(r.store.stored, hasLength(1));
    });

    test('19. 停止錄影失敗 → 完整錯誤、不進時間軸、不卡住', () async {
      final r = Rig();
      await r.open();
      await r.press();
      r.camera.errors['stop'] = Exception('收檔失敗 -1');
      await r.release();
      expectError(r.state, ['收檔失敗 -1']);
      expect(r.state.phase, RecordingPhase.notReady);
      expect(r.store.stored, isNull);
    });

    test('20. 搬進 app 資料夾失敗 → 完整錯誤、不進時間軸、可以再錄', () async {
      final r = Rig();
      r.keeper.keepError = Exception('搬檔失敗 來源：/cache/REC1.mp4');
      await r.record();
      expectError(r.state, ['搬檔失敗', '/cache/REC1.mp4']);
      expect(r.store.stored, isNull);
      expect(r.state.phase, RecordingPhase.ready);
    });

    test('21. 存進資料庫失敗 → 完整錯誤、檔案清掉、可以再錄', () async {
      final r = Rig();
      r.store.saveError = Exception('資料庫寫入失敗');
      await r.record();
      expectError(r.state, ['資料庫寫入失敗']);
      expect(r.keeper.released, [keptPath], reason: '不能留下沒人管的檔案');
      expect(r.state.phase, RecordingPhase.ready);
    });

    test('22. 存資料庫失敗、檔案也刪不掉 → 兩個問題都要講', () async {
      final r = Rig();
      r.store.saveError = Exception('資料庫寫入失敗');
      r.keeper.releaseProblem = '刪不掉舊影片：$keptPath';
      await r.record();
      expectError(r.state, ['資料庫寫入失敗', '刪不掉舊影片']);
    });

    test('23. 時間軸裡的舊資料讀不懂 → 完整錯誤，不覆蓋舊資料', () async {
      final r = Rig();
      r.store.loadError = const FormatException('壞掉的 JSON');
      await r.record();
      expectError(r.state, ['壞掉的 JSON']);
      expect(r.store.saved, isEmpty);
    });

    test('24. 新的一段開始錄時，上一次的訊息清掉', () async {
      final r = Rig(duration: '0.050000');
      await r.record();
      expect(r.state.notice, isNotNull);
      await r.press();
      expect(r.state.notice, isNull);
      expect(r.state.error, isNull);
      await r.release();
    });
  });

  group('E. 切換鏡頭', () {
    test('25. 切換 → 用另一個鏡頭、舊的關掉、回到可以錄', () async {
      final r = Rig();
      await r.open();
      await r.controller.switchCamera();
      await pumpEventQueue();
      expect(r.state.lens, CameraLens.front);
      expect(r.state.phase, RecordingPhase.ready);
      expect(r.camera.handles.first.closed, isTrue);
      expect(r.camera.openHandles, hasLength(1));
      expect(r.camera.handles.last.zoom, 1.0);
    });

    test('26. 錄影中按切換 → 不做事', () async {
      final r = Rig();
      await r.open();
      await r.press();
      await r.controller.switchCamera();
      await pumpEventQueue();
      expect(r.camera.calls, isNot(contains('open front')));
      expect(r.state.phase, RecordingPhase.recording);
      await r.release();
    });

    test('27. 另一個鏡頭打不開 → 完整錯誤；再開一次回到原本的鏡頭', () async {
      final r = Rig();
      await r.open();
      r.camera.errors['open front'] = Exception('前鏡頭被別的 app 佔用');
      await r.controller.switchCamera();
      await pumpEventQueue();
      expectError(r.state, ['前鏡頭被別的 app 佔用']);
      expect(r.state.phase, RecordingPhase.notReady);

      r.camera.errors.remove('open front');
      await r.open();
      expect(r.state.lens, CameraLens.back);
      expect(r.state.phase, RecordingPhase.ready);
    });

    test('28. 連按兩次切換 → 只切一次', () async {
      final r = Rig();
      await r.open();
      final gate = r.camera.hold('open front');
      final first = r.controller.switchCamera();
      final second = r.controller.switchCamera();
      await pumpEventQueue();
      gate.complete();
      await Future.wait([first, second]);
      await pumpEventQueue();
      expect(r.camera.calls.where((c) => c == 'open front'), hasLength(1));
      expect(r.state.lens, CameraLens.front);
    });
  });

  group('F. 變焦', () {
    test('29. 往上滑 → 倍數跟著變，相機也被設定', () async {
      final r = Rig(); // 後鏡頭 1～8 倍
      await r.open();
      await r.press();
      r.controller.dragZoom(150, fullDistance: 300);
      await pumpEventQueue();
      expect(r.state.zoom, 4.5);
      expect(r.camera.handles.last.zoom, 4.5);
      r.controller.dragZoom(300, fullDistance: 300);
      await pumpEventQueue();
      expect(r.state.zoom, 8.0);
      r.controller.dragZoom(-50, fullDistance: 300);
      await pumpEventQueue();
      expect(r.state.zoom, 1.0, reason: '滑到起點以下停在 1 倍');
      await r.release();
    });

    test('30. 沒在錄的時候滑 → 不變焦', () async {
      final r = Rig();
      await r.open();
      r.controller.dragZoom(150, fullDistance: 300);
      await pumpEventQueue();
      expect(r.state.zoom, 1.0);
      expect(r.camera.calls, isNot(contains('zoom 4.5')));
    });

    test('31. 設定變焦失敗 → 顯示完整錯誤，錄影不中斷', () async {
      final r = Rig();
      await r.open();
      await r.press();
      r.camera.errors['zoom 4.5'] = Exception('變焦被拒絕');
      r.controller.dragZoom(150, fullDistance: 300);
      await pumpEventQueue();
      expectError(r.state, ['變焦被拒絕']);
      expect(r.state.phase, RecordingPhase.recording);
      await r.release();
    });
  });

  group('H. 相機自己出錯', () {
    test('36. 錄影中出錯 → 顯示完整錯誤、不能錄、時間歸零、沒有存半成品', () async {
      final r = Rig();
      await r.open();
      await r.press();
      r.camera.handles.last.emitError('Camera disconnected');
      await pumpEventQueue();
      expectError(r.state, ['相機出錯', 'Camera disconnected']);
      expect(r.state.phase, RecordingPhase.notReady);
      expect(r.state.elapsed, Duration.zero);
      expect(r.store.stored, isNull);
      expect(r.camera.openHandles, isEmpty);
    });

    test('37. 出錯之後，手指放開不會再叫相機停（已經關了）', () async {
      final r = Rig();
      await r.open();
      await r.press();
      r.camera.handles.last.emitError('壞了');
      await pumpEventQueue();
      await r.release();
      expect(r.camera.calls, isNot(contains('stop')));
      expect(r.state.phase, RecordingPhase.notReady);
    });

    test('38. 出錯之後重開相機 → 可以再錄', () async {
      final r = Rig();
      await r.open();
      await r.press();
      r.camera.handles.last.emitError('壞了');
      await pumpEventQueue();
      await r.open();
      expect(r.state.phase, RecordingPhase.ready);
      await r.press();
      await r.release();
      expect(r.store.stored, hasLength(1));
    });

    test('39. 沒在錄（可以錄的時候）出錯 → 也顯示錯誤、不能錄', () async {
      final r = Rig();
      await r.open();
      r.camera.handles.last.emitError('被別的 app 搶走');
      await pumpEventQueue();
      expectError(r.state, ['被別的 app 搶走']);
      expect(r.state.phase, RecordingPhase.notReady);
    });

    test('40. 檔案已經到手、正在收檔時相機出錯 → 這一段照常存完，錯誤也顯示', () async {
      final r = Rig();
      await r.open();
      await r.press();
      r.store.saveGate = Completer<void>();
      final gate = r.store.saveGate!;
      await r.release();
      expect(r.state.phase, RecordingPhase.saving);
      r.camera.handles.last.emitError('收檔時鏡頭斷線');
      await pumpEventQueue();
      expectError(r.state, ['收檔時鏡頭斷線']);
      gate.complete();
      await pumpEventQueue();
      expect(r.store.stored, hasLength(1));
      expect(r.state.phase, RecordingPhase.notReady);
    });
  });

  group('I. 中斷（切背景、關螢幕、來電）', () {
    Future<void> interrupt(Rig r) async {
      await r.controller.interrupt();
      await pumpEventQueue();
    }

    test('41. 可以錄的時候被中斷 → 相機關掉、不顯示錯誤；回來 → 重新打開', () async {
      final r = Rig();
      await r.open();
      await interrupt(r);
      expect(r.camera.openHandles, isEmpty);
      expect(r.state.phase, RecordingPhase.notReady);
      expect(r.state.error, isNull);

      await r.controller.resume();
      await pumpEventQueue();
      expect(r.state.phase, RecordingPhase.ready);
      expect(r.camera.openHandles, hasLength(1));
    });

    test('42. 錄影中被中斷 → 先收檔、存下，再關相機；提示已存下幾秒', () async {
      final r = Rig(); // 3 秒
      await r.open();
      await r.press();
      await interrupt(r);

      expect(
        r.camera.calls,
        containsAllInOrder(['start', 'stop', 'close back']),
      );
      expect(r.store.stored, hasLength(1));
      expect(r.state.notice, '錄影被中斷，已存下 3.0 秒');
      expect(r.state.error, isNull);
      expect(r.state.phase, RecordingPhase.notReady);
      expect(r.state.elapsed, Duration.zero);
      expect(r.camera.openHandles, isEmpty);
    });

    test('43. 中斷後回來 → 相機能再用，也不會自己又開始錄', () async {
      final r = Rig();
      await r.open();
      await r.press();
      await interrupt(r);
      await r.controller.resume();
      await pumpEventQueue();
      expect(r.state.phase, RecordingPhase.ready);
      expect(r.camera.calls.where((c) => c == 'start'), hasLength(1));
      // 手指之前還按著、現在才放開：沒事發生
      await r.release();
      expect(r.camera.calls.where((c) => c == 'stop'), hasLength(1));
      await r.press();
      await r.release();
      expect(r.store.stored, hasLength(2));
    });

    test('44. 中斷時錄到的太短 → 丟掉、提示按住才會錄影、沒有錯誤', () async {
      final r = Rig(duration: '0.050000');
      await r.open();
      await r.press();
      await interrupt(r);
      expect(r.store.stored, isNull);
      expect(r.state.notice, contains('按住才會錄影'));
      expect(r.state.error, isNull);
      expect(r.camera.openHandles, isEmpty);
    });

    test('45. 中斷時錄到的是壞檔（讀不了）→ 丟掉並顯示完整錯誤', () async {
      final r = Rig();
      r.probeNoVideo = true;
      await r.open();
      await r.press();
      await interrupt(r);
      expectError(r.state, ['影像串流', 'ffprobe']);
      expect(r.keeper.released, ['/videos/rec_1.mp4']);
      expect(r.store.stored, isNull);
      expect(r.camera.openHandles, isEmpty);
    });

    test('46. 開始中（相機還沒真的開始錄）就被中斷 → 開始完成後馬上停、收檔、再關相機', () async {
      final r = Rig();
      await r.open();
      final gate = r.camera.hold('start');
      r.controller.press(1);
      await pumpEventQueue();
      expect(r.state.phase, RecordingPhase.starting);
      unawaited(r.controller.interrupt()); // 卡在 start，不能等它做完
      await pumpEventQueue();
      expect(r.camera.calls, isNot(contains('stop')));
      gate.complete();
      await pumpEventQueue();
      expect(
        r.camera.calls,
        containsAllInOrder(['start', 'stop', 'close back']),
      );
      expect(r.state.phase, RecordingPhase.notReady);
      expect(r.camera.openHandles, isEmpty);
    });

    test('47. 停止中（收檔還沒完成）被中斷 → 檔案照常存下，之後才關相機', () async {
      final r = Rig();
      await r.open();
      await r.press();
      final gate = r.camera.hold('stop');
      r.controller.release(1);
      await pumpEventQueue();
      expect(r.state.phase, RecordingPhase.stopping);
      unawaited(r.controller.interrupt()); // 卡在 stop，不能等它做完
      await pumpEventQueue();
      expect(r.camera.openHandles, hasLength(1), reason: '檔案還沒到手，不能關');
      gate.complete();
      await pumpEventQueue();
      expect(r.store.stored, hasLength(1));
      expect(r.camera.openHandles, isEmpty);
      expect(r.state.phase, RecordingPhase.notReady);
    });

    test('48. 收檔途中被中斷、又馬上回來 → 存完後相機是開著、可以錄的', () async {
      final r = Rig();
      await r.open();
      await r.press();
      r.store.saveGate = Completer<void>();
      final gate = r.store.saveGate!;
      unawaited(r.controller.interrupt()); // 卡在存檔，不能等它做完
      await pumpEventQueue();
      expect(r.state.phase, RecordingPhase.saving);
      await r.controller.resume();
      await pumpEventQueue();
      gate.complete();
      await pumpEventQueue();
      expect(r.store.stored, hasLength(1));
      expect(r.state.phase, RecordingPhase.ready);
      expect(r.camera.openHandles, hasLength(1));
    });

    test('49. 連續中斷兩次 → 只收檔一次，不丟例外', () async {
      final r = Rig();
      await r.open();
      await r.press();
      final first = r.controller.interrupt();
      final second = r.controller.interrupt();
      await Future.wait([first, second]);
      await pumpEventQueue();
      expect(r.camera.calls.where((c) => c == 'stop'), hasLength(1));
      expect(r.store.stored, hasLength(1));
    });

    test('50. 相機本來就沒開時被中斷、回來 → 不出錯；已經開著時回來 → 不重複開', () async {
      final r = Rig();
      await interrupt(r);
      expect(r.state.error, isNull);

      await r.controller.resume();
      await pumpEventQueue();
      await r.controller.resume();
      await pumpEventQueue();
      expect(r.camera.calls.where((c) => c == 'open back'), hasLength(1));
    });

    test('51. 中斷時停止錄影失敗 → 顯示完整錯誤、沒有存半成品、相機關掉', () async {
      final r = Rig();
      await r.open();
      await r.press();
      r.camera.errors['stop'] = Exception('收檔失敗 -1');
      await interrupt(r);
      expectError(r.state, ['收檔失敗 -1']);
      expect(r.store.stored, isNull);
      expect(r.camera.openHandles, isEmpty);
    });

    test('52. 回來時相機打不開 → 顯示完整錯誤，可以按重試', () async {
      final r = Rig();
      await r.open();
      await interrupt(r);
      r.camera.errors['open back'] = Exception('相機被別的 app 佔用');
      await r.controller.resume();
      await pumpEventQueue();
      expectError(r.state, ['相機被別的 app 佔用']);
      r.camera.errors.remove('open back');
      await r.open();
      expect(r.state.phase, RecordingPhase.ready);
    });
  });

  group('J. 權限', () {
    CameraPermissionException denied(CameraPermission p) =>
        CameraPermissionException(
          p,
          p == CameraPermission.camera
              ? 'Camera access permission was denied.'
              : 'Audio access permission was denied.',
        );

    test('53. 沒相機權限 → 說明缺相機、怎麼打開；不能錄', () async {
      final r = Rig();
      r.camera.errors['open back'] = denied(CameraPermission.camera);
      await r.open();
      expect(r.state.missingPermission, CameraPermission.camera);
      expectError(r.state, [
        '相機',
        '設定',
        '權限',
        'Camera access permission was denied.',
      ]);
      expect(r.state.phase, RecordingPhase.notReady);
      await r.press();
      expect(r.camera.calls, isNot(contains('start')));
    });

    test('54. 沒麥克風權限 → 說明缺麥克風（不是相機）', () async {
      final r = Rig();
      r.camera.errors['open back'] = denied(CameraPermission.microphone);
      await r.open();
      expect(r.state.missingPermission, CameraPermission.microphone);
      expectError(r.state, ['麥克風', '設定', '權限']);
      expect(r.state.error, isNot(contains('「相機」')));
    });

    test('55. 打開權限後按重試 → 可以錄，說明和缺權限的記號都清掉', () async {
      final r = Rig();
      r.camera.errors['open back'] = denied(CameraPermission.camera);
      await r.open();
      r.camera.errors.remove('open back');
      await r.open();
      expect(r.state.phase, RecordingPhase.ready);
      expect(r.state.missingPermission, isNull);
      expect(r.state.error, isNull);
    });

    test('56. 別的錯誤不算缺權限', () async {
      final r = Rig();
      r.camera.errors['open back'] = Exception('別的問題');
      await r.open();
      expect(r.state.missingPermission, isNull);
      expectError(r.state, ['別的問題']);
    });

    test('57. 只是系統權限對話框（沒離開過 app）回來 → 不再重問', () async {
      final r = Rig();
      r.camera.errors['open back'] = denied(CameraPermission.camera);
      await r.open();
      await r.controller.resume(leftApp: false);
      await pumpEventQueue();
      expect(r.camera.calls.where((c) => c == 'open back'), hasLength(1));
      expect(r.state.missingPermission, CameraPermission.camera);
    });

    test('58. 到設定打開權限、回到 app（離開過）→ 自動重開，不用重開 app', () async {
      final r = Rig();
      r.camera.errors['open back'] = denied(CameraPermission.camera);
      await r.open();
      r.camera.errors.remove('open back');
      await r.controller.resume(leftApp: true);
      await pumpEventQueue();
      expect(r.state.phase, RecordingPhase.ready);
      expect(r.state.missingPermission, isNull);
    });

    test('59. 第一次開相機時跳權限對話框（app 變 inactive）、使用者按允許 → 相機最後是開著的', () async {
      final r = Rig();
      final gate = r.camera.hold('open back'); // 卡在對話框
      final opening = r.controller.openCamera();
      await pumpEventQueue();
      unawaited(r.controller.interrupt()); // 對話框讓 app 變 inactive
      await pumpEventQueue();

      gate.complete(); // 使用者按允許
      await opening;
      await pumpEventQueue();
      expect(r.camera.openHandles, isEmpty, reason: '中斷時要求關掉，所以會被關');
      expect(r.state.phase, RecordingPhase.notReady, reason: '不能以為相機是好的');

      await r.controller.resume(leftApp: false); // 對話框關掉、回到前景
      await pumpEventQueue();
      expect(r.state.phase, RecordingPhase.ready);
      expect(r.camera.openHandles, hasLength(1));
      await r.press();
      await r.release();
      expect(r.store.stored, hasLength(1));
    });

    test('60. 沒中斷過就重複呼叫 resume → 不重複開', () async {
      final r = Rig();
      await r.open();
      await r.controller.resume();
      await pumpEventQueue();
      expect(r.camera.calls.where((c) => c == 'open back'), hasLength(1));
      expect(r.state.phase, RecordingPhase.ready);
    });
  });

  group('G. 計時（用假時鐘）', () {
    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 20; i++) {
        await tester.pump();
      }
    }

    testWidgets('32. 錄影中每 0.1 秒更新已錄時間；停了就歸零', (tester) async {
      final r = Rig();
      await r.controller.openCamera();
      await settle(tester);
      r.controller.press(1);
      await settle(tester);
      expect(r.state.elapsed, Duration.zero);
      await tester.pump(const Duration(seconds: 3));
      expect(r.state.elapsed, const Duration(seconds: 3));
      r.controller.release(1);
      await settle(tester);
      expect(r.state.phase, RecordingPhase.ready);
      expect(r.state.elapsed, Duration.zero);
    });

    testWidgets('33. 滿 60 秒自動停、存下並提示；手指還按著不會再錄', (tester) async {
      final r = Rig();
      await r.controller.openCamera();
      await settle(tester);
      r.controller.press(1);
      await settle(tester);
      await tester.pump(const Duration(seconds: 59));
      expect(r.state.phase, RecordingPhase.recording);
      await tester.pump(const Duration(seconds: 1));
      await settle(tester);

      expect(r.state.phase, RecordingPhase.ready);
      expect(r.store.stored, hasLength(1));
      expect(r.state.notice, contains('60 秒'));
      expect(r.camera.calls.where((c) => c == 'stop'), hasLength(1));

      // 手指還按著，過了很久也不會自己再錄
      await tester.pump(const Duration(seconds: 30));
      expect(r.camera.calls.where((c) => c == 'start'), hasLength(1));
      // 之後才放開 → 沒事發生
      r.controller.release(1);
      await settle(tester);
      expect(r.camera.calls.where((c) => c == 'stop'), hasLength(1));
      expect(r.state.phase, RecordingPhase.ready);
    });

    testWidgets('34. 59 秒時放開 → 60 秒的計時不能再觸發', (tester) async {
      final r = Rig();
      await r.controller.openCamera();
      await settle(tester);
      r.controller.press(1);
      await settle(tester);
      await tester.pump(const Duration(seconds: 59));
      r.controller.release(1);
      await settle(tester);
      await tester.pump(const Duration(seconds: 5));
      expect(r.camera.calls.where((c) => c == 'stop'), hasLength(1));
      expect(r.store.stored, hasLength(1));
      expect(r.state.notice, isNull);
    });

    testWidgets('35. 錄影中畫面被關掉（容器 dispose）→ 計時全部取消、不丟例外', (tester) async {
      final r = Rig();
      await r.controller.openCamera();
      await settle(tester);
      r.controller.press(1);
      await settle(tester);
      r.container.dispose();
      await tester.pump(const Duration(seconds: 70));
      // 測試結束時如果還有計時器沒取消，flutter_test 會報錯
    });
  });
  group('K. 錄好的片段進時間軸控制器（docs/archive/02-recording.md 6b）', () {
    List<Clip> shown(Rig r) =>
        r.container.read(timelineControllerProvider).clips;

    test('17. 錄好一段 → 剪輯頁用的清單馬上多一段（不用重讀資料庫）', () async {
      final r = Rig();
      r.container.read(timelineControllerProvider); // 剪輯頁開著
      await r.record();
      expect(shown(r), hasLength(1));
      expect(shown(r).single.file, keptPath);
      expect(r.store.stored, hasLength(1));
    });

    test('18. 被中斷存下的也一樣；原本有的段在前面', () async {
      final r = Rig();
      r.store.stored = const [
        Clip(file: '/videos/video_old.mp4', start: 0, end: 100),
      ];
      await r.container.read(timelineControllerProvider.notifier).load();
      await r.open();
      await r.press();
      await r.controller.interrupt();
      await pumpEventQueue();
      expect(shown(r).map((c) => c.file), ['/videos/video_old.mp4', keptPath]);
    });

    test('87. 時間軸還沒整理好（讀取中、整理中、存檔壞掉）→ 按錄影鈕沒反應', () async {
      final r = Rig();
      await r.open();
      // 換成「還在整理」的時間軸狀態
      final timeline = r.container.read(timelineControllerProvider.notifier);
      expect(r.container.read(timelineControllerProvider).ready, isTrue);
      r.store.loadError = const TimelineFormatException('壞');
      await timeline.load();
      expect(r.container.read(timelineControllerProvider).ready, isFalse);

      await r.press();

      expect(r.camera.calls, isNot(contains('start')));
      expect(r.state.phase, RecordingPhase.ready);
    });

    test('19. 少於 10 格 → 清單不變', () async {
      final r = Rig(duration: '0.150000');
      await r.record();
      expect(shown(r), isEmpty);
    });

    test('20. 寫入失敗 → 刪檔、完整錯誤、清單不變', () async {
      final r = Rig();
      r.store.saveError = Exception('資料庫寫入失敗');
      await r.record();
      expectError(r.state, ['資料庫寫入失敗']);
      expect(r.keeper.released, [keptPath]);
      expect(shown(r), isEmpty);
    });
  });

  group('L. 手機方向（拍攝頁固定直向，按下時告訴相機手機實際怎麼拿）', () {
    const up = DeviceOrientation.portraitUp;
    const left = DeviceOrientation.landscapeLeft;
    const right = DeviceOrientation.landscapeRight;
    const down = DeviceOrientation.portraitDown;

    // 拍攝頁一直看著控制器。沒人看的話 Riverpod 3 會把它暫停，感應器的角度會被丟掉
    Rig rigOnScreen() {
      final r = Rig();
      r.container.listen(recordingControllerProvider, (_, _) {});
      return r;
    }

    test('1. 一建好控制器就開始聽感應器（不靠畫面）', () async {
      final r = Rig();
      r.state;
      await pumpEventQueue();
      expect(r.orientation.listens, 1);
    });

    for (final (degrees, expected) in [
      (0, up),
      (90, right),
      (180, down),
      (270, left),
    ]) {
      test('2. 感應器 $degrees 度 → 用 ${expected.name} 錄', () async {
        final r = rigOnScreen();
        await r.open();
        r.orientation.emit(degrees);
        await pumpEventQueue();
        await r.press();
        expect(r.camera.startOrientations, [expected]);
      });
    }

    test('3. 還沒收到角度就按：當直拿', () async {
      final r = rigOnScreen();
      await r.open();
      await r.press();
      expect(r.camera.startOrientations, [up]);
    });

    test('4. 錄到一半轉手機：這段不變，下一段才用新方向', () async {
      final r = rigOnScreen();
      await r.open();
      r.orientation.emit(270);
      await pumpEventQueue();
      await r.press();
      r.orientation.emit(0);
      await pumpEventQueue();
      await r.release();
      await r.press();
      expect(r.camera.startOrientations, [left, up]);
    });

    test('5. 拿在兩個方向中間：不會一下就換（直拿轉 50 度還是直拿）', () async {
      final r = rigOnScreen();
      await r.open();
      r.orientation.emit(0);
      await pumpEventQueue();
      r.orientation.emit(50);
      await pumpEventQueue();
      await r.press();
      expect(r.camera.startOrientations, [up]);
    });

    test('6. 平放（-1）：沿用平放前的方向', () async {
      final r = rigOnScreen();
      await r.open();
      r.orientation.emit(270);
      await pumpEventQueue();
      r.orientation.emit(-1);
      await pumpEventQueue();
      await r.press();
      expect(r.camera.startOrientations, [left]);
    });

    test('7. 讀不到感應器：照樣能錄（當直拿），錯誤留給拍攝頁顯示', () async {
      final r = rigOnScreen();
      await r.open();
      r.orientation.fail(StateError('no_sensor'));
      await pumpEventQueue();
      await r.press();
      expect(r.state.phase, RecordingPhase.recording);
      expect(r.camera.startOrientations, [up]);
      expect(r.container.read(phoneOrientationProvider).hasError, isTrue);
    });

    test('8. 感應器送來錯的角度：狀態變成錯誤，不默默當直拿', () async {
      final r = rigOnScreen();
      r.state;
      await pumpEventQueue();
      r.orientation.emit(400);
      await pumpEventQueue();
      final value = r.container.read(phoneOrientationProvider);
      expect(value.hasError, isTrue);
      expect(value.error, isA<ArgumentError>());
    });
  });
}
