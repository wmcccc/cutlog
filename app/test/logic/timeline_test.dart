import 'package:app/logic/clip.dart';
import 'package:app/logic/timeline.dart';
import 'package:flutter_test/flutter_test.dart';

const a = Clip(file: '/v/a.mp4', start: 0, end: 120);
const b = Clip(file: '/v/b.mp4', start: 60, end: 300);
const c = Clip(file: '/v/c.mp4', start: 0, end: 10);

final throwsClip = throwsA(isA<ClipException>());

void main() {
  group('加一段', () {
    test('空的時間軸加一段', () {
      expect(appendClip(const [], a), [a]);
    });

    test('加在最後面，原本的順序不變', () {
      expect(appendClip(const [a, b], c), [a, b, c]);
    });

    test('同一支影片可以出現兩次', () {
      expect(appendClip(const [a], a), [a, a]);
    });

    test('不改到傳進來的清單', () {
      final old = [a];
      appendClip(old, b);
      expect(old, [a]);
    });
  });

  group('改其中一段', () {
    const trimmed = Clip(file: '/v/b.mp4', start: 90, end: 200);

    test('只換那一段', () {
      expect(replaceClip(const [a, b, c], 1, trimmed), [a, trimmed, c]);
    });

    test('沒有那一段：丟錯', () {
      expect(() => replaceClip(const [], 0, a), throwsClip);
      expect(() => replaceClip(const [a], 1, a), throwsClip);
      expect(() => replaceClip(const [a], -1, a), throwsClip);
    });

    test('那一段已經是別支影片：丟錯，不改錯段', () {
      expect(() => replaceClip(const [a, b], 0, trimmed), throwsClip);
    });

    test('不改到傳進來的清單', () {
      final old = [a, b];
      replaceClip(old, 1, trimmed);
      expect(old, [a, b]);
    });
  });
}
