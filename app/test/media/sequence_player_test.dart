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
  group('速度與音量', speedVolumeTests);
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

  test('載入到後面的段：過程中位置不能先掉回 0 格再跳過去', () async {
    final sequence = SequencePlayer(
      clips,
      players.call,
      clock: () => now,
      afterFrame: () async {},
    );
    final seen = <int>[];
    sequence.addListener(() => seen.add(sequence.frame));
    await sequence.load(250); // 第二段（整條第 180 格起）裡
    await pumpEventQueue();
    expect(seen, isNotEmpty);
    expect(seen, everyElement(250));
    expect(sequence.frame, 250);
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

  // 手機實測：播到底後位置停在影片長度少 1ms，播放器自己停了
  test('播放器說播完了、位置卻差 1ms 到底：照樣換段', () async {
    players = FakePlayerFactory(
      (source) => FakePreviewPlayer(source, duration: ms(4000)),
    );
    final sequence = await load();
    await sequence.play();
    of('/a.mp4')
      ..position = ms(3999)
      ..isPlaying = false
      ..completed = true;
    await sequence.tick();
    expect(sequence.index, 1);
    expect(of('/b.mp4').isPlaying, isTrue);
  });

  test('最後一段播完了、位置差 1ms 到底：停在結尾', () async {
    players = FakePlayerFactory(
      (source) => FakePreviewPlayer(source, duration: ms(3000)),
    );
    final sequence = await load([clips[2]]);
    await sequence.play();
    of('/c.mp4')
      ..position = ms(2999)
      ..completed = true;
    await sequence.tick();
    expect(sequence.playing, isFalse);
    expect(sequence.frame, 180);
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

  test('換畫面還沒完成（切到背景不再畫）時按暫停：聲音馬上停', () async {
    final frame = Completer<void>();
    final sequence = SequencePlayer(
      clips,
      players.call,
      clock: () => now,
      afterFrame: () => frame.future,
    );
    await sequence.load();
    await sequence.play();
    of('/a.mp4').position = ms(4000);
    final ticking = sequence.tick();
    await pumpEventQueue();
    expect(of('/b.mp4').isPlaying, isTrue);

    final pausing = sequence.pause();
    await pumpEventQueue();
    expect(of('/b.mp4').isPlaying, isFalse);
    expect(sequence.playing, isFalse);
    frame.complete();
    await Future.wait([ticking, pausing]);
    expect(of('/b.mp4').isPlaying, isFalse);
  });

  test('等下一段開好時按暫停：開好後不會自己播起來', () async {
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
    final pausing = sequence.pause();
    gate.complete();
    await Future.wait([ticking, pausing]);
    expect(of('/b.mp4').isPlaying, isFalse);
    expect(sequence.playing, isFalse);
    expect(sequence.index, 1);

    await sequence.play();
    expect(of('/b.mp4').isPlaying, isTrue);
  });

  test('按播放馬上又按暫停：最後是停著', () async {
    final sequence = await load();
    final playing = sequence.play();
    final pausing = sequence.pause();
    await Future.wait([playing, pausing]);
    expect(sequence.playing, isFalse);
    expect(of('/a.mp4').isPlaying, isFalse);
  });

  test('可以直接載入在中間的位置，不用先開第一段以外的多餘播放器', () async {
    final sequence = SequencePlayer(
      clips,
      players.call,
      clock: () => now,
      afterFrame: () async {},
    );
    await sequence.load(200);
    await pumpEventQueue();
    expect(sequence.frame, 200);
    expect(sequence.index, 1);
    // 第一段只為了決定畫面比例開一下
    expect(of('/a.mp4').closed, isTrue);
    expect(sequence.canvasAspect, 1920 / 1080);
  });

  test('剪點開頭超過影片長度：當成這段播不了', () async {
    players = FakePlayerFactory(
      (source) => FakePreviewPlayer(source, duration: ms(1500)),
    );
    final sequence = await load();
    await sequence.seek(200);
    expect(sequence.view, isNull);
    expect(sequence.error, contains('剪點'));
  });

  test('只有一段：沒有下一段，播完停在結尾', () async {
    final sequence = await load([clips.first]);
    expect(players.created.length, 1);
    expect(sequence.standbyView, isNull);
    await sequence.play();
    of('/a.mp4').position = ms(4000);
    await sequence.tick();
    expect(sequence.playing, isFalse);
    expect(sequence.frame, 180);
  });

  test('相鄰兩段是同一支影片：各用一個播放器接', () async {
    final sequence = await load(const [
      Clip(file: '/a.mp4', start: 0, end: 60),
      Clip(file: '/a.mp4', start: 120, end: 180),
    ]);
    await sequence.play();
    final first = players.created[0];
    first.position = ms(1000);
    await sequence.tick();
    await pumpEventQueue();
    expect(sequence.view, same(players.created[1]));
    // 提早起播的：從剪點前 110ms 跑起（假播放器不會自己往前走）
    expect(players.created[1].position, ms(1890));
    expect(players.created[1].isPlaying, isTrue);
    expect(first.closed, isTrue);
  });

  test('全部打不開：照時間走到底，每段有自己的錯誤', () async {
    players = FakePlayerFactory(
      (source) => FakePreviewPlayer(source, openError: StateError('不見了')),
    );
    final sequence = await load();
    expect(sequence.canvasAspect, isNull);
    await sequence.play();
    for (var i = 0; i < 3; i++) {
      expect(sequence.error, contains('第 ${i + 1} 段'));
      now += ms(3000);
      await sequence.tick();
      await pumpEventQueue();
    }
    expect(sequence.playing, isFalse);
    expect(sequence.frame, 540);
  });

  test('播放中跳轉：新位置接著播', () async {
    final sequence = await load();
    await sequence.play();
    await sequence.seek(400);
    expect(sequence.playing, isTrue);
    expect(sequence.view!.status.isPlaying, isTrue);
  });

  test('關掉之後再叫任何操作都沒事', () async {
    final sequence = await load();
    await sequence.close();
    await sequence.play();
    await sequence.pause();
    await sequence.seek(10);
    await sequence.tick();
    expect(players.created.every((p) => p.closed), isTrue);
  });

  test('要關掉的播放器，關之前一定先通知畫面不要再用它', () async {
    final shown = <Object?>[];
    final closedWhileShown = <String>[];
    players = FakePlayerFactory((source) {
      final player = FakePreviewPlayer(source);
      player.onClose = () {
        if (shown.contains(player)) closedWhileShown.add(source);
      };
      return player;
    });
    final sequence = await load();
    void remember() => shown
      ..clear()
      ..addAll([sequence.view, sequence.standbyView]);
    sequence.addListener(remember);
    remember();

    await sequence.seek(400); // 跳到第三段：原本墊著的第二段要丟掉
    await pumpEventQueue();
    remember();
    await sequence.seek(0);
    await pumpEventQueue();
    await sequence.seek(90); // 同一支裡跳
    await pumpEventQueue();
    await sequence.play();
    players.created.lastWhere((p) => p.source == '/a.mp4').position = ms(4000);
    await sequence.tick();
    await pumpEventQueue();
    expect(closedWhileShown, isEmpty);
  });

  test('關掉：所有播放器都關', () async {
    final sequence = await load();
    await sequence.close();
    expect(players.created.every((p) => p.closed), isTrue);
  });
}

// 變速、音量：每段 3 秒原片
void speedVolumeTests() {
  late FakePlayerFactory players;
  late Duration now;

  setUp(() {
    players = FakePlayerFactory();
    now = Duration.zero;
  });

  Future<SequencePlayer> load(List<Clip> list, [int frame = 0]) async {
    final sequence = SequencePlayer(
      list,
      players.call,
      clock: () => now,
      afterFrame: () async {},
    );
    await sequence.load(frame);
    await pumpEventQueue();
    return sequence;
  }

  FakePreviewPlayer of(String source) =>
      players.created.lastWhere((p) => p.source == source);

  const a = Clip(file: '/a.mp4', start: 60, end: 240, speed: 150, volume: 50);
  const b = Clip(file: '/b.mp4', start: 0, end: 180, speed: 50, volume: 200);
  const c = Clip(file: '/c.mp4', start: 0, end: 180, volume: 0);

  test('打開時就設好速度和放大倍數；下一段也先設好，但靜音', () async {
    await load([a, b]);
    expect(of('/a.mp4').speed, 1.5);
    expect(of('/a.mp4').gain, 1);
    expect(of('/a.mp4').volume, 0.5);
    expect(of('/b.mp4').speed, 0.5);
    expect(of('/b.mp4').gain, 2);
    expect(of('/b.mp4').volume, 0); // 還沒輪到：靜音
  });

  test('換段後音量是那段的設定（不是寫死 1）；音量 0 的段換段後仍然靜音', () async {
    final sequence = await load([a, b, c]);
    await sequence.play();
    of('/a.mp4').position = ms(4000);
    await sequence.tick();
    await pumpEventQueue();
    expect(sequence.index, 1);
    expect(of('/b.mp4').volume, 1); // 200% = 靜音鈕放開 1 ＋放大 2
    expect(of('/b.mp4').gain, 2);

    of('/b.mp4').position = ms(3000);
    await sequence.tick();
    await pumpEventQueue();
    expect(sequence.index, 2);
    expect(of('/c.mp4').volume, 0);
  });

  test('整條位置換算：2 倍的段，原片走 1.5 秒 = 時間軸走 1 秒', () async {
    final sequence = await load([a, b]);
    await sequence.play();
    // a 剪點從 1 秒開始；原片到 2.5 秒 = 走了 1.5 秒 = 時間軸 1 秒 = 60 格
    of('/a.mp4').position = ms(2500);
    await sequence.tick();
    expect(sequence.frame, 60);
  });

  test('提早起播的時間用實際經過時間：快轉的段提早更多（原片時間 ×速度）', () async {
    final sequence = await load([a, b]);
    await sequence.play();
    final next = of('/b.mp4');
    // 實際提早 = 140ms ＋ b 的 110ms 預跑要走的實際時間
    // b 從第 0 格：預跑 0 → 實際 140ms；a 1.5 倍 → 原片 210ms；a 結尾 4000ms
    of('/a.mp4').position = ms(3780);
    await sequence.tick();
    expect(next.isPlaying, isFalse);
    of('/a.mp4').position = ms(3790);
    await sequence.tick();
    expect(next.isPlaying, isTrue);
  });

  test('同一支影片切開的相鄰兩段速度不同：跳到後一段時換成後一段的速度和音量', () async {
    const first = Clip(file: '/a.mp4', start: 0, end: 120, speed: 200);
    const second = Clip(
      file: '/a.mp4',
      start: 120,
      end: 240,
      speed: 50,
      volume: 150,
    );
    final sequence = await load([first, second]);
    final p = players.created.first;
    expect(p.speed, 2);
    await sequence.seek(sequence.sequence.startOf(1) + 5);
    await pumpEventQueue();
    expect(sequence.index, 1);
    expect(p.speed, 0.5);
    expect(p.gain, 1.5);
    expect(p.volume, 1);
    expect(sequence.view, same(p));
  });

  test('打不開的段開 2 倍：120 格的原片，1 秒（時鐘）就播完', () async {
    players = FakePlayerFactory(
      (s) => FakePreviewPlayer(s, openError: s == '/bad.mp4' ? 'x' : null),
    );
    const bad = Clip(file: '/bad.mp4', start: 0, end: 120, speed: 200);
    final sequence = await load([bad, c]);
    await sequence.play();
    now = ms(500);
    await sequence.tick();
    expect(sequence.index, 0);
    expect(sequence.frame, 30); // 時間軸過了 0.5 秒
    now = ms(1000);
    await sequence.tick();
    await pumpEventQueue();
    expect(sequence.index, 1);
  });
}
