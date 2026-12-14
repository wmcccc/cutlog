import 'package:app/logic/clip.dart';
import 'package:app/logic/edit_history.dart';
import 'package:app/logic/timeline.dart';
import 'package:app/logic/timeline_data.dart';
import 'package:flutter_test/flutter_test.dart';

const a = Clip(file: '/videos/rec_1.mp4', start: 0, end: 862);
const b = Clip(file: 'content://media/7', start: 12, end: 301);

TimelineData td(List<Clip> clips) => TimelineData(clips: clips);

List<String> d(List<Clip> clips) => [
  for (final c in clips) '${c.file} ${c.start}-${c.end}',
];

void main() {
  group('分割', () {
    test('切成兩段，接起來等於原本', () {
      expect(d(splitClip([a, b], 1, b, 100)), [
        d([a]).single,
        'content://media/7 12-100',
        'content://media/7 100-301',
      ]);
    });

    test('兩半都要至少 0.1 秒（6 格）', () {
      expect(canSplitAt(b, 12 + 6), isTrue);
      expect(canSplitAt(b, 301 - 6), isTrue);
      expect(canSplitAt(b, 12 + 5), isFalse);
      expect(canSplitAt(b, 301 - 5), isFalse);
      expect(canSplitAt(b, 0), isFalse);
      expect(canSplitAt(b, 900), isFalse);
      expect(() => splitClip([b], 0, b, 17), throwsA(isA<ClipException>()));
    });

    test('那一段跟畫面上的不一樣：丟錯，不切', () {
      const shown = Clip(file: 'content://media/7', start: 20, end: 301);
      expect(
        () => splitClip([b], 0, shown, 100),
        throwsA(isA<ClipException>()),
      );
      expect(() => splitClip([b], 1, b, 100), throwsA(isA<ClipException>()));
    });
  });

  group('刪除', () {
    test('只刪那一段', () {
      expect(d(removeClip([a, b, a], 1, b)), d([a, a]));
    });

    test('那一段不是畫面上那段：丟錯，不刪', () {
      expect(() => removeClip([a, b], 0, b), throwsA(isA<ClipException>()));
      expect(() => removeClip([a], 3, a), throwsA(isA<ClipException>()));
    });
  });

  group('復原紀錄', () {
    test('復原、重做可以連續做', () {
      final history = EditHistory();
      history.record(td([]), td([a]));
      history.record(td([a]), td([a, b]));
      expect(d(history.undoTarget!.clips), d([a]));
      history.undone(td([a, b]));
      expect(d(history.undoTarget!.clips), isEmpty);
      history.undone(td([a]));
      expect(history.undoTarget, isNull);
      expect(d(history.redoTarget!.clips), d([a]));
      history.redone(td([]));
      expect(d(history.redoTarget!.clips), d([a, b]));
    });

    test('沒有改到東西不記', () {
      final history = EditHistory();
      history.record(td([a]), td([a]));
      expect(history.undoTarget, isNull);
    });

    test('復原後做了新動作：不能重做舊的', () {
      final history = EditHistory();
      history.record(td([]), td([a]));
      history.undone(td([a]));
      history.record(td([]), td([b]));
      expect(history.redoTarget, isNull);
    });

    test('紀錄裡用到的影片（縮圖、權限要留著）；清掉後是空的', () {
      final history = EditHistory();
      history.record(td([a, b]), td([a]));
      expect(history.files, {a.file, b.file});
      history.clear();
      expect(history.files, isEmpty);
      expect(history.undoTarget, isNull);
    });
  });
}
