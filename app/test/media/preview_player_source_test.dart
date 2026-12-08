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

  test('相簿位置用 content URI 開，字串原封不動', () {
    const uri = 'content://media/picker/0/a%20b/media/1000';
    final controller = videoControllerFor(uri);
    expect(controller.dataSourceType, DataSourceType.contentUri);
    expect(controller.dataSource, uri);
  });
}
