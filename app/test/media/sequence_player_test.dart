import 'dart:async';

import 'package:app/logic/clip.dart';
import 'package:app/media/sequence_player.dart';
import 'package:flutter_test/flutter_test.dart';

import '../ui/fake_preview_player.dart';

// 每段 3 秒（180 格）
const clips = [
  Clip(file: '/a.mp4', start: 60, end: 240),
  Clip(file: '/b.mp4', start: 120, end: 300),
  Clip(file: '/c.mp4', start: 0, end: 180),
];

Duration ms(int value) => Duration(milliseconds: value);

void main() {
  late FakePlayerFactory players;
  late Duration now;

  setUp(() {
    players = FakePlayerFactory();
    now = Duration.zero;
  });

  Future<SequencePlayer> load([List<Clip> list = clips]) async {
    final sequence = SequencePlayer(
      list,
      players.call,
      clock: () => now,
      afterFrame: () async {},
    );
    await sequence.load();
    await pumpEventQueue();
    return sequence;
  }

  FakePreviewPlayer of(String source) =>
      players.created.lastWhere((p) => p.source == source);

  test('載入：第一段停在剪點開頭，下一段靜音、停在剪點前 110ms', () async {
    final sequence = await load();
    expect(players.created.map((p) => p.source), ['/a.mp4', '/b.mp4']);
    expect(of('/a.mp4').position, ms(1000));
    expect(of('/b.mp4').position, ms(1890));
    expect(of('/b.mp4').volume, 0);
    expect(of('/b.mp4').isPlaying, isFalse);
    expect(sequence.frame, 0);
    expect(sequence.view, same(of('/a.mp4')));
    expect(sequence.standbyView, same(of('/b.mp4')));
  });

  test('接縫：結尾前 250ms 下一段先靜音起播，到結尾換過去並開聲音', () async {
    final sequence = await load();
    await sequence.play();
    final a = of('/a.mp4');
    final b = of('/b.mp4');

    a.position = ms(3700);
    await sequence.tick();
    expect(b.isPlaying, isFalse);

    a.position = ms(3750);
    await sequence.tick();
    expect(b.isPlaying, isTrue);
    expect(b.volume, 0);
    expect(sequence.view, same(a));

    a.position = ms(4000);
    await sequence.tick();
    await pumpEventQueue();
    expect(sequence.view, same(b));
    expect(b.volume, 1);
    expect(a.closed, isTrue);
    expect(sequence.index, 1);
    expect(sequence.standbyView, same(of('/c.mp4')));
  });

  test('下一段從影片第 0 格開始：沒東西可往前抓，提早 140ms 起播', () async {
    final sequence = await load();
    await sequence.seek(180);
    await pumpEventQueue();
    await sequence.play();
    final b = of('/b.mp4');
    final c = of('/c.mp4');
    expect(c.position, Duration.zero);

    b.position = ms(4850);
    await sequence.tick();
    expect(c.isPlaying, isFalse);
    b.position = ms(4860);
    await sequence.tick();
    expect(c.isPlaying, isTrue);
  });

  test('下一段到結尾時還沒開好：等開好，跳到剪點開頭再播', () async {
    final gate = Completer<void>();
    players = FakePlayerFactory(
      (source) =>
          FakePreviewPlayer(source, openGate: source == '/b.mp4' ? gate : null),
    );
    final sequence = await load();
    await sequence.play();
    of('/a.mp4').position = ms(4000);
    final ticking = sequence.tick();
    await pumpEventQueue();
    // 等的時候舊的要停住，不能播到剪掉的部分
    expect(of('/a.mp4').isPlaying, isFalse);
    gate.complete();
    await ticking;
    final b = of('/b.mp4');
    expect(sequence.view, same(b));
    expect(b.position, ms(2000));
    expect(b.isPlaying, isTrue);
    expect(b.volume, 1);
  });

  test('打不開的片段：顯示完整錯誤，時間到接著播下一段', () async {
    players = FakePlayerFactory(
      (source) => FakePreviewPlayer(
        source,
        openError: source == '/b.mp4' ? StateError('檔案不見了') : null,
      ),
    );
    final sequence = await load();
    await sequence.play();
    of('/a.mp4').position = ms(4000);
    await sequence.tick();
    await pumpEventQueue();

    expect(sequence.index, 1);
    expect(sequence.view, isNull);
    expect(sequence.error, contains('第 2 段'));
    expect(sequence.error, contains('/b.mp4'));
    expect(sequence.error, contains('檔案不見了'));

    now += ms(1000);
    await sequence.tick();
    expect(sequence.frame, 240);

    now += ms(2000);
    await sequence.tick();
    expect(sequence.index, 2);
    expect(sequence.error, isNull);
    expect(of('/c.mp4').isPlaying, isTrue);
  });

  test('播到最後停在結尾；再按播放從頭來', () async {
    final sequence = await load();
    await sequence.seek(360);
    await sequence.play();
    of('/c.mp4').position = ms(3000);
    await sequence.tick();
    expect(sequence.playing, isFalse);
    expect(sequence.frame, 540);
    expect(of('/c.mp4').isPlaying, isFalse);

    await sequence.play();
    expect(sequence.index, 0);
    expect(sequence.playing, isTrue);
    expect(of('/a.mp4').position, ms(1000));
  });

  test('原片比剪點短一點：播到影片底就換段', () async {
    players = FakePlayerFactory(
      (source) => FakePreviewPlayer(source, duration: ms(3990)),
    );
    final sequence = await load();
    await sequence.play();
    of('/a.mp4').position = ms(3990);
    await sequence.tick();
    expect(sequence.index, 1);
  });

  test('跳轉：同一支影片沿用播放器，別支就開新的、關舊的', () async {
    final sequence = await load();
    final a = of('/a.mp4');
    await sequence.seek(90);
    expect(sequence.view, same(a));
    expect(a.position, ms(2500));

    await sequence.seek(400);
    await pumpEventQueue();
    expect(sequence.index, 2);
    // 整條第 400 格 = 第 3 段的第 40 格
    expect(
      sequence.view!.status.position,
      const Duration(microseconds: 666667),
    );
    expect(a.closed, isTrue);
    expect(sequence.frame, 400);
  });

  test('連續跳很多次：只做最後一次', () async {
    final sequence = await load();
    final first = sequence.seek(400);
    final last = sequence.seek(200);
    await Future.wait([first, last]);
    expect(sequence.frame, 200);
    expect(sequence.index, 1);
    // 第 3 段只被開過一次（當下一段），沒有真的跳過去
    expect(players.created.map((p) => p.source), [
      '/a.mp4',
      '/b.mp4',
      '/c.mp4',
    ]);
    expect(sequence.view, same(of('/b.mp4')));
  });

  test('下一段已經起播時按暫停：兩段都停，下一段退回剪點前', () async {
    final sequence = await load();
    await sequence.play();
    of('/a.mp4').position = ms(3800);
    await sequence.tick();
    await sequence.pause();
    expect(of('/a.mp4').isPlaying, isFalse);
    expect(of('/b.mp4').isPlaying, isFalse);
    expect(of('/b.mp4').position, ms(1890));
    expect(sequence.playing, isFalse);
  });

  test('畫面比例跟第一段，之後換段不變', () async {
    players = FakePlayerFactory(
      (source) => FakePreviewPlayer(
        source,
        width: source == '/a.mp4' ? 1080 : 1920,
        height: source == '/a.mp4' ? 1920 : 1080,
      ),
    );
    final sequence = await load();
    await sequence.seek(200);
    expect(sequence.canvasAspect, 1080 / 1920);
  });

  test('前兩段打不開：一載入畫面比例就用第一個打得開的', () async {
    players = FakePlayerFactory(
      (source) => FakePreviewPlayer(
        source,
        width: 1080,
        height: 1920,
        openError: source == '/c.mp4' ? null : StateError('檔案不見了'),
      ),
    );
    final sequence = await load();
    expect(sequence.canvasAspect, 1080 / 1920);
    expect(sequence.index, 0);
  });

  test('快到結尾時位置四捨五入到接縫上：仍算在目前這段', () async {
    final sequence = await load();
    await sequence.play();
    of('/a.mp4').position = ms(3995);
    await sequence.tick();
    expect(sequence.index, 0);
    expect(sequence.frame, 179);
  });

  test('播到一半播放器出錯：顯示錯誤，剩下的時間走完接下一段', () async {
    final sequence = await load();
    await sequence.play();
    final a = of('/a.mp4');
    a.position = ms(2000);
    await sequence.tick();
    a.fail('解碼失敗');
    await sequence.tick();
    expect(sequence.view, isNull);
    expect(sequence.error, contains('解碼失敗'));

    now += ms(2000);
    await sequence.tick();
    expect(sequence.index, 1);
    expect(of('/b.mp4').isPlaying, isTrue);
  });

  test('關掉：所有播放器都關', () async {
    final sequence = await load();
    await sequence.close();
    expect(players.created.every((p) => p.closed), isTrue);
  });
}
