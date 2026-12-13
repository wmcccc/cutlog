import 'dart:ui';

import 'package:app/logic/clip.dart';
import 'package:app/logic/sequence.dart';
import 'package:app/media/preview_player.dart';
import 'package:app/media/sequence_player.dart';
import 'package:app/media/still_player.dart';
import 'package:flutter_test/flutter_test.dart';

import '../ui/fake_preview_player.dart';

Duration ms(int v) => Duration(milliseconds: v);

const a = Clip(file: '/a.mp4', start: 0, end: 180); // 3 秒

void main() {
  late FakePlayerFactory players;
  late Duration now;
  late List<Clip> madeStills;
  Object? imageError;
  int imageW = 2000, imageH = 3000;

  setUp(() {
    players = FakePlayerFactory();
    now = Duration.zero;
    madeStills = [];
    imageError = null;
    imageW = 2000;
    imageH = 3000;
  });

  PreviewPlayer stillOf(Clip clip) {
    madeStills.add(clip);
    return switch (clip.type) {
      ClipType.black => StillPlayer.solid(const Color(0xFF000000)),
      ClipType.white => StillPlayer.solid(const Color(0xFFFFFFFF)),
      _ => StillPlayer.image(() async {
        if (imageError case final e?) throw e;
        return StillImage('/x.jpg', imageW, imageH);
      }),
    };
  }

  Future<SequencePlayer> load(List<Clip> list, [int frame = 0]) async {
    final s = SequencePlayer(
      list,
      players.call,
      stills: stillOf,
      clock: () => now,
      afterFrame: () async {},
    );
    await s.load(frame);
    await pumpEventQueue();
    return s;
  }

  test('影片→黑→影片：黑用時鐘走，到時間才換下一段', () async {
    final s = await load([a, Clip.black(frames: 90), a]);
    await s.play();
    final first = players.created.first;
    first.advanceTo(ms(3000), playing: true);
    await s.tick();
    expect(s.index, 1);
    expect(s.frame, 180);
    now = ms(700);
    await s.tick();
    expect(s.index, 1);
    expect(s.frame, 180 + 42); // 0.7 秒 = 42 格
    now = ms(1500);
    await s.tick();
    expect(s.index, 2);
    expect(s.frame, 270);
    expect(s.isBroken(1), isFalse);
  });

  test('黑的畫面是純色，不是影片播放器', () async {
    final s = await load([a, Clip.black(frames: 90), a], 200);
    expect(s.index, 1);
    expect(s.view, isA<StillPlayer>());
    expect(madeStills.single.type, ClipType.black);
  });

  test('拖到靜止段中間：停在那一格，之後從那裡接著走', () async {
    final s = await load([a, Clip.black(frames: 90), a]);
    await s.seek(230);
    expect(s.index, 1);
    expect(s.frame, 230);
    await s.play();
    now = ms(500); // 從 230 起再走 30 格 → 260
    await s.tick();
    expect(s.frame, 260);
  });

  test('整條只有黑白：能播、播到最後停住；畫面比例是 9:16', () async {
    final s = await load([Clip.black(frames: 60), Clip.white(frames: 60)]);
    expect(s.canvasAspect, closeTo(9 / 16, 1e-9));
    await s.play();
    now = ms(1000);
    await s.tick();
    expect(s.index, 1);
    now = ms(2000);
    await s.tick();
    expect(s.playing, isFalse);
    expect(s.frame, 120);
    expect(players.created, isEmpty);
  });

  test('第一段是黑：畫面比例看後面的影片', () async {
    final s = await load([Clip.black(frames: 60), a]);
    expect(s.canvasAspect, closeTo(1920 / 1080, 1e-9));
  });

  test('第一段是照片：畫面比例跟照片（轉正後 2000×3000）', () async {
    final s = await load([Clip.photo('/p.jpg', frames: 180), a]);
    expect(s.canvasAspect, closeTo(2 / 3, 1e-9));
  });

  test('照片讀不到：這段播不了、寫完整錯誤，時間到照樣接下一段', () async {
    imageError = StateError('Invalid data found');
    final s = await load([Clip.photo('/p.heic', frames: 60), a]);
    expect(s.isBroken(0), isTrue);
    expect(s.error, allOf(contains('/p.heic'), contains('Invalid data')));
    expect(s.view, isNull);
    await s.play();
    now = ms(1000);
    await s.tick();
    expect(s.index, 1);
  });

  test('一路播過「影片→黑→照片→定格→影片」：每段交界的格數對，最後影片從頭播', () async {
    const b = Clip(file: '/b.mp4', start: 30, end: 150);
    final s = await load([
      a,
      Clip.black(frames: 60),
      Clip.photo('/p.jpg', frames: 60),
      Clip.freeze('/c.mp4', at: 10, frames: 60),
      b,
    ]);
    await s.play();
    players.created.first.advanceTo(ms(3000), playing: true);
    await s.tick();
    expect((s.index, s.frame), (1, 180));
    now = ms(500);
    await s.tick();
    expect((s.index, s.frame), (1, 210));
    now = ms(1000);
    await s.tick();
    expect((s.index, s.frame), (2, 240));
    now = ms(2000);
    await s.tick();
    expect((s.index, s.frame), (3, 300));
    expect(madeStills.map((c) => c.type), contains(ClipType.freeze));
    now = ms(3000);
    await s.tick();
    expect((s.index, s.frame), (4, 360));
    final last = s.view as FakePreviewPlayer;
    expect(last.source, contains('/b.mp4'));
    expect(last.isPlaying, isTrue);
    expect(last.position, ms(500), reason: 'b 的剪點開頭第 30 格');
    for (var i = 1; i <= 3; i++) {
      expect(s.isBroken(i), isFalse);
    }
  });

  test('同一支影片：前半→定格→後半，各用各的播放器，後半從定格那格接', () async {
    final all = [
      const Clip(file: '/a.mp4', start: 0, end: 120),
      Clip.freeze('/a.mp4', at: 120, frames: 60),
      const Clip(file: '/a.mp4', start: 120, end: 240),
    ];
    final s = await load(all);
    await s.play();
    players.created.first.advanceTo(ms(2000), playing: true);
    await s.tick();
    expect(s.index, 1);
    expect(s.view, isA<StillPlayer>());
    expect(madeStills.single.freezeAt, 120);
    now = ms(1000);
    await s.tick();
    expect(s.index, 2);
    final back = s.view as FakePreviewPlayer;
    expect(back.isPlaying, isTrue);
    expect(back.position, ms(2000));
  });

  test('靜止段不受速度影響：總長照剪點格數', () async {
    final seq = Sequence([a, Clip.black(frames: 90)]);
    expect(seq.totalFrames, 270);
  });

  test('沒給靜止段的做法：該段播不了，寫原因（不是靜靜略過）', () async {
    final s = SequencePlayer(
      [a, Clip.black(frames: 60)],
      players.call,
      clock: () => now,
      afterFrame: () async {},
    );
    await s.load(200);
    expect(s.isBroken(1), isTrue);
    expect(s.error, contains('靜止'));
  });

  test('開頭是影片、播放中拖到黑再拖回影片：影片播放器重開、位置對', () async {
    final s = await load([a, Clip.black(frames: 90), a]);
    await s.seek(200);
    await s.seek(100);
    expect(s.index, 0);
    final v = s.view as FakePreviewPlayer;
    expect(v.position.inMilliseconds, closeTo(1667, 1));
  });
}
