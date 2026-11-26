// 實驗 A：匯入影片並預覽（spike，可丟掉，不搬進正式程式）
// 第三版：拖動時開啟 ExoPlayer 的 scrubbing mode（拖動模式），
// 每次手指移動都送跳轉，讓 ExoPlayer 自己合併，畫面跟著手指換。
// 開關是我們在 packages/video_player_android 裡自己加的（見 pubspec.yaml 的 dependency_overrides）。
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:video_player/video_player.dart';

/// 跟 packages/video_player_android 裡 VideoPlayerPlugin.kt 加的頻道同名。
const MethodChannel _scrubbingChannel = MethodChannel('cutlog/scrubbing');

void main() {
  runApp(const SpikeApp());
}

class SpikeApp extends StatelessWidget {
  const SpikeApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'cutlog spike A',
      theme: ThemeData(colorSchemeSeed: Colors.deepPurple),
      home: const PreviewPage(),
    );
  }
}

class PreviewPage extends StatefulWidget {
  const PreviewPage({super.key});

  @override
  State<PreviewPage> createState() => _PreviewPageState();
}

class _PreviewPageState extends State<PreviewPage> {
  final ImagePicker _picker = ImagePicker();
  VideoPlayerController? _controller;

  // 拖動拉桿時，拉桿顯示手指的位置，不是播放器目前的位置
  bool _dragging = false;
  double _dragMs = 0;
  bool _wasPlayingBeforeDrag = false;

  // 給你看的數字：這次拖動送出了幾次跳轉
  int _seeksThisDrag = 0;

  String? _error;

  @override
  void dispose() {
    final c = _controller;
    // 官方文件：畫面在拖動中被關掉時，也要關掉 scrubbing mode
    if (c != null && _dragging) {
      unawaited(_setScrubbing(c, false));
    }
    c?.dispose();
    super.dispose();
  }

  /// 開／關 scrubbing mode。失敗時把完整錯誤顯示在畫面上。
  Future<void> _setScrubbing(VideoPlayerController c, bool enabled) async {
    try {
      await _scrubbingChannel.invokeMethod<void>('setScrubbingModeEnabled', {
        // playerId 官方標成「只給測試用」，但沒有別的公開方法能知道是哪個播放器。
        // spike 先這樣用；正式程式要另想辦法（記在已知限制）。
        // ignore: invalid_use_of_visible_for_testing_member
        'playerId': c.playerId,
        'enabled': enabled,
      });
    } on PlatformException catch (e) {
      if (!mounted) return;
      setState(
        () => _error =
            '${enabled ? '開啟' : '關閉'} scrubbing mode 失敗：\n'
            'code：${e.code}\nmessage：${e.message}\ndetails：${e.details}',
      );
    } catch (e, st) {
      if (!mounted) return;
      setState(
        () => _error = '${enabled ? '開啟' : '關閉'} scrubbing mode 失敗：\n$e\n$st',
      );
    }
  }

  Future<void> _pickVideo() async {
    try {
      final XFile? file = await _picker.pickVideo(source: ImageSource.gallery);
      if (file == null) return; // 使用者按返回，沒選
      await _open(file.path);
    } catch (e, st) {
      // 規定：失敗要顯示完整錯誤，不要藏起來
      if (!mounted) return;
      setState(() => _error = '選影片失敗：\n$e\n$st');
    }
  }

  Future<void> _open(String path) async {
    final old = _controller;
    final controller = VideoPlayerController.file(File(path));
    controller.addListener(_onTick);
    try {
      await controller.initialize();
    } catch (e, st) {
      controller.removeListener(_onTick);
      await controller.dispose();
      if (!mounted) return;
      setState(() => _error = '開啟影片失敗：\n路徑：$path\n$e\n$st');
      return;
    }
    if (!mounted) {
      await controller.dispose();
      return;
    }
    setState(() {
      _controller = controller;
      _error = null;
      _seeksThisDrag = 0;
    });
    old?.removeListener(_onTick);
    await old?.dispose();
    await controller.play();
  }

  void _onTick() {
    if (mounted) setState(() {});
  }

  Future<void> _seekTo(double ms) async {
    final c = _controller;
    if (c == null) return;
    try {
      await c.seekTo(Duration(milliseconds: ms.round()));
    } catch (e, st) {
      if (!mounted) return;
      setState(() => _error = '跳轉失敗：\n$e\n$st');
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = _controller;
    return Scaffold(
      appBar: AppBar(title: const Text('實驗 A：匯入與預覽')),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              FilledButton(onPressed: _pickVideo, child: const Text('選影片')),
              const SizedBox(height: 12),
              if (_error != null)
                SelectableText(
                  _error!,
                  style: const TextStyle(color: Colors.red),
                ),
              if (c != null) ..._playerSection(c),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _playerSection(VideoPlayerController c) {
    final value = c.value;
    final durationMs = value.duration.inMilliseconds.toDouble();
    final positionMs = value.position.inMilliseconds.toDouble();
    final sliderValue = (_dragging ? _dragMs : positionMs).clamp(
      0.0,
      durationMs,
    );

    return [
      Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 420),
          child: AspectRatio(
            aspectRatio: value.aspectRatio,
            child: VideoPlayer(c),
          ),
        ),
      ),
      Row(
        children: [
          IconButton(
            icon: Icon(value.isPlaying ? Icons.pause : Icons.play_arrow),
            onPressed: () => value.isPlaying ? c.pause() : c.play(),
          ),
          Expanded(
            child: Slider(
              min: 0,
              max: durationMs,
              value: sliderValue,
              onChangeStart: (v) async {
                _wasPlayingBeforeDrag = value.isPlaying;
                setState(() {
                  _dragging = true;
                  _dragMs = v;
                  _seeksThisDrag = 0;
                });
                await c.pause();
                await _setScrubbing(c, true);
              },
              // 拖動中每次移動都送跳轉；scrubbing mode 會把太密的跳轉合併掉
              onChanged: (v) {
                setState(() {
                  _dragMs = v;
                  _seeksThisDrag++;
                });
                unawaited(_seekTo(v));
              },
              // 放手（或手勢被取消）：跳到最後位置，再關掉 scrubbing mode
              onChangeEnd: (v) async {
                await _seekTo(v);
                await _setScrubbing(c, false);
                if (!mounted) return;
                setState(() => _dragging = false);
                if (_wasPlayingBeforeDrag) await c.play();
              },
            ),
          ),
        ],
      ),
      Text(
        '位置 ${(sliderValue / 1000).toStringAsFixed(2)} / '
        '${(durationMs / 1000).toStringAsFixed(2)} 秒',
      ),
      const SizedBox(height: 8),
      Text(
        'video_player 回報的 size：${value.size.width.toInt()} × '
        '${value.size.height.toInt()}\n'
        'aspectRatio：${value.aspectRatio.toStringAsFixed(3)}\n'
        '這次拖動送出的跳轉次數：$_seeksThisDrag',
      ),
    ];
  }
}
