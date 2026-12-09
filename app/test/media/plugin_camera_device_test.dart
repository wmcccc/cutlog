import 'package:app/media/camera_device.dart';
import 'package:app/media/plugin_camera_device.dart';
import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter/services.dart' show DeviceOrientation;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_camera_platform.dart';

const _up = DeviceOrientation.portraitUp;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeCameraPlatform platform;
  const settings = RecordingSettings(resolution: ResolutionPreset.veryHigh);

  setUp(() {
    platform = FakeCameraPlatform();
    CameraPlatform.instance = platform;
  });

  CameraDevice device([RecordingSettings s = settings]) =>
      PluginCameraDevice(s);

  Matcher cameraError(String code) =>
      throwsA(isA<CameraException>().having((e) => e.code, 'code', code));

  group('有哪些鏡頭', () {
    test('前後鏡頭都有', () async {
      expect(await device().lenses(), {CameraLens.back, CameraLens.front});
    });

    test('外接鏡頭不算', () async {
      platform.cameras = [
        FakeCameraPlatform.description('9', CameraLensDirection.external),
      ];
      expect(await device().lenses(), isEmpty);
    });

    test('查詢失敗就把錯誤交出去', () async {
      platform.errors['availableCameras'] = CameraException('x', '壞了');
      await expectLater(device().lenses(), cameraError('x'));
    });
  });

  group('沒權限', () {
    test('相機權限被拒 → CameraPermissionException(camera)，保留套件原本的訊息', () async {
      platform.errors['initialize'] = CameraException(
        'CameraAccessDenied',
        'Camera access permission was denied.',
      );
      await expectLater(
        device().open(CameraLens.back),
        throwsA(
          isA<CameraPermissionException>()
              .having((e) => e.missing, 'missing', CameraPermission.camera)
              .having(
                (e) => e.message,
                'message',
                contains('Camera access permission was denied.'),
              ),
        ),
      );
      expect(platform.calls.last, startsWith('dispose'), reason: '打不開要把相機收乾淨');
    });

    test('麥克風權限被拒 → CameraPermissionException(microphone)', () async {
      platform.errors['initialize'] = CameraException(
        'AudioAccessDenied',
        'Audio access permission was denied.',
      );
      await expectLater(
        device().open(CameraLens.back),
        throwsA(
          isA<CameraPermissionException>().having(
            (e) => e.missing,
            'missing',
            CameraPermission.microphone,
          ),
        ),
      );
    });

    test('別的錯誤碼 → 原樣丟出，不當成權限問題', () async {
      platform.errors['initialize'] = CameraException('x', '別的問題');
      await expectLater(device().open(CameraLens.back), cameraError('x'));
    });
  });

  group('打開', () {
    test('同方向有好幾個鏡頭時，用清單裡第一個', () async {
      platform.cameras = [
        FakeCameraPlatform.description('1', CameraLensDirection.front),
        FakeCameraPlatform.description('0', CameraLensDirection.back),
        FakeCameraPlatform.description('2', CameraLensDirection.back),
      ];
      await device().open(CameraLens.back);
      expect(platform.calls, contains('create 0'));
      expect(platform.calls, isNot(contains('create 2')));
    });

    test('要的鏡頭不存在就丟例外', () async {
      platform.cameras = [
        FakeCameraPlatform.description('0', CameraLensDirection.back),
      ];
      await expectLater(
        device().open(CameraLens.front),
        throwsA(isA<CameraException>()),
      );
      expect(platform.calls.where((c) => c.startsWith('create')), isEmpty);
    });

    test('錄影設定原樣交給套件，一定要收聲音', () async {
      await device(
        const RecordingSettings(
          resolution: ResolutionPreset.veryHigh,
          fps: 60,
          videoBitrate: 20000000,
        ),
      ).open(CameraLens.back);
      final used = platform.settings!;
      expect(used.resolutionPreset, ResolutionPreset.veryHigh);
      expect(used.fps, 60);
      expect(used.videoBitrate, 20000000);
      expect(used.enableAudio, isTrue);
    });

    test('沒指定幀率、位元率就不指定', () async {
      await device().open(CameraLens.back);
      expect(platform.settings!.fps, isNull);
      expect(platform.settings!.videoBitrate, isNull);
    });

    test('讀得到變焦範圍', () async {
      final handle = await device().open(CameraLens.back);
      expect(handle.minZoom, 0.6);
      expect(handle.maxZoom, 9.98);
    });

    for (final code in ['CameraAccessDenied', 'AudioAccessDenied']) {
      // 權限錯誤改成 CameraPermissionException（見上面「沒權限」），錯誤代碼和訊息還在
      test('沒權限（$code）：在建立相機時被拒，錯誤代碼和訊息保留在訊息裡', () async {
        platform.errors['create'] = CameraException(code, '被拒絕');
        await expectLater(
          device().open(CameraLens.back),
          throwsA(
            isA<CameraPermissionException>().having(
              (e) => e.message,
              'message',
              allOf(contains(code), contains('被拒絕')),
            ),
          ),
        );
      });
    }

    for (final step in ['initialize', 'minZoom', 'maxZoom']) {
      test('$step 失敗：收掉相機、丟出原本的錯誤', () async {
        platform.errors[step] = CameraException(step, '壞了');
        await expectLater(device().open(CameraLens.back), cameraError(step));
        expect(platform.calls.last, 'dispose 1');
      });
    }

    test('收掉相機又失敗，丟出的還是原本的錯誤', () async {
      platform.errors['maxZoom'] = CameraException('first', '壞了');
      platform.errors['dispose'] = CameraException('second', '又壞了');
      await expectLater(device().open(CameraLens.back), cameraError('first'));
    });
  });

  group('打開之後', () {
    late CameraHandle handle;
    setUp(() async => handle = await device().open(CameraLens.back));

    test('變焦', () async {
      await handle.setZoom(2.5);
      expect(platform.calls.last, 'zoom 1 2.5');
    });

    test('開始、停止，拿到檔案路徑', () async {
      await handle.startRecording(_up);
      expect(platform.calls.last, 'start 1');
      expect(await handle.stopRecording(), '/cache/REC123.mp4');
    });

    test('開始失敗就把錯誤交出去', () async {
      platform.errors['start'] = CameraException('start', '壞了');
      await expectLater(handle.startRecording(_up), cameraError('start'));
    });

    group('方向：開始前先把手機實際方向鎖給套件', () {
      for (final o in DeviceOrientation.values) {
        test(o.name, () async {
          await handle.startRecording(o);
          expect(platform.calls.sublist(platform.calls.length - 2), [
            'lock 1 ${o.name}',
            'start 1',
          ]);
        });
      }

      test('每次開始都重新鎖（上一段的方向不會留到下一段）', () async {
        await handle.startRecording(DeviceOrientation.landscapeLeft);
        await handle.stopRecording();
        await handle.startRecording(DeviceOrientation.portraitUp);
        expect(platform.calls.where((c) => c.startsWith('lock ')), [
          'lock 1 landscapeLeft',
          'lock 1 portraitUp',
        ]);
      });

      test('鎖方向失敗：把錯誤交出去，不開始錄', () async {
        platform.errors['lock'] = CameraException('lock', '壞了');
        await expectLater(
          handle.startRecording(DeviceOrientation.landscapeLeft),
          cameraError('lock'),
        );
        expect(platform.calls, isNot(contains('start 1')));
      });
    });

    group('相機畫面', () {
      // 套件的 CameraPreview 在錄影中照鎖定的方向轉畫面；拍攝頁固定直向，
      // 橫拿錄影時畫面會轉歪，所以自己放，永遠是直向的長寬比、不轉
      void expectUpright(Widget preview) {
        expect(preview, isA<AspectRatio>());
        // 假相機的畫面是 1920×1080，直向是 1080/1920
        expect((preview as AspectRatio).aspectRatio, 1080 / 1920);
        expect(preview.child, isA<SizedBox>());
        expect(preview.child!.key, const ValueKey('preview:1'));
      }

      test('沒在錄：直向', () => expectUpright(handle.buildPreview()));

      test('橫拿錄影中：還是直向、不轉', () async {
        await handle.startRecording(DeviceOrientation.landscapeLeft);
        expectUpright(handle.buildPreview());
      });
    });

    test('停止失敗就把錯誤交出去', () async {
      await handle.startRecording(_up);
      platform.errors['stop'] = CameraException('stop', '空間不夠');
      await expectLater(handle.stopRecording(), cameraError('stop'));
    });

    test('關掉', () async {
      await handle.close();
      expect(platform.calls.last, 'dispose 1');
    });

    test('相機自己出錯：把套件的錯誤描述交出來，只通知一次', () async {
      final messages = <String>[];
      handle.errors.listen(messages.add);
      platform.emitError(1, 'Camera disconnected');
      await pumpEventQueue();
      // 出錯之後的別的狀態變化（例：開始錄影）不能讓同一個錯誤再通知一次
      await handle.startRecording(_up);
      await pumpEventQueue();
      expect(messages, ['Camera disconnected']);
    });

    // 手機實測：錄影中放開手指的瞬間，CameraX 重建工作階段，把還在做的變焦取消，
    // 套件把它當成相機錯誤送出（真的相機其實沒壞）。
    const cancelled =
        'java.util.concurrent.CancellationException: Task was cancelled.';

    test('變焦被取消：不算相機出錯', () async {
      final messages = <String>[];
      handle.errors.listen(messages.add);
      platform.zoomCancelledMessage = cancelled;
      await handle.setZoom(2);
      await pumpEventQueue();
      expect(messages, isEmpty);
    });

    test('變焦被取消之後，真的相機錯誤還是會通知', () async {
      final messages = <String>[];
      handle.errors.listen(messages.add);
      platform.zoomCancelledMessage = cancelled;
      await handle.setZoom(2);
      await pumpEventQueue();
      platform.emitError(1, 'Camera disconnected');
      await pumpEventQueue();
      expect(messages, ['Camera disconnected']);
    });

    test('沒有在變焦時收到「被取消」：照樣算相機出錯（不靠訊息文字蓋掉錯誤）', () async {
      final messages = <String>[];
      handle.errors.listen(messages.add);
      platform.emitError(1, cancelled);
      await pumpEventQueue();
      expect(messages, [cancelled]);
    });

    test('變焦中收到別種錯誤：照樣算相機出錯', () async {
      final messages = <String>[];
      handle.errors.listen(messages.add);
      platform.zoomCancelledMessage = 'Camera disconnected';
      await handle.setZoom(2);
      await pumpEventQueue();
      expect(messages, ['Camera disconnected']);
    });

    test('關掉之後的錯誤不通知', () async {
      final messages = <String>[];
      handle.errors.listen(messages.add);
      await handle.close();
      platform.emitError(1, '關掉後才出錯');
      await pumpEventQueue();
      expect(messages, isEmpty);
    });
  });
}
