import 'package:app/logic/clip.dart';
import 'package:app/logic/timeline.dart';
import 'package:flutter_test/flutter_test.dart';

const a = Clip(file: '/videos/a.mp4', start: 0, end: 862);
const b = Clip(file: 'content://media/7', start: 12, end: 301);
const c = Clip(file: '/videos/c.mp4', start: 0, end: 120);
const d4 = Clip(file: '/videos/d.mp4', start: 5, end: 65);

List<String> names(List<Clip> clips) => [
  for (final x in clips) '${x.file} ${x.start}-${x.end}',
];

void main() {
  group('換順序 moveClip', () {
    final all = [a, b, c, d4];

    test('往後移：to 是移完後的位置', () {
      expect(names(moveClip(all, 0, 2, a)), names([b, c, a, d4]));
    });

    test('往前移', () {
      expect(names(moveClip(all, 3, 1, d4)), names([a, d4, b, c]));
    });

    test('移到最前面、移到最後面', () {
      expect(names(moveClip(all, 2, 0, c)), names([c, a, b, d4]));
      expect(names(moveClip(all, 1, 3, b)), names([a, c, d4, b]));
    });

    test('原位不動：內容一樣', () {
      expect(names(moveClip(all, 1, 1, b)), names(all));
    });

    test('只有 1 段', () {
      expect(names(moveClip([a], 0, 0, a)), names([a]));
      expect(() => moveClip([a], 0, 1, a), throwsA(isA<ClipException>()));
    });

    test('總長不變、每段都還在', () {
      final moved = moveClip(all, 0, 3, a);
      expect(moved.length, all.length);
      expect(
        moved.fold<int>(0, (s, x) => s + x.end - x.start),
        all.fold<int>(0, (s, x) => s + x.end - x.start),
      );
    });

    test('靜止段：類型、定格那格跟著移；兩個一樣的黑畫面照索引移', () {
      final black = Clip.black(frames: 60);
      final freeze = Clip.freeze('/videos/a.mp4', at: 30, frames: 180);
      final moved = moveClip([black, a, freeze, black], 2, 0, freeze);
      expect(moved.map((x) => x.type), [
        ClipType.freeze,
        ClipType.black,
        ClipType.video,
        ClipType.black,
      ]);
      expect(moved.first.freezeAt, 30);
      final again = moveClip(moved, 3, 1, black);
      expect(again.map((x) => x.type), [
        ClipType.freeze,
        ClipType.black,
        ClipType.black,
        ClipType.video,
      ]);
    });

    test('同一支影片切出的兩段：只移指定的那一段', () {
      const first = Clip(file: '/v.mp4', start: 0, end: 100);
      const second = Clip(file: '/v.mp4', start: 100, end: 300);
      expect(
        names(moveClip([first, second, c], 0, 1, first)),
        names([second, first, c]),
      );
    });

    test('兩段內容完全一樣（同一支匯入兩次）：照索引移，結果內容相同但不出錯', () {
      final moved = moveClip([b, b, c], 1, 2, b);
      expect(names(moved), names([b, c, b]));
    });

    test('索引超出範圍：丟錯，不改', () {
      expect(() => moveClip(all, -1, 0, a), throwsA(isA<ClipException>()));
      expect(() => moveClip(all, 4, 0, a), throwsA(isA<ClipException>()));
      expect(() => moveClip(all, 0, 4, a), throwsA(isA<ClipException>()));
      expect(() => moveClip(all, 0, -1, a), throwsA(isA<ClipException>()));
    });

    test('畫面上那段跟時間軸對不上：丟錯，不移錯段', () {
      expect(() => moveClip(all, 0, 2, b), throwsA(isA<ClipException>()));
      const stale = Clip(file: '/videos/a.mp4', start: 0, end: 800);
      expect(() => moveClip(all, 0, 2, stale), throwsA(isA<ClipException>()));
    });

    test('不改傳進來的清單', () {
      final copy = [...all];
      moveClip(all, 0, 3, a);
      expect(names(all), names(copy));
    });
  });
}
