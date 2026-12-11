import 'dart:async';

import 'package:app/media/audio_focus.dart';

class FakeAudioFocus implements AudioFocus {
  final calls = <String>[];
  bool granted = true;
  Object? requestError;
  Completer<void>? requestGate;
  void Function()? lost;

  @override
  set onLost(void Function()? callback) => lost = callback;

  @override
  Future<bool> request() async {
    calls.add('request');
    await requestGate?.future;
    if (requestError case final e?) throw e;
    return granted;
  }

  @override
  Future<void> release() async => calls.add('release');
}
