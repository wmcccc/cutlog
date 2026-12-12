import 'package:app/logic/clip.dart';
import 'package:app/ui/import_controller.dart';
import 'package:app/ui/timeline_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../media/fake_content_videos.dart';
import '../media/fake_media_runner.dart';
import 'fake_trim.dart';
import 'fake_video_picker.dart';

const photo = 'content://media/picker/0/p/1';

class Env {
  Env({
    String? mime = 'image/jpeg',
    this.photoOk = true,
    String size = '2000,3000\n',
  }) {
    content.mimes[photo] = mime;
    runner = FakeMediaRunner(
      onFfmpeg: (args, c) async => photoOk
          ? okResult(args)
          : failedResult(args, output: 'Invalid data found'),
      onProbe: (args) => okResult(args, size),
    );
    container = ProviderContainer.test(
      overrides: [
        ...trimOverrides(content: content, store: store),
        videoPickerProvider.overrideWithValue(
          FakeVideoPicker(() async => photo),
        ),
        mediaRunnerProvider.overrideWithValue(runner),
      ],
    );
  }

  final content = FakeContentVideos();
  final store = FakeTimelineStore();
  final bool photoOk;
  late final FakeMediaRunner runner;
  late final ProviderContainer container;

  Future<void> pick() =>
      container.read(importControllerProvider.notifier).pick();

  ImportState get state => container.read(importControllerProvider);
  List<Clip> get clips => container.read(timelineControllerProvider).clips;
}

void main() {
  test('選到照片：加到時間軸最後面（預設 3 秒）、拿長期權限、打開它', () async {
    final env = Env();
    await env.pick();
    expect(env.clips, hasLength(1));
    final clip = env.clips.single;
    expect(clip.type, ClipType.photo);
    expect(clip.file, photo);
    expect(clipFrames(clip), 180);
    expect(env.content.taken, [photo]);
    final state = env.state;
    expect(state, isA<ImportLoaded>());
    expect((state as ImportLoaded).info, isNull);
    expect(state.clip.type, ClipType.photo);
  });

  test('系統分不出類型：不加入，顯示完整錯誤，不拿權限', () async {
    for (final mime in <String?>[null, '', 'application/octet-stream']) {
      final env = Env(mime: mime);
      await env.pick();
      final state = env.state;
      expect(state, isA<ImportFailed>(), reason: '$mime');
      expect((state as ImportFailed).message, contains(photo));
      expect(state.message, contains('分不出'));
      expect(env.clips, isEmpty);
      expect(env.content.taken, isEmpty);
    }
  });

  test('照片讀不了（FFmpeg 失敗）：顯示完整錯誤，沒加入、沒拿權限', () async {
    final env = Env(photoOk: false);
    await env.pick();
    final state = env.state;
    expect(state, isA<ImportFailed>());
    expect((state as ImportFailed).message, contains('Invalid data found'));
    expect(state.message, contains(photo));
    expect(env.clips, isEmpty);
    expect(env.content.taken, isEmpty);
  });

  test('向系統問類型時出錯：顯示完整錯誤', () async {
    final env = Env()..content.mimeError = StateError('查不到');
    await env.pick();
    expect(env.state, isA<ImportFailed>());
    expect((env.state as ImportFailed).message, contains('查不到'));
    expect(env.clips, isEmpty);
  });

  test('GIF 還不能匯入（小項 9 才做）：說清楚，不加入', () async {
    final env = Env(mime: 'image/gif');
    await env.pick();
    expect(env.state, isA<ImportFailed>());
    expect((env.state as ImportFailed).message, contains('GIF'));
    expect(env.clips, isEmpty);
  });
}
