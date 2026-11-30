// 實驗 A2：兩段影片 0.5 秒交叉溶接的預覽（spike，可丟掉，不搬進正式程式）
// 方法 1～6 的定義見 specs/00-spike.md 的「實驗 A2」方法清單。
//
// 時間軸：A 從 0 播到 lenA；B 從 ts = lenA - 0.5 開始，所以轉場窗是 [ts, lenA]。
// 播放用自己的時鐘（Stopwatch）決定每一層何時出現、透明度多少；
// 影片本身由各自的 VideoPlayerController（ExoPlayer）播放。
//
// 自動測試：用 `am start ... --es route /a2auto` 啟動，會依序跑方法 1～6，
// 結果印到 logcat，每行開頭是 A2。
import 'dart:async';
import 'dart:io';

import 'package:ffmpeg_kit_flutter_new_min_gpl/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/return_code.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:video_player/video_player.dart';

/// 測試影片（由 adb 放到手機的 Movies 資料夾）。
const String kA2ClipA = '/storage/emulated/0/Movies/a2_a.mp4';
const String kA2ClipB = '/storage/emulated/0/Movies/a2_b.mp4';
const String kA2ClipBPortrait = '/storage/emulated/0/Movies/a2_b_portrait.mp4';

/// 轉場長度（秒）。
const double kTransition = 0.5;

/// B 最多用幾秒（11/8 長片很長，只取開頭）。
const double kMaxB = 8;

const int _thumbFps = 5;
const int _thumbHeight = 480;

const Map<int, String> kMethodNames = {
  1: '1 硬切（對照）',
  2: '2 兩個播放器調透明度',
  3: '3 同2，拖動用縮圖',
  4: '4 A 最後一格淡出',
  5: '5 FFmpeg 轉場小檔',
  6: '6 FFmpeg 整條預覽檔',
};

/// 跑一個 FFmpeg 指令；失敗就丟出含完整輸出的錯誤。
Future<void> _ffmpeg(List<String> args) async {
  final session = await FFmpegKit.executeWithArguments(['-y', ...args]);
  final code = await session.getReturnCode();
  if (!ReturnCode.isSuccess(code)) {
    final logs = await session.getAllLogsAsString();
    throw StateError(
      'FFmpeg 回傳碼：$code\n指令：${args.join(' ')}\n--- 完整輸出 ---\n$logs',
    );
  }
}

/// 時間軸上的一層影片：在 [start, end) 之間出現，
/// 時間軸 t 對應到這支檔案的 offset + (t - start) 秒。
class _Layer {
  _Layer(
    this.controller,
    this.start,
    this.end,
    this.offset, {
    this.fadeIn = false,
  });

  final VideoPlayerController controller;
  final double start;
  final double end;
  final double offset;

  /// true：出現後的頭 kTransition 秒透明度從 0 漸變到 1（交叉溶接的 B）。
  final bool fadeIn;
  bool playing = false;

  bool active(double t) => t >= start && t < end;
  double pos(double t) => offset + (t - start);
  double opacity(double t) =>
      fadeIn ? ((t - start) / kTransition).clamp(0.0, 1.0) : 1.0;
}

/// 一支素材的縮圖（每秒 _thumbFps 張）。
class _Thumbs {
  _Thumbs(this.dir, this.count);
  final Directory dir;
  final int count;

  File? at(double sec) {
    if (count == 0) return null;
    final i = ((sec * _thumbFps).floor() + 1).clamp(1, count);
    return File('${dir.path}/f_${i.toString().padLeft(4, '0')}.jpg');
  }
}

class A2Page extends StatefulWidget {
  const A2Page({super.key, this.autoRun = false});

  /// true：一進來就自動跑完方法 1～6（兩組素材），結果印到 logcat。
  final bool autoRun;

  @override
  State<A2Page> createState() => _A2PageState();
}

