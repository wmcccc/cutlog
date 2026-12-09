import 'package:app/media/camera_device.dart';
import 'package:app/media/camera_session.dart';
import 'package:flutter/services.dart' show DeviceOrientation;
import 'package:flutter_test/flutter_test.dart';

import 'fake_camera_device.dart';

final _sessionError = throwsA(isA<CameraSessionException>());
const _up = DeviceOrientation.portraitUp;

/// 讓排隊中的事做到卡住或做完為止。
Future<void> _settle() => Future<void>.delayed(Duration.zero);

void main() {
  late FakeCameraDevice device;
  late CameraSession session;

  setUp(() {
    device = FakeCameraDevice();
    session = CameraSession(device);
  });

  group('打開和關掉', () {
    test('一開始是關著的', () {
      expect(session.isOpen, isFalse);
      expect(session.isRecording, isFalse);
      expect(device.calls, isEmpty);
    });

    test('預設開後鏡頭', () async {
      await session.open();
      expect(session.isOpen, isTrue);
      expect(session.lens, CameraLens.back);
      expect(device.calls, ['lenses', 'open back']);
    });

    test('只有前鏡頭就開前鏡頭，而且不能切換', () async {
      device.available = {CameraLens.front};
      await session.open();
      expect(session.lens, CameraLens.front);
      expect(session.canSwitchLens, isFalse);
    });

    test('沒有任何鏡頭：丟錯誤', () async {
      device.available = {};
      await expectLater(session.open(), _sessionError);
      expect(session.isOpen, isFalse);
    });

    test('已經開著再叫一次不會開第二個', () async {
      await session.open();
      await session.open();
      expect(device.handles, hasLength(1));
    });

    test('同時叫兩次只開一個', () async {
      await Future.wait([session.open(), session.open()]);
      expect(device.handles, hasLength(1));
    });

    test('查鏡頭失敗：原本的錯誤丟出來，之後可以再試', () async {
      device.errors['lenses'] = StateError('查不到');
      await expectLater(session.open(), throwsStateError);
      device.errors.clear();
      await session.open();
      expect(session.isOpen, isTrue);
    });

    test('打開失敗（例如沒權限）：丟原本的錯誤，之後可以再試', () async {
      device.errors['open back'] = StateError('沒有相機權限');
      await expectLater(session.open(), throwsStateError);
      expect(session.isOpen, isFalse);
      device.errors.clear();
      await session.open();
      expect(session.isOpen, isTrue);
    });

    test('關掉', () async {
      await session.open();
      await session.close();
      expect(session.isOpen, isFalse);
      expect(device.openHandles, isEmpty);
    });

    test('沒開就關、關兩次都沒事', () async {
      await session.close();
      await session.open();
      await session.close();
      await session.close();
      expect(device.calls.where((c) => c == 'close back'), hasLength(1));
    });

    test('還在打開中就要關：打開完馬上關掉，不漏掉', () async {
      final gate = device.hold('open back');
      final opening = session.open();
      final closing = session.close();
      await _settle();
      gate.complete();
      await Future.wait([opening, closing]);
      expect(session.isOpen, isFalse);
      expect(device.openHandles, isEmpty);
    });

    test('還在關掉中就要開：舊的關完才開新的', () async {
      await session.open();
      final gate = device.hold('close back');
      final closing = session.close();
      final opening = session.open();
      await _settle();
      expect(device.handles, hasLength(1));
      gate.complete();
      await Future.wait([closing, opening]);
      expect(session.isOpen, isTrue);
      expect(device.openHandles, hasLength(1));
    });

    test('關掉失敗：丟錯誤、當作已經關了，之後可以重開', () async {
      await session.open();
      device.errors['close back'] = StateError('關不掉');
      await expectLater(session.close(), throwsStateError);
      expect(session.isOpen, isFalse);
      device.errors.clear();
      await session.open();
      expect(session.isOpen, isTrue);
    });
  });

  group('錄影', () {
    test('開始、停止、拿到檔案', () async {
      await session.open();
      await session.startRecording(_up);
      expect(session.isRecording, isTrue);
      expect(await session.stopRecording(), '/cache/REC1.mp4');
      expect(session.isRecording, isFalse);
      expect(session.isOpen, isTrue);
    });

    test('連續錄兩段，檔案不同', () async {
      await session.open();
      await session.startRecording(_up);
      final first = await session.stopRecording();
      await session.startRecording(_up);
      expect(await session.stopRecording(), isNot(first));
    });

    test('沒開相機就開始錄：丟錯誤', () async {
      await expectLater(session.startRecording(_up), _sessionError);
    });

    test('已經在錄又開始：丟錯誤，原本那段繼續錄', () async {
      await session.open();
      await session.startRecording(_up);
      await expectLater(session.startRecording(_up), _sessionError);
      expect(session.isRecording, isTrue);
      expect(session.isOpen, isTrue);
    });

    test('沒在錄就停止：丟錯誤，相機留著', () async {
      await session.open();
      await expectLater(session.stopRecording(), _sessionError);
      expect(session.isOpen, isTrue);
    });

    test('開始失敗：丟原本的錯誤，把壞掉的相機關掉', () async {
      await session.open();
      device.errors['start'] = StateError('空間不夠');
      await expectLater(session.startRecording(_up), throwsStateError);
      expect(session.isRecording, isFalse);
      expect(session.isOpen, isFalse);
      expect(device.openHandles, isEmpty);
    });

    test('開始失敗、關掉也失敗：丟的是開始的錯誤', () async {
      await session.open();
      device.errors['start'] = StateError('空間不夠');
      device.errors['close back'] = ArgumentError('關不掉');
      await expectLater(session.startRecording(_up), throwsStateError);
      expect(session.isOpen, isFalse);
    });

    test('停止失敗：丟原本的錯誤，把壞掉的相機關掉', () async {
      await session.open();
      await session.startRecording(_up);
      device.errors['stop'] = StateError('停不下來');
      await expectLater(session.stopRecording(), throwsStateError);
      expect(session.isRecording, isFalse);
      expect(session.isOpen, isFalse);
    });

    test('停止後拿到空白路徑：丟錯誤', () async {
      await session.open();
      await session.startRecording(_up);
      device.nextPath = '  ';
      await expectLater(session.stopRecording(), _sessionError);
      expect(session.isRecording, isFalse);
      expect(session.isOpen, isFalse);
    });

    test('還在開始中就叫停止：等開始完再停', () async {
      await session.open();
      final gate = device.hold('start');
      final starting = session.startRecording(_up);
      final stopping = session.stopRecording();
      await _settle();
      expect(device.calls, isNot(contains('stop')));
      gate.complete();
      await starting;
      expect(await stopping, '/cache/REC1.mp4');
    });

    test('停止還沒做完就叫開始：等停完才開始下一段', () async {
      await session.open();
      await session.startRecording(_up);
      final gate = device.hold('stop');
      final stopping = session.stopRecording();
      final starting = session.startRecording(_up);
      await _settle();
      expect(device.calls.where((c) => c == 'start'), hasLength(1));
      gate.complete();
      await Future.wait([stopping, starting]);
      expect(session.isRecording, isTrue);
    });
  });

  group('錄影中被要求關掉（中斷）：先收檔再關', () {
    test('錄影中關掉：相機留到停止之後，檔案拿得到', () async {
      await session.open();
      await session.startRecording(_up);
      await session.close();
      expect(device.openHandles, hasLength(1));
      expect(await session.stopRecording(), '/cache/REC1.mp4');
      expect(session.isOpen, isFalse);
      expect(device.openHandles, isEmpty);
      expect(device.calls.sublist(device.calls.length - 2), [
        'stop',
        'close back',
      ]);
    });

    test('開始中關掉：一樣等停止之後才關', () async {
      await session.open();
      final gate = device.hold('start');
      final starting = session.startRecording(_up);
      final closing = session.close();
      gate.complete();
      await Future.wait([starting, closing]);
      expect(device.openHandles, hasLength(1));
      await session.stopRecording();
      expect(device.openHandles, isEmpty);
    });

    test('停止中關掉：停完就關', () async {
      await session.open();
      await session.startRecording(_up);
      final gate = device.hold('stop');
      final stopping = session.stopRecording();
      final closing = session.close();
      gate.complete();
      expect(await stopping, '/cache/REC1.mp4');
      await closing;
      expect(session.isOpen, isFalse);
    });

    test('收完檔之前又回到前景（open）：取消關掉，相機留著', () async {
      await session.open();
      await session.startRecording(_up);
      await session.close();
      await session.open();
      await session.stopRecording();
      expect(session.isOpen, isTrue);
      expect(device.handles, hasLength(1));
    });

    test('延後關掉只算這一次：下一段停止後相機照常開著', () async {
      await session.open();
      await session.startRecording(_up);
      await session.close();
      await session.stopRecording();
      await session.open();
      await session.startRecording(_up);
      await session.stopRecording();
      expect(session.isOpen, isTrue);
    });

    test('延後關掉時停止失敗：相機只關一次', () async {
      await session.open();
      await session.startRecording(_up);
      await session.close();
      device.errors['stop'] = StateError('相機被收走');
      await expectLater(session.stopRecording(), throwsStateError);
      expect(device.openHandles, isEmpty);
      expect(device.calls.where((c) => c == 'close back'), hasLength(1));
    });

    test('收完檔後關相機失敗：檔案照樣交出來', () async {
      await session.open();
      await session.startRecording(_up);
      await session.close();
      device.errors['close back'] = StateError('關不掉');
      expect(await session.stopRecording(), '/cache/REC1.mp4');
      expect(session.isOpen, isFalse);
    });

    test('開始中關掉、開始又失敗：相機關掉', () async {
      await session.open();
      final gate = device.hold('start');
      device.errors['start'] = StateError('相機被收走');
      final starting = expectLater(
        session.startRecording(_up),
        throwsStateError,
      );
      final closing = session.close();
      gate.complete();
      await Future.wait([starting, closing]);
      expect(device.openHandles, isEmpty);
    });
  });

  group('切換鏡頭', () {
    test('後 → 前 → 後；先關舊的再開新的', () async {
      await session.open();
      expect(session.canSwitchLens, isTrue);
      await session.switchLens();
      expect(session.lens, CameraLens.front);
      expect(device.calls.sublist(2), ['close back', 'open front']);
      await session.switchLens();
      expect(session.lens, CameraLens.back);
      expect(device.openHandles, hasLength(1));
    });

    test('變焦範圍跟著鏡頭換', () async {
      await session.open();
      expect((session.minZoom, session.maxZoom), (1.0, 8.0));
      await session.switchLens();
      expect((session.minZoom, session.maxZoom), (1.0, 2.0));
    });

    test('關掉再開，還是上次選的鏡頭', () async {
      await session.open();
      await session.switchLens();
      await session.close();
      await session.open();
      expect(session.lens, CameraLens.front);
    });

    test('只有一個鏡頭：丟錯誤，相機留著', () async {
      device.available = {CameraLens.back};
      await session.open();
      await expectLater(session.switchLens(), _sessionError);
      expect(session.isOpen, isTrue);
    });

    test('沒開相機就切換：丟錯誤', () async {
      await expectLater(session.switchLens(), _sessionError);
    });

    test('錄影中切換：丟錯誤，繼續錄', () async {
      await session.open();
      await session.startRecording(_up);
      await expectLater(session.switchLens(), _sessionError);
      expect(session.isRecording, isTrue);
      expect(session.lens, CameraLens.back);
    });

    test('另一個鏡頭打不開：丟錯誤；重開回到原本的鏡頭', () async {
      await session.open();
      device.errors['open front'] = StateError('前鏡頭壞了');
      await expectLater(session.switchLens(), throwsStateError);
      expect(session.isOpen, isFalse);
      expect(session.lens, CameraLens.back);
      await session.open();
      expect(session.lens, CameraLens.back);
      expect(session.isOpen, isTrue);
    });

    test('關舊鏡頭失敗：丟錯誤，不去開新的', () async {
      await session.open();
      device.errors['close back'] = StateError('關不掉');
      await expectLater(session.switchLens(), throwsStateError);
      expect(session.isOpen, isFalse);
      expect(device.calls, isNot(contains('open front')));
    });

    test('切換中就要錄：等換好才開始', () async {
      await session.open();
      final gate = device.hold('open front');
      final switching = session.switchLens();
      final starting = session.startRecording(_up);
      await _settle();
      expect(device.calls, isNot(contains('start')));
      gate.complete();
      await Future.wait([switching, starting]);
      expect(session.lens, CameraLens.front);
      expect(session.isRecording, isTrue);
    });

    test('切換中就要關：換好後關掉', () async {
      await session.open();
      final gate = device.hold('open front');
      final switching = session.switchLens();
      final closing = session.close();
      gate.complete();
      await Future.wait([switching, closing]);
      expect(device.openHandles, isEmpty);
    });

    test('連按兩次切換：依序做完，回到後鏡頭', () async {
      await session.open();
      await Future.wait([session.switchLens(), session.switchLens()]);
      expect(session.lens, CameraLens.back);
      expect(device.openHandles, hasLength(1));
    });
  });

  group('變焦和畫面', () {
    test('錄影中也能變焦', () async {
      await session.open();
      await session.startRecording(_up);
      await session.setZoom(3.5);
      expect(device.handles.single.zoom, 3.5);
    });

    test('變焦卡住不會擋住停止錄影', () async {
      await session.open();
      await session.startRecording(_up);
      final gate = device.hold('zoom 2.0');
      final zooming = session.setZoom(2);
      expect(await session.stopRecording(), '/cache/REC1.mp4');
      gate.complete();
      await zooming;
    });

    test('回到 1 倍', () async {
      await session.open();
      await session.setZoom(4);
      await session.resetZoom();
      expect(device.handles.single.zoom, 1.0);
    });

    test('相機不支援 1 倍：回到最接近的倍數', () async {
      device.zoomRanges[CameraLens.back] = (1.5, 8.0);
      await session.open();
      await session.resetZoom();
      expect(device.handles.single.zoom, 1.5);
    });

    test('相機沒開時變焦：不做事（手指還在滑、相機剛被收走）', () async {
      await session.setZoom(3);
      await session.resetZoom();
      expect(device.calls, isEmpty);
    });

    test('變焦失敗：丟錯誤，相機留著', () async {
      await session.open();
      device.errors['zoom 3.0'] = StateError('不能變焦');
      await expectLater(session.setZoom(3), throwsStateError);
      expect(session.isOpen, isTrue);
    });

    // 手機實測（2026-12-09）：相機每次變焦要 196～288 ms 才回覆做完；等它做完
    // 才送下一個，一秒只送得出 4～5 次，畫面一格一格跳、停手後還要再等約 0.4 秒。
    // 所以每次都直接送，不等前一個：新的會取代舊的，套件把「舊的被取消」
    // （OperationCanceledException）當成功回傳（camera_android_camerax 0.7.6+4
    // CameraControlProxyApi.setZoomRatio）。
    test('每次變焦都直接送，不等前一個做完', () async {
      await session.open();
      final gate = device.hold('zoom 2.0');
      final first = session.setZoom(2);
      await _settle();
      final second = session.setZoom(3);
      final third = session.setZoom(4);
      await _settle();
      expect(device.calls.where((c) => c.startsWith('zoom')), [
        'zoom 2.0',
        'zoom 3.0',
        'zoom 4.0',
      ], reason: '前一個還沒做完也要送');
      await Future.wait([second, third]);
      gate.complete();
      await first;
    });

    test('變焦做到一半放開：回 1 倍最後送，不會被前面的蓋回去', () async {
      await session.open();
      final gate = device.hold('zoom 2.0');
      final first = session.setZoom(2);
      await _settle();
      final pending = session.setZoom(6);
      final reset = session.resetZoom();
      await _settle();
      expect(device.calls.where((c) => c.startsWith('zoom')), [
        'zoom 2.0',
        'zoom 6.0',
        'zoom 1.0',
      ]);
      gate.complete();
      await Future.wait([first, pending, reset]);
    });

    test('一個變焦失敗：錯誤只給它自己，其他的照樣送、照樣成功', () async {
      await session.open();
      final gate = device.hold('zoom 2.0');
      device.errors['zoom 2.0'] = StateError('不能變焦');
      final first = session.setZoom(2);
      // 先接住，避免做完前被當成沒人處理的錯誤
      final firstResult = expectLater(first, throwsStateError);
      await _settle();
      await session.setZoom(3);
      gate.complete();
      await firstResult;
      expect(device.calls.where((c) => c.startsWith('zoom')), [
        'zoom 2.0',
        'zoom 3.0',
      ]);
    });

    // 手機實測（2026-12-09）：回 1 倍要 281～323 ms。沒變焦的錄影，放開後
    // 相機本來就在 1 倍，不用再叫一次（PLAN 小項 7 回報第 3 項，做法 A）。
    // 只有「上一個送出的就是回 1 倍、而且做完了、之後沒再變焦或開始錄影」
    // 才確定在 1 倍；其他情況都不確定，照送。
    group('已經在 1 倍就不再叫相機回 1 倍', () {
      List<String> zooms() =>
          device.calls.where((c) => c.startsWith('zoom')).toList();

      test('回過 1 倍、之後沒變焦：再叫回 1 倍不送', () async {
        await session.open();
        await session.resetZoom();
        await session.resetZoom();
        expect(zooms(), ['zoom 1.0']);
      });

      test('剛打開的相機：第一次照送（不知道相機在幾倍）', () async {
        await session.open();
        await session.resetZoom();
        expect(zooms(), ['zoom 1.0']);
      });

      test('沒變焦錄一段：放開後不送', () async {
        await session.open();
        await session.resetZoom();
        await session.startRecording(_up);
        await session.stopRecording();
        await session.resetZoom();
        expect(zooms(), ['zoom 1.0']);
      });

      test('錄影中變焦過：放開後照送', () async {
        await session.open();
        await session.resetZoom();
        await session.startRecording(_up);
        await session.setZoom(3);
        await session.stopRecording();
        await session.resetZoom();
        expect(zooms(), ['zoom 1.0', 'zoom 3.0', 'zoom 1.0']);
      });

      test('變焦後又滑回 1 倍：照送（中途的變焦可能被相機取消）', () async {
        await session.open();
        await session.resetZoom();
        await session.setZoom(2);
        await session.setZoom(1);
        await session.resetZoom();
        expect(zooms(), ['zoom 1.0', 'zoom 2.0', 'zoom 1.0', 'zoom 1.0']);
      });

      test('回 1 倍失敗：下次照送', () async {
        await session.open();
        device.errors['zoom 1.0'] = StateError('不能變焦');
        await expectLater(session.resetZoom(), throwsStateError);
        device.errors.remove('zoom 1.0');
        await session.resetZoom();
        await session.resetZoom();
        expect(zooms(), ['zoom 1.0', 'zoom 1.0']);
      });

      test('回 1 倍還沒做完就又變焦：做完也不算在 1 倍，下次照送', () async {
        await session.open();
        final gate = device.hold('zoom 1.0');
        final reset = session.resetZoom();
        await _settle();
        final zooming = session.setZoom(4);
        gate.complete();
        await Future.wait([reset, zooming]);
        await session.resetZoom();
        expect(zooms(), ['zoom 1.0', 'zoom 4.0', 'zoom 1.0']);
      });

      test('回 1 倍還沒做完就開始錄影：不算在 1 倍（可能被相機取消），下次照送', () async {
        await session.open();
        final gate = device.hold('zoom 1.0');
        final reset = session.resetZoom();
        await _settle();
        await session.startRecording(_up);
        gate.complete();
        await reset;
        await session.stopRecording();
        await session.resetZoom();
        expect(zooms(), ['zoom 1.0', 'zoom 1.0']);
      });

      test('換鏡頭後：照送', () async {
        await session.open();
        await session.resetZoom();
        await session.switchLens();
        await session.resetZoom();
        expect(zooms(), ['zoom 1.0', 'zoom 1.0']);
      });

      test('關掉再打開：照送', () async {
        await session.open();
        await session.resetZoom();
        await session.close();
        await session.open();
        await session.resetZoom();
        expect(zooms(), ['zoom 1.0', 'zoom 1.0']);
      });

      test('相機自己出錯、重開後：照送', () async {
        await session.open();
        await session.resetZoom();
        device.handles.single.emitError('相機壞了');
        await _settle();
        expect(session.isOpen, isFalse);
        await session.open();
        await session.resetZoom();
        expect(zooms(), ['zoom 1.0', 'zoom 1.0']);
      });

      test('相機不支援 1 倍：回到 1.5 倍後，再叫也不送', () async {
        device.zoomRanges[CameraLens.back] = (1.5, 8.0);
        await session.open();
        await session.resetZoom();
        await session.resetZoom();
        expect(zooms(), ['zoom 1.5']);
      });

      test('兩個回 1 倍同時在做：第二個照送（第一個還沒確定做完）', () async {
        await session.open();
        final gate = device.hold('zoom 1.0');
        final first = session.resetZoom();
        await _settle();
        final second = session.resetZoom();
        await _settle();
        expect(zooms(), ['zoom 1.0', 'zoom 1.0']);
        gate.complete();
        await Future.wait([first, second]);
        await session.resetZoom();
        expect(zooms(), ['zoom 1.0', 'zoom 1.0'], reason: '做完之後就不送了');
      });
    });

    test('相機關掉後才來的變焦：不送', () async {
      await session.open();
      await session.setZoom(2);
      await session.close();
      await session.setZoom(6);
      await session.resetZoom();
      expect(device.calls.where((c) => c.startsWith('zoom')), ['zoom 2.0']);
    });

    test('開著才拿得到畫面和變焦範圍', () async {
      expect(session.buildPreview, _sessionError);
      expect(() => session.minZoom, _sessionError);
      expect(() => session.maxZoom, _sessionError);
      await session.open();
      expect(session.buildPreview(), isNotNull);
    });
  });

  group('相機自己出錯', () {
    test('錄影中出錯：通知出去、相機關掉、不再算在錄影', () async {
      final messages = <String>[];
      session.errors.listen(messages.add);
      await session.open();
      await session.startRecording(_up);
      device.handles.single.emitError('鏡頭被別的 app 搶走');
      await _settle();

      expect(messages, ['鏡頭被別的 app 搶走']);
      expect(session.isOpen, isFalse);
      expect(session.isRecording, isFalse);
      expect(device.handles.single.closed, isTrue);
    });

    test('出錯之後可以重開，用新的相機', () async {
      session.errors.listen((_) {});
      await session.open();
      device.handles.single.emitError('壞了');
      await _settle();
      await session.open();
      expect(session.isOpen, isTrue);
      expect(device.handles, hasLength(2));
      expect(device.openHandles, hasLength(1));
    });

    test('出錯時關相機也失敗：照樣通知，不丟未處理的錯誤', () async {
      final messages = <String>[];
      session.errors.listen(messages.add);
      await session.open();
      device.errors['close back'] = StateError('關不掉');
      device.handles.single.emitError('壞了');
      await _settle();
      expect(messages, ['壞了']);
      expect(session.isOpen, isFalse);
    });

    test('切換鏡頭後，舊鏡頭的錯誤不再理會；新鏡頭的錯誤照常通知', () async {
      final messages = <String>[];
      session.errors.listen(messages.add);
      await session.open();
      final oldHandle = device.handles.single;
      await session.switchLens();
      oldHandle.emitError('舊的出錯');
      await _settle();
      expect(messages, isEmpty);
      expect(session.isOpen, isTrue);

      device.handles.last.emitError('新的出錯');
      await _settle();
      expect(messages, ['新的出錯']);
    });

    test('自己關掉之後才出的錯：不通知', () async {
      final messages = <String>[];
      session.errors.listen(messages.add);
      await session.open();
      final handle = device.handles.single;
      await session.close();
      handle.emitError('關掉後才出錯');
      await _settle();
      expect(messages, isEmpty);
    });

    test('沒有人在聽時出錯：相機照樣關掉，不丟錯', () async {
      await session.open();
      device.handles.single.emitError('壞了');
      await _settle();
      expect(session.isOpen, isFalse);
    });
  });
}
