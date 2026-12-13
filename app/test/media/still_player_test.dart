import 'dart:ui';

import 'package:app/media/still_player.dart';
import 'package:flutter_test/flutter_test.dart';

Duration ms(int v) => Duration(milliseconds: v);

void main() {
  late Duration now;
  StillPlayer solid() => StillPlayer.solid(
    const Color(0xFF000000),
    duration: ms(3000),
    clock: () => now,
  );

  setUp(() => now = Duration.zero);

  test('播放：位置跟著時鐘走，到結尾自己停、標示播完', () async {
    final p = solid();
    await p.open();
    await p.play();
    now = ms(1200);
    expect(p.status.position, ms(1200));
    expect(p.status.isPlaying, isTrue);
    now = ms(5000);
    final s = p.status;
    expect(s.position, ms(3000));
    expect(s.isPlaying, isFalse);
    expect(s.completed, isTrue);
    await p.close();
  });

  test('暫停後位置不動；跳過去再播從那裡走', () async {
    final p = solid();
    await p.play();
    now = ms(500);
    await p.pause();
    now = ms(900);
    expect(p.status.position, ms(500));
    await p.seekTo(ms(2000));
    await p.play();
    now = ms(1400); // 播了 500ms
    expect(p.status.position, ms(2500));
    await p.close();
  });

  test('播放中跳轉：從新位置接著走，不是從舊的起點算', () async {
    final p = solid();
    await p.play();
    now = ms(1000);
    await p.seekTo(ms(100));
    now = ms(1500);
    expect(p.status.position, ms(600));
    await p.close();
  });

  test('跳到範圍外：夾在 0 到總長', () async {
    final p = solid();
    await p.seekTo(ms(99999));
    expect(p.status.position, ms(3000));
    await p.seekTo(ms(-5));
    expect(p.status.position, Duration.zero);
  });

  test('純色沒有大小；圖要等 open 之後才有大小', () async {
    expect(solid().status.width, 0);
    final img = StillPlayer.image(
      () async => const StillImage('/x.jpg', 2000, 3000),
      duration: ms(3000),
    );
    expect(img.status.width, 0);
    await img.open();
    expect((img.status.width, img.status.height), (2000, 3000));
  });

  test('圖做不出來：open 丟出原本的錯誤', () async {
    final img = StillPlayer.image(() async => throw StateError('壞圖'));
    await expectLater(img.open(), throwsA(isA<StateError>()));
  });

  test('速度、音量指令不出錯（靜止段沒有這些）', () async {
    final p = solid();
    await p.setSpeed(2);
    await p.setVolume(0);
    await p.setGain(2);
  });
}
