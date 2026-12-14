import 'dart:async';

import 'package:flutter/widgets.dart';

import '../logic/clip.dart';
import '../logic/frame_time.dart';
import '../logic/sequence.dart';
import '../logic/trim.dart';
import 'preview_player.dart';
import 'still_player.dart';

/// 把多段接起來播：兩個播放器輪流（做法與數字見 `docs/decisions.md`「預覽與剪點」）。
///
/// 目前這段在播的時候，下一段先開好、靜音停在剪點前一點；快到結尾時讓它先起播，
/// 到結尾直接換畫面、開聲音。要由外面一直呼叫 [tick] 才會往下走。
class SequencePlayer extends ChangeNotifier {
  SequencePlayer(
    List<Clip> clips,
    this._factory, {
    this.stills,
    Duration Function()? clock,
    Future<void> Function()? afterFrame,
  }) : assert(clips.isNotEmpty),
       sequence = Sequence(clips),
       _clock = clock ?? _stopwatch(),
       _afterFrame = afterFrame ?? (() => WidgetsBinding.instance.endOfFrame);

  /// 叫播放器播到畫面真的開始動（POCO F7 Pro 量到約 140ms）。
  static const startLatency = Duration(milliseconds: 140);

  /// 下一段最多從剪點前面多少開始跑。
  static const maxPreroll = Duration(milliseconds: 110);

  final Sequence sequence;
  final PreviewPlayerFactory _factory;

  /// 靜止段（黑、白、照片、定格）的畫面；靜止段的時間照時鐘走。
  final PreviewPlayer Function(Clip clip)? stills;
  final Duration Function() _clock;

  /// 等畫面換好才能關舊播放器。
  final Future<void> Function() _afterFrame;

  _Slot? _active;
  _Slot? _next;
  int _index = 0;
  int _frame = 0;
  bool _playing = false;
  bool _closed = false;
  double? _canvasAspect;

  /// 打不開的那段沒有播放器，用時鐘走：從 [_clockStart] 起算，那時在原片第幾格。
  Duration _clockStart = Duration.zero;
  int _clockFrame = 0;

  /// 操作一個一個做，免得兩個同時換播放器。
  Future<void> _queue = Future.value();
  int _seeks = 0;

  /// 每叫一次暫停加 1：排在前面的播放就不算數。
  int _pauses = 0;
  bool _ticking = false;

  static Duration Function() _stopwatch() {
    final watch = Stopwatch()..start();
    return () => watch.elapsed;
  }

  int get index => _index;

  /// 整條的第幾格。
  int get frame => _frame;
  bool get playing => _playing;

  final _broken = <int>{};

  /// 第 [index] 段開過而且知道播不了（沒開過的算好的）。
  bool isBroken(int index) => _broken.contains(index);

  /// 目前這段的完整錯誤；沒問題是 null。
  String? get error => _active?.failure;

  /// 要顯示的畫面；打不開時是 null。
  PreviewPlayer? get view => _usable(_active);

  /// 墊在下面、先畫好的下一段。
  PreviewPlayer? get standbyView => _usable(_next);

  /// 整支影片的寬高比：跟第一段（第一段打不開就用第一個打得開的）。
  double? get canvasAspect => _canvasAspect;

  static PreviewPlayer? _usable(_Slot? slot) =>
      slot != null && slot.done && slot.failure == null ? slot.player : null;

  Future<void> _run(Future<void> Function() work) {
    final result = _queue.then((_) => _closed ? Future<void>.value() : work());
    _queue = result.catchError((Object e, StackTrace s) {
      debugPrint('接續播放出錯：$e\n$s');
    });
    return result;
  }

  /// 開起來並停在整條的第 [frame] 格。
  Future<void> load([int frame = 0]) => _run(() async {
    // 找畫面比例時會先通知畫面一次；位置要先是目標，不然畫面會先掉回第 0 格
    _frame = frame.clamp(0, sequence.totalFrames);
    final first = sequence.locate(frame).index == 0;
    if (!first) await _findCanvasAspect(0);
    await _goTo(frame);
    if (first) {
      _canvasAspect = _aspectOf(_active!);
      notifyListeners();
      await _findCanvasAspect(1);
    }
    // 整條都是黑白：沒有方向可看，固定 1080×1920 直的（跟匯出一樣）
    if (_canvasAspect == null && sequence.clips.every((c) => c.isSolid)) {
      _canvasAspect = 9 / 16;
      notifyListeners();
    }
  });

