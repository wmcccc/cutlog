import 'dart:async';
import 'dart:convert';

import 'package:app/media/media_runner.dart';

/// 假 FFmpeg 執行中的「遙控器」：腳本可以等使用者取消。
class FakeJobControl {
  final Completer<void> _cancel = Completer<void>();

  bool get cancelRequested => _cancel.isCompleted;
  Future<void> get cancelSignal => _cancel.future;

  void requestCancel() {
    if (!_cancel.isCompleted) _cancel.complete();
  }
}

typedef FfmpegScript = Future<MediaResult> Function(
  List<String> args,
  FakeJobControl control,
);
typedef ProbeScript = MediaResult Function(List<String> args);

/// 照腳本回應的假執行器，並記下收到的所有參數。
class FakeMediaRunner implements MediaRunner {
  FakeMediaRunner({required this.onFfmpeg, required this.onProbe});

  final FfmpegScript onFfmpeg;
  final ProbeScript onProbe;

  final List<List<String>> ffmpegCalls = [];
  final List<List<String>> probeCalls = [];
  final List<FakeJobControl> controls = [];
  int cancelCalls = 0;

  @override
  FfmpegJob startFfmpeg(List<String> arguments) {
    ffmpegCalls.add(List.of(arguments));
    final control = FakeJobControl();
    controls.add(control);
    final result = onFfmpeg(arguments, control);
    return FfmpegJob(
      result: result,
      cancel: () async {
        cancelCalls++;
        control.requestCancel();
      },
    );
  }

  @override
  Future<MediaResult> runFfprobe(List<String> arguments) async {
    probeCalls.add(List.of(arguments));
    return onProbe(arguments);
  }
}

MediaResult okResult(List<String> args, [String output = '']) =>
    MediaResult(arguments: args, returnCode: 0, success: true, output: output);

MediaResult failedResult(
  List<String> args, {
  int code = 1,
  String output = 'error',
}) => MediaResult(
  arguments: args,
  returnCode: code,
  success: false,
  output: output,
);

MediaResult cancelledResult(List<String> args) => MediaResult(
  arguments: args,
  returnCode: 255,
  success: false,
  cancelled: true,
  output: 'cancelled',
);

/// 手機實測 `anim.gif`（3 格，停留 0.1／0.5／0.1 秒）的 ffprobe：
/// 影像串流沒有 `bit_rate`、沒有聲音，`avg_frame_rate` 是 100/23。
String gifProbeJson({
  String duration = '0.700000',
  int width = 320,
  int height = 240,
}) => probeJson(
  codec: 'gif',
  width: width,
  height: height,
  rFrameRate: '10/1',
  avgFrameRate: '100/23',
  duration: duration,
  bitRate: null,
  audio: false,
  formatDuration: duration,
);

/// 組出 ffprobe -print_format json 的輸出文字。
/// 參數是 null 就不放那個欄位；要模擬 N/A 就傳字串 'N/A'。
String probeJson({
  int? width = 1920,
  int? height = 1080,
  String? rFrameRate = '60/1',
  String? avgFrameRate = '60/1',
  String? duration = '14.400000',
  String? bitRate = '16000000',
  Object? displayMatrixRotation,
  String? rotateTag,
  bool video = true,
  bool audio = true,
  bool coverFirst = false,
  String? formatDuration = '15.000000',
  String codec = 'h264',
  String? creationTime,
  String? streamCreationTime,
}) {
  final streams = <Map<String, Object?>>[];
  if (coverFirst) {
    streams.add({
      'index': 0,
      'codec_type': 'video',
      'codec_name': 'mjpeg',
      'width': 600,
      'height': 600,
      'r_frame_rate': '90000/1',
      'avg_frame_rate': '0/0',
      'disposition': {'attached_pic': 1},
    });
  }
  if (video) {
    streams.add({
      'index': streams.length,
      'codec_type': 'video',
      'codec_name': codec,
      'width': ?width,
      'height': ?height,
      'r_frame_rate': ?rFrameRate,
      'avg_frame_rate': ?avgFrameRate,
      'duration': ?duration,
      'bit_rate': ?bitRate,
      'disposition': {'attached_pic': 0},
      if (rotateTag != null || streamCreationTime != null)
        'tags': {'rotate': ?rotateTag, 'creation_time': ?streamCreationTime},
      if (displayMatrixRotation != null)
        'side_data_list': [
          {'side_data_type': 'Mastering display metadata'},
          {
            'side_data_type': 'Display Matrix',
            'rotation': displayMatrixRotation,
          },
        ],
    });
  }
  if (audio) {
    streams.add({
      'index': streams.length,
      'codec_type': 'audio',
      'codec_name': 'aac',
      'duration': '14.500000',
      'disposition': {'attached_pic': 0},
    });
  }
  return const JsonEncoder.withIndent('  ').convert({
    'streams': streams,
    'format': {
      'filename': 'x.mp4',
      'duration': ?formatDuration,
      'bit_rate': '16500000',
      if (creationTime != null) 'tags': {'creation_time': creationTime},
    },
  });
}
