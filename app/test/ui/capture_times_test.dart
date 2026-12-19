// 每支檔案的拍攝時間：什麼時候讀、讀幾次、出錯怎麼辦。
import 'dart:async';

import 'package:app/logic/capture_time.dart';
import 'package:app/logic/clip.dart';
import 'package:app/ui/capture_times.dart';
import 'package:app/ui/timeline_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_trim.dart';

CaptureAt at(int h, int m) => CaptureAt(DateTime.utc(2026, 12, 20, h, m));

Clip v(String f) => Clip(file: f, start: 0, end: 600);

void main() {
  late FakeCaptureReader reader;
  late ProviderContainer container;

  Map<String, CaptureInfo> infos() => container.read(captureTimesProvider);
  TimelineController timeline() =>
      container.read(timelineControllerProvider.notifier);

  setUp(() {
    reader = FakeCaptureReader();
    container = ProviderContainer.test(
      overrides: trimOverrides(captureTimes: reader),
    );
    // 畫面一直看著它（沒人看的 provider 會被暫停）
    container.listen(captureTimesProvider, (_, _) {});
  });

  Future<void> settle() =>
      container.read(captureTimesProvider.notifier).settled();

  test('時間軸有片段：自動讀每支檔案的時間', () async {
    reader.results['a.mp4'] = at(9, 41);
    await timeline().append(v('a.mp4'));
    await settle();
    expect(infos()['a.mp4'], at(9, 41));
  });

  test('同一支檔案好幾段（分割、定格）只讀一次', () async {
    await timeline().append(v('a.mp4'));
    await timeline().append(v('a.mp4'));
    await timeline().append(Clip.freeze('a.mp4', at: 3, frames: 60));
    await settle();
    expect(reader.reads, ['a.mp4']);
  });

  test('好幾支檔案一支一支讀，不同時讀（ffmpeg-kit 紀錄會被擠掉）', () async {
    for (final f in ['a.mp4', 'b.mp4', 'c.mp4', 'd.mp4', 'e.mp4']) {
      reader.results[f] = at(9, 41);
      await timeline().append(v(f));
    }
    await settle();
    expect(reader.reads.toSet().length, 5);
    expect(reader.maxRunning, 1);
    expect(infos().length, 5);
  });

  test('黑白畫面不讀；照片會讀', () async {
    await timeline().append(Clip.black(frames: 60));
    await timeline().append(Clip.photo('p.jpg', frames: 60));
    await settle();
    expect(reader.reads, ['p.jpg']);
  });

  test('之後加進來的新檔案才讀新的，舊的不重讀', () async {
    await timeline().append(v('a.mp4'));
    await settle();
    await timeline().append(v('b.mp4'));
    await settle();
    expect(reader.reads, ['a.mp4', 'b.mp4']);
    expect(infos().keys, containsAll(['a.mp4', 'b.mp4']));
  });

  test('復原拿回一段：已經讀過的不重讀；沒讀過的會補讀', () async {
    await timeline().append(v('a.mp4'));
    await settle();
    await timeline().remove(0, v('a.mp4'));
    await timeline().undo();
    await settle();
    expect(reader.reads, ['a.mp4'], reason: '讀過的記著');
  });

  test('讀的時候又有變動：同一支只讀一次，結果放對地方', () async {
    final gate = reader.gate = Completer<void>();
    reader.results['a.mp4'] = at(9, 41);
    await timeline().append(v('a.mp4'));
    await timeline().append(v('b.mp4'));
    expect(reader.reads.where((f) => f == 'a.mp4').length, 1);
    gate.complete();
    await settle();
    expect(infos()['a.mp4'], at(9, 41));
    expect(reader.reads.where((f) => f == 'a.mp4').length, 1);
  });

  test('讀沒讀完就問：settled 等到讀完才回來，回來時全部都有', () async {
    final gate = reader.gate = Completer<void>();
    await timeline().append(v('a.mp4'));
    var done = false;
    final waiting = container
        .read(captureTimesProvider.notifier)
        .settled()
        .then((_) => done = true);
    await Future<void>.delayed(Duration.zero);
    expect(done, isFalse);
    gate.complete();
    await waiting;
    expect(infos().containsKey('a.mp4'), isTrue);
  });

  test('沒有要讀的：settled 馬上回來', () async {
    await settle();
    expect(infos(), isEmpty);
  });

  test('讀的服務丟出沒想到的錯：記成「出錯」（有完整訊息），不卡住', () async {
    reader.throwing = StateError('爆了');
    await timeline().append(v('a.mp4'));
    await settle();
    final info = infos()['a.mp4'];
    expect(info, isA<CaptureError>());
    expect(
      (info as CaptureError).message,
      allOf(contains('a.mp4'), contains('爆了')),
    );
  });

  test('出錯的檔案：下次時間軸有變動時重試，讀好了就換成時間', () async {
    reader.results['a.mp4'] = const CaptureError('權限沒了');
    await timeline().append(v('a.mp4'));
    await settle();
    expect(infos()['a.mp4'], isA<CaptureError>());
    reader.results['a.mp4'] = at(9, 41);
    await timeline().append(v('b.mp4'));
    await settle();
    expect(infos()['a.mp4'], at(9, 41));
    expect(reader.reads.where((f) => f == 'a.mp4').length, 2);
  });

  test('沒記時間（none）不算出錯，不重試', () async {
    reader.results['a.mp4'] = const CaptureNone('檔案沒有記拍攝時間');
    await timeline().append(v('a.mp4'));
    await settle();
    await timeline().append(v('b.mp4'));
    await settle();
    expect(reader.reads.where((f) => f == 'a.mp4').length, 1);
  });

  test('畫面關掉時還在讀：不丟錯', () async {
    final gate = reader.gate = Completer<void>();
    await timeline().append(v('a.mp4'));
    container.dispose();
    gate.complete();
    await Future<void>.delayed(Duration.zero);
  });

  test('清空時間軸：之後再加同一支，會重讀（檔案可能換了）', () async {
    await timeline().append(v('a.mp4'));
    await settle();
    await timeline().clear();
    await timeline().append(v('a.mp4'));
    await settle();
    expect(reader.reads.where((f) => f == 'a.mp4').length, 2);
  });
}
