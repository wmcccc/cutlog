import 'package:app/media/video_picker.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_content_videos.dart';

void main() {
  late FakeContentVideos videos;
  setUp(() => videos = FakeContentVideos());

  test('98. 回傳相簿位置；按取消是 null', () async {
    final picker = ContentUriVideoPicker(videos);
    videos.picked = 'content://media/picker/1';
    expect(await picker.pickVideo(), 'content://media/picker/1');
    videos.picked = null;
    expect(await picker.pickVideo(), isNull);
  });

  test('101. 空白或不是 content:// → 丟出含原值的錯誤', () async {
    for (final bad in ['', '   ', '/data/a.mp4', 'file:///a.mp4']) {
      videos.picked = bad;
      await expectLater(
        ContentUriVideoPicker(videos).pickVideo(),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            allOf(contains('相簿位置'), contains('「$bad」')),
          ),
        ),
        reason: bad,
      );
    }
  });
}