class _A2PageState extends State<A2Page> with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker((_) => _onTick());
  final Stopwatch _clock = Stopwatch();

  int _method = 2;
  String _bPath = kA2ClipB;
  final List<_Layer> _layers = [];
  final List<VideoPlayerController> _controllers = [];
  Directory? _work;

  double _lenA = 0;
  double _lenB = 0;
  double get _ts => _lenA - kTransition;
  double get _total => _ts + _lenB;

  _Thumbs? _thumbsA;
  _Thumbs? _thumbsB;
  File? _m4Overlay; // 方法 4：A 在 ts 那一格的縮圖

  bool _busy = false;
  bool _playing = false;
  double _t0 = 0; // 暫停時的時間軸位置；播放時是起點
  bool _dragging = false;
  double _dragT = 0;
  int _seeksThisDrag = 0;

  double? _prepSeconds;
  String _status = '尚未載入';
  String? _error;

  // 量測用
  bool _capturing = false;
  final List<FrameTiming> _timings = [];
  final List<String> _lags = [];

  @override
  void initState() {
    super.initState();
    SchedulerBinding.instance.addTimingsCallback(_onTimings);
    if (widget.autoRun) {
      unawaited(_autoRunAll());
    } else {
      unawaited(_guard(() => _loadPair(kA2ClipB).then((_) => _buildMethod(2))));
    }
  }

  @override
  void dispose() {
    SchedulerBinding.instance.removeTimingsCallback(_onTimings);
    _ticker.dispose();
    for (final c in _controllers) {
      c.dispose();
    }
    super.dispose();
  }

  void _onTimings(List<FrameTiming> timings) {
    if (_capturing) _timings.addAll(timings);
  }

  void _log(String s) => debugPrint('A2 $s');

  /// 包住每個非同步動作：失敗就顯示並印出完整錯誤，不藏起來。
  Future<void> _guard(Future<void> Function() body) async {
    try {
      await body();
    } catch (e, st) {
      _log('錯誤：$e\n$st');
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = '$e\n$st';
      });
    }
  }

  double get _now => _playing
      ? (_t0 + _clock.elapsedMicroseconds / 1e6).clamp(0.0, _total)
      : _t0;

  // ---------------- 素材與方法 ----------------

  /// 讀兩支素材的長度、抽縮圖（所有方法共用，不算進各方法的準備時間）。
  Future<void> _loadPair(String bPath) async {
    setState(() {
      _busy = true;
      _status = '載入素材、抽縮圖中…';
      _error = null;
    });
    await _disposeLayers();
    final old = _work;
    final work = Directory(
      '${Directory.systemTemp.path}/cutlog_a2_${DateTime.now().microsecondsSinceEpoch}',
    );
    await work.create(recursive: true);
    if (old != null && old.existsSync()) old.deleteSync(recursive: true);
    _work = work;
    _bPath = bPath;

    Future<double> durationOf(String path) async {
      final c = VideoPlayerController.file(File(path));
      try {
        await c.initialize();
        return c.value.duration.inMilliseconds / 1000;
      } finally {
        await c.dispose();
      }
    }

    final durA = await durationOf(kA2ClipA);
    final durB = await durationOf(bPath);
    _lenA = durA;
    _lenB = durB < kMaxB ? durB : kMaxB;

    final watch = Stopwatch()..start();
    Future<_Thumbs> thumbs(String path, String name, double len) async {
      final dir = Directory('${work.path}/$name');
      await dir.create();
      await _ffmpeg([
        '-t',
        '$len',
        '-i',
        path,
        '-vf',
        'fps=$_thumbFps,scale=-2:$_thumbHeight',
        '-q:v',
        '4',
        '${dir.path}/f_%04d.jpg',
      ]);
      return _Thumbs(dir, dir.listSync().whereType<File>().length);
    }

    _thumbsA = await thumbs(kA2ClipA, 'thumbs_a', _lenA);
    _thumbsB = await thumbs(bPath, 'thumbs_b', _lenB);
    _log(
      'pair=${_pairName()} lenA=${_lenA.toStringAsFixed(2)} lenB=${_lenB.toStringAsFixed(2)} '
      '縮圖 A=${_thumbsA!.count} B=${_thumbsB!.count} 張，花 ${(watch.elapsedMilliseconds / 1000).toStringAsFixed(2)} 秒',
    );
  }

  String _pairName() => _bPath == kA2ClipBPortrait ? '橫+直' : '橫+橫';

  Future<void> _disposeLayers() async {
    _ticker.stop();
    _playing = false;
    _layers.clear();
    final cs = [..._controllers];
    _controllers.clear();
    for (final c in cs) {
      await c.dispose();
    }
  }

  Future<VideoPlayerController> _open(String path) async {
    final c = VideoPlayerController.file(File(path));
    await c.initialize();
    _controllers.add(c);
    return c;
  }

  /// 依方法建立播放器與時間軸分層；準備時間（例如 FFmpeg 做檔）記在 _prepSeconds。
  Future<void> _buildMethod(int m) async {
    setState(() {
      _busy = true;
      _method = m;
      _status = '準備方法 $m…';
      _error = null;
    });
    await _disposeLayers();
    final work = _work!;
    final ts = _ts;
    final total = _total;
    final watch = Stopwatch()..start();
    _m4Overlay = null;

    switch (m) {
      case 1:
        final a = await _open(kA2ClipA);
        final b = await _open(_bPath);
        _layers.addAll([_Layer(a, 0, ts, 0), _Layer(b, ts, total, 0)]);
      case 2:
      case 3:
        final a = await _open(kA2ClipA);
        final b = await _open(_bPath);
        _layers.addAll([
          _Layer(a, 0, _lenA, 0),
          _Layer(b, ts, total, 0, fadeIn: true),
        ]);
      case 4:
        final a = await _open(kA2ClipA);
        final b = await _open(_bPath);
        _m4Overlay = _thumbsA!.at(ts);
        _layers.addAll([_Layer(a, 0, ts, 0), _Layer(b, ts, total, 0)]);
      case 5:
        // 把 A 的 [ts, lenA] 和 B 的 [0, 0.5] 用 xfade 做成 0.5 秒的小檔（沒有聲音）
        final out = '${work.path}/m5_transition.mp4';
        const fit =
            'scale=1920:1080:force_original_aspect_ratio=decrease,'
            'pad=1920:1080:(ow-iw)/2:(oh-ih)/2,setsar=1,fps=30,settb=AVTB,format=yuv420p';
        await _ffmpeg([
          '-ss',
          '$ts',
          '-t',
          '$kTransition',
          '-i',
          kA2ClipA,
          '-t',
          '$kTransition',
          '-i',
          _bPath,
          '-filter_complex',
          '[0:v]$fit[v0];[1:v]$fit[v1];'
              '[v0][v1]xfade=transition=fade:duration=$kTransition:offset=0[v]',
          '-map',
          '[v]',
          '-an',
          '-c:v',
          'libx264',
          '-preset',
          'ultrafast',
          '-crf',
          '18',
          '-pix_fmt',
          'yuv420p',
          out,
        ]);
        final a = await _open(kA2ClipA);
        final t = await _open(out);
        final b = await _open(_bPath);
        _layers.addAll([
          _Layer(a, 0, ts, 0),
          _Layer(t, ts, _lenA, 0),
          _Layer(b, _lenA, total, kTransition),
        ]);
      case 6:
        // 整條時間軸做成 960×540 的預覽檔（含聲音交叉淡化）
        final out = '${work.path}/m6_proxy.mp4';
        const fit =
            'scale=960:540:force_original_aspect_ratio=decrease,'
            'pad=960:540:(ow-iw)/2:(oh-ih)/2,setsar=1,fps=30,settb=AVTB,format=yuv420p';
        await _ffmpeg([
          '-t',
          '$_lenA',
          '-i',
          kA2ClipA,
          '-t',
          '$_lenB',
          '-i',
          _bPath,
          '-filter_complex',
          '[0:v]$fit[v0];[1:v]$fit[v1];'
              '[v0][v1]xfade=transition=fade:duration=$kTransition:offset=$ts[v];'
              '[0:a][1:a]acrossfade=d=$kTransition[a]',
          '-map',
          '[v]',
          '-map',
          '[a]',
          '-c:v',
          'libx264',
          '-preset',
          'ultrafast',
          '-crf',
          '23',
          '-pix_fmt',
          'yuv420p',
          '-c:a',
          'aac',
          out,
        ]);
        final p = await _open(out);
        _layers.add(_Layer(p, 0, total, 0));
    }
    watch.stop();
    // 開播放器的時間也算在準備時間內（使用者等的就是這段）
    _prepSeconds = watch.elapsedMilliseconds / 1000;
    await _seekVisible(_t0.clamp(0.0, total));
    if (!mounted) return;
    setState(() {
      _busy = false;
      _status = '方法 $m 準備好（${_prepSeconds!.toStringAsFixed(2)} 秒）';
    });
  }

  // ---------------- 播放 ----------------

  Future<void> _seekVisible(double t) async {
    _t0 = t;
    for (final l in _layers) {
      if (l.active(t)) {
        await l.controller.seekTo(_dur(l.pos(t)));
      } else if (l.start > t) {
        await l.controller.seekTo(_dur(l.offset)); // 先跳到起點等著
      }
    }
  }

  Duration _dur(double sec) => Duration(microseconds: (sec * 1e6).round());

  Future<void> _play() async {
    if (_playing || _layers.isEmpty) return;
    if (_t0 >= _total - 0.05) _t0 = 0;
    await _seekVisible(_t0);
    for (final l in _layers) {
      l.playing = false;
      if (l.active(_t0)) {
        await l.controller.play();
        l.playing = true;
      }
    }
    _clock
      ..reset()
      ..start();
    _playing = true;
    _ticker.start();
    if (mounted) setState(() {});
  }

  Future<void> _pause() async {
    if (!_playing) return;
    final t = _now;
    _ticker.stop();
    _clock.stop();
    _playing = false;
    _t0 = t;
    for (final l in _layers) {
      if (l.playing) await l.controller.pause();
      l.playing = false;
    }
    if (mounted) setState(() {});
  }

  void _onTick() {
    final t = _now;
    if (t >= _total) {
      unawaited(_pause());
      return;
    }
    for (final l in _layers) {
      final on = l.active(t);
      if (on && !l.playing) {
        l.playing = true;
        unawaited(l.controller.play());
        // 0.3 秒後看這一層實際播到哪，跟該播到的位置差多少（開始播放的延遲）
        unawaited(
          Future.delayed(const Duration(milliseconds: 300), () async {
            final actual = await l.controller.position;
            if (actual == null || !_playing) return;
            final expected = l.pos(_now);
            _lags.add(
              '${((expected - actual.inMicroseconds / 1e6) * 1000).round()}ms',
            );
          }),
        );
      } else if (!on && l.playing) {
        l.playing = false;
        unawaited(l.controller.pause());
      }
    }
    setState(() {});
  }

  // ---------------- 拖動 ----------------

  void _onDragStart(double v) {
    unawaited(_pause());
    setState(() {
      _dragging = true;
      _dragT = v;
      _seeksThisDrag = 0;
    });
  }

  void _onDragChanged(double v) {
    setState(() => _dragT = v);
    if (_method == 2) {
      // 方法 2：拖動中兩個播放器都直接 seekTo
      for (final l in _layers) {
        if (l.active(v)) {
          _seeksThisDrag++;
          unawaited(l.controller.seekTo(_dur(l.pos(v))));
        }
      }
    }
  }

  Future<void> _onDragEnd(double v) async {
    await _seekVisible(v);
    if (!mounted) return;
    setState(() => _dragging = false);
  }

  // ---------------- 自動測試 ----------------

  Future<void> _autoRunAll() async {
    _log('auto start');
    await _guard(() async {
      for (final b in [kA2ClipB, kA2ClipBPortrait]) {
        if (!File(b).existsSync()) {
          _log('略過 $b（檔案不存在）');
          continue;
        }
        await _loadPair(b);
        for (var m = 1; m <= 6; m++) {
          try {
            _t0 = 0;
            await _buildMethod(m);
            await _measure(m);
          } catch (e, st) {
            _log('pair=${_pairName()} m=$m 失敗：$e\n$st');
          }
        }
      }
    });
    _log('done');
    if (mounted) setState(() => _status = '自動測試完成');
  }

  Future<void> _measure(int m) async {
    final ts = _ts;
    // 播放：從轉場前 2 秒播 4 秒，經過轉場
    final start = (ts - 2).clamp(0.0, _total);
    await _seekVisible(start);
    await Future.delayed(const Duration(milliseconds: 500));
    _timings.clear();
    _lags.clear();
    _capturing = true;
    await _play();
    await Future.delayed(const Duration(seconds: 4));
    final tEnd = _now;
    final drifts = <String>[];
    for (final l in _layers) {
      if (l.active(tEnd)) {
        final actual = await l.controller.position;
        if (actual != null) {
          drifts.add(
            '${((l.pos(tEnd) - actual.inMicroseconds / 1e6) * 1000).round()}ms',
          );
        }
      }
    }
    await _pause();
    await Future.delayed(
      const Duration(milliseconds: 1500),
    ); // 等 FrameTiming 送來
    _capturing = false;
    final play = _summarize(_timings);
    final lags = [..._lags];

    // 拖動：從 ts-1 拖到 ts+1，2 秒內 60 步（模擬手指）
    await Future.delayed(const Duration(milliseconds: 300));
    _timings.clear();
    _capturing = true;
    final from = (ts - 1).clamp(0.0, _total);
    final to = (ts + 1).clamp(0.0, _total);
    _onDragStart(from);
    for (var i = 0; i <= 60; i++) {
      _onDragChanged(from + (to - from) * i / 60);
      await Future.delayed(const Duration(milliseconds: 33));
    }
    await _onDragEnd(to);
    await Future.delayed(const Duration(milliseconds: 1500));
    _capturing = false;
    final scrub = _summarize(_timings);

    _log(
      'pair=${_pairName()} m=$m 準備=${_prepSeconds!.toStringAsFixed(2)}秒 | '
      '播放 $play 新層開播延遲=$lags 結束時落後=$drifts | '
      '拖動 $scrub 拖動 seek 次數=$_seeksThisDrag',
    );
  }

  String _summarize(List<FrameTiming> ts) {
    // 一幀都沒有＝畫面沒更新（例如螢幕關著），這筆數字不能用
    if (ts.isEmpty) return '幀=0【無效：畫面沒有更新，螢幕可能關著】';
    final ms = ts.map((t) => t.totalSpan.inMicroseconds / 1000).toList()
      ..sort();
    final over = ms.where((x) => x > 16.7).length;
    return '幀=${ms.length} 超過16.7ms=$over 最慢=${ms.last.toStringAsFixed(1)}ms';
  }

  // ---------------- 畫面 ----------------

  @override
  Widget build(BuildContext context) {
    final t = _dragging ? _dragT : _now;
    return Scaffold(
      appBar: AppBar(title: const Text('實驗 A2：轉場預覽')),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final e in kMethodNames.entries)
                    ChoiceChip(
                      label: Text(e.value),
                      selected: _method == e.key,
                      onSelected: _busy
                          ? null
                          : (_) => _guard(() => _buildMethod(e.key)),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: kA2ClipB, label: Text('橫 + 橫')),
                  ButtonSegment(value: kA2ClipBPortrait, label: Text('橫 + 直')),
                ],
                selected: {_bPath},
                onSelectionChanged: _busy
                    ? null
                    : (s) => _guard(
                        () =>
                            _loadPair(s.first)
                                .then((_) => _buildMethod(_method)),
                      ),
              ),
              const SizedBox(height: 8),
              AspectRatio(
                aspectRatio: 16 / 9,
                child: ColoredBox(
                  color: Colors.black,
                  child: Stack(fit: StackFit.expand, children: _layersAt(t)),
                ),
              ),
              Row(
                children: [
                  IconButton(
                    icon: Icon(_playing ? Icons.pause : Icons.play_arrow),
                    onPressed: _busy || _layers.isEmpty
                        ? null
                        : () => _guard(_playing ? _pause : _play),
                  ),
                  Expanded(
                    child: Slider(
                      min: 0,
                      max: _total > 0 ? _total : 1,
                      value: t.clamp(0.0, _total > 0 ? _total : 1),
                      onChangeStart: _busy ? null : _onDragStart,
                      onChanged: _busy ? null : _onDragChanged,
                      onChangeEnd: _busy
                          ? null
                          : (v) => _guard(() => _onDragEnd(v)),
                    ),
                  ),
                ],
              ),
              Text(
                '位置 ${t.toStringAsFixed(2)} / ${_total.toStringAsFixed(2)} 秒'
                '（轉場 ${_ts.toStringAsFixed(2)}～${_lenA.toStringAsFixed(2)}）\n'
                '$_status',
              ),
              if (_error != null)
                SelectableText(
                  _error!,
                  style: const TextStyle(color: Colors.red),
                ),
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed: _busy ? null : _autoRunAll,
                child: const Text('自動跑全部（結果在 logcat）'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _video(VideoPlayerController c) => Center(
    child: AspectRatio(aspectRatio: c.value.aspectRatio, child: VideoPlayer(c)),
  );

  Widget _thumb(File? f) => f == null
      ? const SizedBox.shrink()
      : Image.file(f, fit: BoxFit.contain, gaplessPlayback: true);

  List<Widget> _layersAt(double t) {
    // 拖動中（方法 2 以外）：用縮圖組出畫面
    if (_dragging && _method != 2) {
      final a = _thumbsA;
      final b = _thumbsB;
      if (a == null || b == null) return const [];
      final ts = _ts;
      if (_method == 1) {
        return [t < ts ? _thumb(a.at(t)) : _thumb(b.at(t - ts))];
      }
      if (t < ts) return [_thumb(a.at(t))];
      if (t < _lenA) {
        return [
          _thumb(a.at(t)),
          Opacity(
            opacity: ((t - ts) / kTransition).clamp(0.0, 1.0),
            child: _thumb(b.at(t - ts)),
          ),
        ];
      }
      return [_thumb(b.at(t - ts))];
    }

    final out = <Widget>[];
    for (final l in _layers) {
      if (!l.active(t)) continue;
      out.add(Opacity(opacity: l.opacity(t), child: _video(l.controller)));
    }
    final overlay = _m4Overlay;
    if (_method == 4 && overlay != null && t >= _ts && t < _lenA) {
      out.add(
        Opacity(
          opacity: (1 - (t - _ts) / kTransition).clamp(0.0, 1.0),
          child: _thumb(overlay),
        ),
      );
    }
    return out;
  }
}
