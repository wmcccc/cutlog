/// 匯入 GIF：當影片匯入（會動、可分割刪除改速度），預覽用 FFmpeg 轉的小檔，匯出讀原檔。
library;

import 'package:app/logic/clip.dart';
import 'package:app/media/gif_preview_maker.dart';
import 'package:app/ui/gif_previews.dart';
import 'package:app/ui/import_controller.dart';
import 'package:app/ui/timeline_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../media/fake_content_videos.dart';
import '../media/fake_gif_preview_maker.dart';
import '../media/fake_media_runner.dart';
import 'fake_trim.dart';
import 'fake_video_picker.dart';

const gif = 'content://media/picker/0/p/gif1';

class Env {
  Env({String? json}) {
    content.mimes[gif] = 'image/gif';
    runner = FakeMediaRunner(
      onFfmpeg: (args, c) async => throw StateError('不該執行 FFmpeg'),
      // 手機實測 anim.gif：0.7 秒、沒有位元率、沒有聲音
      onProbe: (args) => okResult(args, json ?? gifProbeJson()),
    );
    container = ProviderContainer.test(
      overrides: [
        ...trimOverrides(content: content, store: store, gifs: maker),
        videoPickerProvider.overrideWithValue(FakeVideoPicker(() async => gif)),
        mediaRunnerProvider.overrideWithValue(runner),
      ],
    );
  }

  final content = FakeContentVideos();
  final store = FakeTimelineStore();
  final maker = FakeGifPreviewMaker();
  late final FakeMediaRunner runner;
  late final ProviderContainer container;

  Future<void> pick() =>
      container.read(importControllerProvider.notifier).pick();

  ImportState get state => container.read(importControllerProvider);
  List<Clip> get clips => container.read(timelineControllerProvider).clips;
  Map<String, String> get index => container.read(gifPreviewsProvider);
}

void main() {
  test('選到 GIF：轉預覽小檔、拿長期權限、當影片加到最後面，長度＝GIF 長度', () async {
    final env = Env();
    await env.pick();

    expect(env.maker.made, [gif]);
    expect(env.content.taken, [gif]);
    expect(env.clips, hasLength(1));
    final clip = env.clips.single;
    expect(clip.type, ClipType.video, reason: 'GIF 當影片，不是新的類型');
    expect(clip.file, gif, reason: '存的是原檔；預覽小檔靠索引找');
    expect((clip.start, clip.end), (0, 42), reason: '0.7 秒＝42 格');
    expect(clip.speed, defaultSpeed);
    final state = env.state;
    expect(state, isA<ImportLoaded>());
    expect((state as ImportLoaded).info!.hasAudio, isFalse);
    expect(state.info!.isGif, isTrue);
  });

  test('做好的小檔記進索引，預覽才找得到', () async {
    final env = Env();
    await env.pick();
    expect(env.index, {gif: FakeGifPreviewMaker.pathOf(gif)});
  });

  test('轉檔失敗：不加入、不拿權限、不進索引，顯示完整錯誤', () async {
    final env = Env();
    env.maker.makeError = const GifPreviewException('Invalid data found XYZ');
    await env.pick();

    final state = env.state;
    expect(state, isA<ImportFailed>());
    expect((state as ImportFailed).message, contains('Invalid data found XYZ'));
    expect(env.clips, isEmpty);
    expect(env.content.taken, isEmpty);
    expect(env.index, isEmpty);
  });

  test('轉檔丟出沒預料的例外：也顯示完整錯誤（含 stack），沒加入', () async {
    final env = Env();
    env.maker.makeError = StateError('磁碟滿了');
    await env.pick();

    expect(env.state, isA<ImportFailed>());
    expect((env.state as ImportFailed).message, contains('磁碟滿了'));
    expect((env.state as ImportFailed).message, contains(gif));
    expect(env.clips, isEmpty);
    expect(env.content.taken, isEmpty);
  });

  test('拿不到長期權限：不加入，顯示完整錯誤', () async {
    final env = Env();
    env.content.takeError = StateError('權限滿了');
    await env.pick();

    expect(env.state, isA<ImportFailed>());
    expect((env.state as ImportFailed).message, contains('權限滿了'));
    expect(env.clips, isEmpty);
  });

  test('GIF 讀不到長度（ffprobe 失敗）：顯示完整錯誤，不轉檔、不拿權限', () async {
    final env = Env(json: 'not json');
    await env.pick();

    expect(env.state, isA<ImportFailed>());
    expect(env.maker.made, isEmpty);
    expect(env.content.taken, isEmpty);
    expect(env.clips, isEmpty);
  });

  test('GIF 太短（不到 1 格）：不加入', () async {
    final env = Env(json: gifProbeJson(duration: '0.005000'));
    await env.pick();

    expect(env.state, isA<ImportFailed>());
    expect((env.state as ImportFailed).message, contains('太短'));
    expect(env.maker.made, isEmpty);
    expect(env.clips, isEmpty);
  });

  test('加不進時間軸：把剛拿的權限放掉', () async {
    final env = Env();
    env.store.saveError = StateError('寫不進去');
    await env.pick();

    expect(env.state, isA<ImportFailed>());
    expect(env.content.released, [gif]);
    expect(env.clips, isEmpty);
  });
}
