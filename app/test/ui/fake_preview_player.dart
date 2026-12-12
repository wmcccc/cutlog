import 'dart:async';

import 'package:app/media/preview_player.dart';
import 'package:flutter/widgets.dart';

/// 假播放器：開啟時機、狀態都由測試控制，並記下被叫過什麼。
class FakePreviewPlayer extends ChangeNotifier implements PreviewPlayer {
  FakePreviewPlayer(
    this.source, {
    this.duration = const Duration(milliseconds: 14378),
    this.width = 1920,
    this.height = 1080,
    Completer<void>? openGate,
    this.openError,
    this.closeError,
  }) : openGate = openGate ?? (Completer<void>()..complete());

  final String source;
  final Duration duration;
  double width;
  double height;

  /// 測試放行後 [open] 才結束。
  final Completer<void> openGate;

  /// [open] 要丟的例外。
  Object? openError;

  /// [close] 要丟的例外。
  Object? closeError;

  /// [play]／[pause]／[seekTo] 要丟的例外。
  Object? controlError;

  Duration position = Duration.zero;
  bool isPlaying = false;
  String? error;

  bool opened = false;
  bool closed = false;
  final calls = <String>[];

  @override
  Future<void> open() async {
    calls.add('open');
    await openGate.future;
    if (openError case final e?) throw e;
    opened = true;
  }

  @override
  PreviewStatus get status => PreviewStatus(
    position: position,
    duration: duration,
    isPlaying: isPlaying,
    width: width,
    height: height,
    error: error,
    completed: completed,
  );

  /// 播到影片底了。
  bool completed = false;

  @override
  Future<void> play() async {
    calls.add('play');
    if (controlError case final e?) throw e;
    isPlaying = true;
    notifyListeners();
  }

  @override
  Future<void> pause() async {
    calls.add('pause');
    if (controlError case final e?) throw e;
    isPlaying = false;
    notifyListeners();
  }

  /// 跳到某個毫秒時要等它放行。
  final seekGates = <int, Completer<void>>{};

  @override
  Future<void> seekTo(Duration to) async {
    calls.add('seek ${to.inMilliseconds}');
    if (seekGates[to.inMilliseconds] case final gate?) await gate.future;
    if (controlError case final e?) throw e;
    position = to;
    completed = false;
    notifyListeners();
  }

  /// 模擬播放中位置往前走。
  void advanceTo(Duration to, {bool? playing}) {
    position = to;
    if (playing != null) isPlaying = playing;
    notifyListeners();
  }

  /// 模擬播放中途出錯。
  void fail(String message) {
    error = message;
    isPlaying = false;
    notifyListeners();
  }

  double volume = 1;

  @override
  Future<void> setVolume(double value) async {
    calls.add('volume ${value.round()}');
    volume = value;
  }

  double speed = 1;
  double gain = 1;

  @override
  Future<void> setSpeed(double value) async {
    calls.add('speed $value');
    speed = value;
  }

  @override
  Future<void> setGain(double value) async {
    calls.add('gain $value');
    gain = value;
  }

  @override
  Future<Duration> currentPosition() async => position;

  /// 跟真的一樣：關掉後畫面再重畫就丟錯。
  @override
  Widget buildView() {
    if (closed) throw StateError('No active player with ID（$source）');
    return SizedBox.expand(key: ValueKey('video:$source'));
  }

  /// [close] 被呼叫時通知測試。
  void Function()? onClose;

  @override
  Future<void> close() async {
    calls.add('close');
    closed = true;
    onClose?.call();
    if (closeError case final e?) throw e;
  }
}

/// 建立假播放器並全部記下來。
class FakePlayerFactory {
  /// 依路徑決定要給什麼假播放器；沒給就用預設。
  FakePlayerFactory([this.make]);

  final FakePreviewPlayer Function(String source)? make;
  final created = <FakePreviewPlayer>[];

  PreviewPlayer call(String source) {
    final player = make?.call(source) ?? FakePreviewPlayer(source);
    created.add(player);
    return player;
  }

  FakePreviewPlayer get last => created.last;

  /// 只建立過一個；不是一個就讓測試失敗。
  FakePreviewPlayer get single => created.single;
}
