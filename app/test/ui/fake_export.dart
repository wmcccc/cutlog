import 'dart:async';
import 'dart:io';

import 'package:app/logic/clip.dart';
import 'package:app/logic/export_command.dart';
import 'package:app/logic/text_item.dart';
import 'package:app/logic/timestamp.dart';
import 'package:app/media/text_png.dart';
import 'package:app/media/exporter.dart';
import 'package:app/media/gallery_saver.dart';
import 'package:app/media/media_runner.dart';
import 'package:app/ui/export_controller.dart';
import 'package:flutter_riverpod/misc.dart' show Override;

/// 假匯出：什麼時候做完、結果是什麼，都由測試控制。
class FakeExporter implements Exporter {
  @override
  String? Function(String font) get fontProblem =>
      (_) => null;

  final calls = <String>[];
  final clips = <Clip>[];
  int cancelCalls = 0;
  Object? cancelError;

  /// 目前這次匯出；測試用 [succeed]／[fail] 讓它結束。
  Completer<ExportResult>? pending;
  String? _output;

  /// 每次匯出收到的文字（最後一次）。
  final texts = <TextItem>[];

  /// 每次匯出收到的時間戳和樣式（最後一次）。
  final stamps = <TimestampCue>[];
  TextLook? stampLook;

  @override
  MediaRunner get runner => throw UnimplementedError();

  @override
  TextPngWriter get writeText => throw UnimplementedError();

  @override
  Future<ExportResult> export(
    List<Clip> timeline, {
    List<TextItem> texts = const [],
    List<TimestampCue> stamps = const [],
    TextLook stampLook = defaultTimestampLook,
    required String baseDirectory,
    required String fileName,
  }) {
    calls.add('$baseDirectory $fileName');
    clips.addAll(timeline);
    this.texts
      ..clear()
      ..addAll(texts);
    this.stamps
      ..clear()
      ..addAll(stamps);
    this.stampLook = stampLook;
    _output = '$baseDirectory/cutlog/$fileName';
    return (pending = Completer<ExportResult>()).future;
  }

  @override
  Future<void> cancel() async {
    cancelCalls++;
    if (cancelError case final e?) throw e;
  }

  /// 寫出成品並回報成功。
  void succeed({String? hardwareFailure, String? textCleanupFailure}) {
    File(_output!)
      ..createSync(recursive: true)
      ..writeAsStringSync('video data');
    pending!.complete(
      ExportResult(
        outputPath: _output!,
        encoderUsed: hardwareFailure == null
            ? Encoder.hardware
            : Encoder.software,
        hardwareFailure: hardwareFailure,
        textCleanupFailure: textCleanupFailure,
      ),
    );
  }

  void fail(Object error) => pending!.completeError(error);

  String get output => _output!;
}

/// 畫面測試用的假匯出控制：狀態直接指定，只記下按了什麼。
class FakeExportController extends ExportController {
  FakeExportController([this.initial = const ExportState(checked: true)]);

  final ExportState initial;
  final calls = <String>[];

  @override
  ExportState build() => initial;

  void show(ExportState next) => state = next;

  @override
  Future<void> startupCheck() async => calls.add('check');

  @override
  Future<void> export() async => calls.add('export');

  @override
  Future<void> cancel() async => calls.add('cancel');

  @override
  Future<void> saveUnsaved(String path) async => calls.add('save $path');
}

/// 開整個 app 的測試用：不做真的開 app 檢查。
Override fakeExport([FakeExportController? controller]) =>
    exportControllerProvider.overrideWith(
      () => controller ?? FakeExportController(),
    );

/// 假相簿。
class FakeGalleryWriter implements GalleryWriter {
  final saved = <String>[];
  Object? error;
  Completer<void>? gate;

  @override
  Future<String?> putVideo(String path, {required String album}) async {
    await gate?.future;
    if (error case final e?) throw e;
    saved.add(path);
    return 'content://media/${saved.length}';
  }
}