  /// 從第 [from] 段起找第一個打得開的，只為了知道畫面比例。
  Future<void> _findCanvasAspect(int from) async {
    for (
      var i = from;
      _canvasAspect == null && i < sequence.clips.length;
      i++
    ) {
      final probe = _open(i);
      await probe.ready;
      _canvasAspect = _aspectOf(probe);
      await probe.dispose();
      if (_canvasAspect != null) notifyListeners();
    }
  }

  Future<void> seek(int frame) {
    final mine = ++_seeks;
    // 排隊途中又有新的跳轉，這次就不用做了
    return _run(() => mine == _seeks ? _goTo(frame) : Future.value());
  }

  Future<void> play() {
    final asked = _pauses;
    return _run(() async {
      if (_playing || asked != _pauses) return;
      if (_frame >= sequence.totalFrames) await _goTo(0);
      // 準備的時候又按了暫停
      if (asked != _pauses) return;
      _playing = true;
      await _startActive();
      notifyListeners();
    });
  }

  /// 聲音要馬上停，不能排隊：前面可能正在等畫面換好（切到背景後不會再畫）。
  Future<void> pause() {
    _pauses++;
    if (_closed) return Future.value();
    final wasPlaying = _playing;
    _playing = false;
    final stopping = wasPlaying
        ? Future.wait([
            ?_active?.control((p) => p.pause()),
            if (_next case final next? when next.started)
              next.control((p) => p.pause()),
          ])
        : Future.value();
    if (wasPlaying) notifyListeners();
    return Future.wait([
      stopping,
      _run(() async {
        final next = _next;
        if (_playing || next == null || !next.started) return;
        next.started = false;
        await next.control((p) => p.pause());
        await next.control((p) => p.seekTo(_prerollStart(next.index)));
      }),
    ]);
  }

  /// 播放中每隔一小段時間呼叫一次。
  Future<void> tick() async {
    if (_ticking || !_playing) return;
    _ticking = true;
    try {
      await _run(_tickNow);
    } finally {
      _ticking = false;
    }
  }

  Future<void> close() {
    final result = _run(() async {
      _closed = true;
      _playing = false;
      await _active?.dispose();
      await _next?.dispose();
      _active = null;
      _next = null;
    });
    return result.then((_) => dispose());
  }

  Clip _clip(int index) => sequence.clips[index];

  Duration _preroll(int index) {
    final from = frameToDuration(_clip(index).start);
    return from < maxPreroll ? from : maxPreroll;
  }

  Duration _prerollStart(int index) =>
      frameToDuration(_clip(index).start) - _preroll(index);

  /// 這一段的速度和放大倍數（打開時就設好）。
  Future<void> _configure(_Slot slot, int index) async {
    final clip = _clip(index);
    await slot.control((p) => p.setSpeed(clip.speed / 100));
    await slot.control(
      (p) => p.setGain(clip.volume > 100 ? clip.volume / 100 : 1),
    );
  }

  /// 這一段出聲時的音量（0～1，放大另外算）。
  double _volumeOf(int index) {
    final volume = _clip(index).volume;
    return volume >= 100 ? 1 : volume / 100;
  }

  _Slot _open(int index) {
    final clip = _clip(index);
    if (clip.isStill) return _openStill(index, clip);
    final file = clip.file;
    final slot = _Slot(index, file, _factory(file), _broken.add);
    slot.ready = () async {
      try {
        await slot.player.open();
        final status = slot.player.status;
        if (status.error != null) throw StateError(status.error!);
        if (status.width <= 0 || status.height <= 0) {
          throw StateError('播放器讀不到畫面大小');
        }
        _checkStart(slot.index, status);
        await _configure(slot, index);
      } catch (e, stack) {
        slot.fail(e, stack);
      }
      slot.done = true;
    }();
    return slot;
  }

