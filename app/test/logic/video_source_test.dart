import 'package:app/logic/video_source.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('相簿位置（content URI）', () {
    expect(isContentUri('content://media/picker/0/x/media/1000'), isTrue);
    expect(isContentUri('content://a/中文 空白'), isTrue);
  });

  test('不是相簿位置', () {
    for (final s in [
      '',
      '/sdcard/a.mp4',
      'content://',
      'content:/a/b',
      'CONTENT://a/b',
      ' content://a/b',
      'file:///a.mp4',
      'https://a/b.mp4',
      '/content://a',
      'content://a/\u0000',
    ]) {
      expect(isContentUri(s), isFalse, reason: s);
    }
  });
}
