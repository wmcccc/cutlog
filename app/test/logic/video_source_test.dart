import 'package:app/logic/video_source.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('相簿位置（content URI）', () {
    for (final source in [
      'content://media/picker/0/com.android.providers.media.photopicker/media/1000',
      'content://com.android.providers.media.documents/document/video%3A123',
    ]) {
      expect(isContentUri(source), isTrue, reason: source);
    }
  });

  test('一般路徑、其他寫法都不算', () {
    for (final source in [
      '/data/a.mp4',
      '/content://a',
      'file:///a.mp4',
      'CONTENT://a',
      'content:',
      '',
      ' content://a',
    ]) {
      expect(isContentUri(source), isFalse, reason: source);
    }
  });
}