  /// 靜止段：不用設速度、音量，也沒有剪點可檢查；只有圖要有大小。
  _Slot _openStill(int index, Clip clip) {
    final make = stills;
    final slot = _Slot(
      index,
      clip.isSolid ? '（${clip.type.name}）' : clip.file,
      make?.call(clip) ?? StillPlayer.solid(const Color(0xFF000000)),
      _broken.add,
      still: true,
    );
    slot.ready = () async {
      try {
        if (make == null) throw StateError('沒有提供靜止段（黑白、照片、定格）的預覽做法');
        await slot.player.open();
        final status = slot.player.status;
        if (!clip.isSolid && (status.width <= 0 || status.height <= 0)) {
          throw StateError('讀不到圖的大小');
        }
      } catch (e, stack) {
        slot.fail(e, stack);
      }
      slot.done = true;
    }();
    return slot;
  }

  /// 兩段可以共用同一個播放器：同一支影片，或同一張圖（黑白、同一張照片、同一格定格）。
  bool _sameSource(Clip a, Clip b) =>
      a.type == b.type &&
      a.file == b.file &&
      (a.type != ClipType.freeze || a.freezeAt == b.freezeAt);

  void _checkStart(int index, PreviewStatus status) {
    final start = frameToDuration(_clip(index).start);
    if (status.duration > Duration.zero && start >= status.duration) {
      throw StateError('剪點開頭 $start 超過影片長度 ${status.duration}');
    }
  }

  /// 跳到整條的第 [frame] 格（停著或播放中都可以）。
  Future<void> _goTo(int frame) async {
    final target = frame.clamp(0, sequence.totalFrames);
    final at = sequence.locate(target);
    var slot = _active;
    final reuse =
        slot != null &&
        slot.failure == null &&
        _sameSource(_clip(slot.index), _clip(at.index));
    if (reuse) {
      slot.index = at.index;
      try {
        _checkStart(at.index, slot.player.status);
      } catch (e, stack) {
        slot.fail(e, stack);
      }
    } else {
      final next = _next;
      if (next != null && next.index == at.index && !next.started) {
        _next = null;
        slot = next;
      } else {
        slot = _open(at.index);
      }
      await slot.ready;
    }
    final old = reuse ? null : _active;
    _active = slot;
    _index = at.index;
    _frame = target;
    if (reuse) await _configure(slot, at.index);
    await slot.control((p) => p.seekTo(frameToDuration(at.sourceFrame)));
    await slot.control((p) => p.setVolume(_volumeOf(at.index)));
    _clockStart = _clock();
    _clockFrame = at.sourceFrame;
    if (_playing) await _startActive();
    notifyListeners();
    if (old != null) {
      await _afterFrame();
      await old.dispose();
    }
    await _prepareNext();
  }

  static double? _aspectOf(_Slot slot) {
    if (slot.failure != null) return null;
    final status = slot.player.status;
    // 黑白沒有大小，不能決定比例
    if (status.width <= 0 || status.height <= 0) return null;
    return status.width / status.height;
  }

  Future<void> _startActive() async {
    _clockStart = _clock();
    _clockFrame = sequence.locate(_frame).sourceFrame;
    await _active?.control((p) => p.play());
  }

  /// 把下一段開起來放著；不等它開好（播放中不能卡住）。
  Future<void> _prepareNext() async {
    final wanted = _index + 1;
    final old = _next;
    if (old != null && old.index == wanted && !old.started) return;
    _next = null;
    if (old != null) {
      // 先通知畫面不要再用它，才能關
      notifyListeners();
      await old.dispose();
    }
    if (wanted >= sequence.clips.length) return;
    final slot = _open(wanted);
    _next = slot;
    final opened = slot.ready;
    slot.ready = () async {
      await opened;
      await slot.control((p) => p.setVolume(0));
      await slot.control((p) => p.seekTo(_prerollStart(wanted)));
      if (!_closed && identical(slot, _next)) notifyListeners();
    }();
  }

