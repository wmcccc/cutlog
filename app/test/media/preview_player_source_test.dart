import 'package:app/media/preview_player.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_player/video_player.dart';

void main() {
  setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.android);
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  test('一般路徑用「檔案」開', () {
    final controller = videoControllerFor('/a/中 文#1.mp4');
    expect(controller.dataSourceType, DataSourceType.file);
  });

  test('相簿位置（沒採用）也當成檔案開，不另外處理', () {
    final controller = videoControllerFor('content://media/picker/1');
    expect(controller.dataSourceType, DataSourceType.file);
  });
}
