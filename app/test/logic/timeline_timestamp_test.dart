// 時間戳設定跟著時間軸走：每個片段／文字的操作都要原樣帶著，復原才會連它一起回來。
import 'package:app/logic/clip.dart';
import 'package:app/logic/text_item.dart';
import 'package:app/logic/timeline_data.dart';
import 'package:app/logic/timestamp.dart';
import 'package:flutter_test/flutter_test.dart';

const custom = TimestampSettings(
  enabled: false,
  look: TextLook(x: 0.2, y: 0.1, size: 80),
);

Clip v(String f, int s, int e) => Clip(file: f, start: s, end: e);

TimelineData base() => TimelineData(
  clips: [v('a.mp4', 0, 600), v('b.mp4', 0, 600)],
  timestamp: custom,
);

void main() {
  test('預設是開著、預設樣式', () {
    expect(const TimelineData().timestamp, const TimestampSettings());
  });

  test('withTimestamp 只換設定，片段和文字不動', () {
    final d = base().addText(10, text: '字');
    final n = d.withTimestamp(const TimestampSettings());
    expect(n.timestamp, const TimestampSettings());
    expect(n.clips, d.clips);
    expect(n.texts, d.texts);
  });

  test('sameData：設定不同就不一樣（復原紀錄才會記）', () {
    final a = base();
    expect(sameData(a, a.withTimestamp(custom)), isTrue);
    expect(sameData(a, a.withTimestamp(const TimestampSettings())), isFalse);
    expect(
      sameData(
        a,
        a.withTimestamp(custom.copyWith(look: custom.look.copyWith(size: 81))),
      ),
      isFalse,
    );
  });

  group('每個操作都帶著設定', () {
    test('addText／removeText／updateText', () {
      var d = base().addText(0, text: '字');
      expect(d.timestamp, custom);
      d = d.updateText(0, text: '改');
      expect(d.timestamp, custom);
      d = d.moveText(0, 30);
      expect(d.timestamp, custom);
      d = d.resizeText(0, fromStart: false, frame: 120);
      expect(d.timestamp, custom);
      d = d.removeText(0);
      expect(d.timestamp, custom);
    });

    test('append／removeClip／moveClip／split／replaceClip', () {
      final d = base();
      expect(d.append(v('c.mp4', 0, 60)).timestamp, custom);
      expect(d.removeClip(0, d.clips[0]).timestamp, custom);
      expect(d.moveClip(0, 1, d.clips[0]).timestamp, custom);
      expect(d.split(0, d.clips[0], 100).timestamp, custom);
      expect(
        d.replaceClip(0, d.clips[0].copyWith(speed: 150)).timestamp,
        custom,
      );
    });

    test('insertAt／freezeAt', () {
      final d = base();
      expect(d.insertAt(100, Clip.black(frames: 60)).data.timestamp, custom);
      expect(d.freezeAt(0, 10, frames: 60).data.timestamp, custom);
    });

    test('片尾變短、文字被切時也帶著', () {
      final d = base().addText(500, text: '字');
      expect(d.removeClip(1, d.clips[1]).timestamp, custom);
    });
  });
}