  Future<void> _tickNow() async {
    final active = _active;
    if (!_playing || active == null) return;
    final clip = _clip(_index);

    // 播到一半播放器出錯，跟打不開一樣處理
    final broken = active.player.status.error;
    if (active.failure == null && broken != null) {
      active.fail(broken, StackTrace.current);
      _clockStart = _clock();
      _clockFrame = sequence.locate(_frame).sourceFrame;
    }

    if (active.failure != null || clip.isStill) {
      final passed = videoLengthInFrames(_clock() - _clockStart);
      final source = _clockFrame + sourceOffset(clip, passed);
      if (source >= clip.end) return _advance();
      _frame = sequence.globalOf(_index, source);
      _startNextEarly(clip.end - source);
      notifyListeners();
      return;
    }

    final position = await active.player.currentPosition();
    final end = frameToDuration(clip.end);
    final duration = active.player.status.duration;
    final next = _next;
    if (next != null && next.done && next.failure == null && !next.started) {
      // 起播延遲和預跑都是實際經過的時間；這段在播的原片時間走得比較快或慢
      final nextClip = _clip(next.index);
      final real = startLatency + _preroll(next.index) * 100 ~/ nextClip.speed;
      final lead = real * clip.speed ~/ 100;
      if (position >= end - lead) {
        next.started = true;
        unawaited(next.control((p) => p.play()));
      }
    }
    // 原片可能比剪點結尾短一點，播到底就算到了。播到底時問到的位置
    // 可能還差一點點，所以也看播放器有沒有說播完了
    if (position >= end ||
        active.player.status.completed ||
        (duration > Duration.zero && position >= duration)) {
      return _advance();
    }
    final source = secondsToFrame(
      position.inMicroseconds / Duration.microsecondsPerSecond,
    );
    // 四捨五入可能剛好到結尾，那一格算下一段了
    _frame = sequence.globalOf(
      _index,
      source < clip.end ? source : clip.end - 1,
    );
    notifyListeners();
  }

  /// 靜止段（或打不開的段）快播完時，下一段影片先靜音起播，接縫才不會停。
  /// [framesLeft] 是這一段還剩幾格。
  void _startNextEarly(int framesLeft) {
    final next = _next;
    if (next == null ||
        !next.done ||
        next.failure != null ||
        next.started ||
        _clip(next.index).isStill) {
      return;
    }
    final nextClip = _clip(next.index);
    final lead = startLatency + _preroll(next.index) * 100 ~/ nextClip.speed;
    if (frameToDuration(framesLeft) <= lead) {
      next.started = true;
      unawaited(next.control((p) => p.play()));
    }
  }

  /// 目前這段播完了。
  Future<void> _advance() async {
    final old = _active!;
    if (_index == sequence.clips.length - 1) {
      _playing = false;
      _frame = sequence.totalFrames;
      await old.control((p) => p.pause());
      notifyListeners();
      return;
    }
    final index = _index + 1;
    final slot = _next?.index == index ? _next! : _open(index);
    _next = null;
    // 下一段還沒開好：舊的先停住，不然會播到剪掉的部分
    if (!slot.done) await old.control((p) => p.pause());
    await slot.ready;
    _active = slot;
    _index = index;
    _frame = sequence.startOf(index);
    _clockStart = _clock();
    _clockFrame = _clip(index).start;
    if (!slot.started && _playing) {
      // 沒來得及先起播：從剪點開頭播
      await slot.control((p) => p.seekTo(frameToDuration(_clip(index).start)));
      await slot.control((p) => p.play());
    }
    await slot.control((p) => p.setVolume(_volumeOf(index)));
    notifyListeners();
    await old.control((p) => p.pause());
    await _afterFrame();
    await old.dispose();
    await _prepareNext();
  }
}

/// 一個播放器和它在放哪一段。
class _Slot {
  _Slot(this.index, this.file, this.player, this.onFail, {this.still = false});

  /// 靜止段：沒有聲音和時間要控制，指令都不用下。
  final bool still;

  final void Function(int index) onFail;
  int index;
  final String file;
  final PreviewPlayer player;
  late Future<void> ready;
  bool done = false;

  /// 當下一段時已經先叫它播了。
  bool started = false;

  String? failure;

  void fail(Object error, StackTrace stack) {
    onFail(index);
    failure ??= '第 ${index + 1} 段播不了\n檔案：$file\n$error\n$stack';
  }

  /// 對播放器下指令；打不開的不下，下了出錯就記成這段播不了。
  Future<void> control(Future<void> Function(PreviewPlayer) command) async {
    if (failure != null || still) return;
    try {
      await command(player);
    } catch (e, stack) {
      fail(e, stack);
    }
  }

  Future<void> dispose() async {
    await ready;
    try {
      await player.close();
    } catch (e, stack) {
      debugPrint('預覽播放器關閉失敗：$e\n$stack');
    }
  }
}
