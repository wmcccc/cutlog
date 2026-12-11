import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show DeviceOrientation;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../logic/phone_orientation.dart';
import '../logic/recording_state.dart';
import '../media/cover_maker.dart';
import 'covers_controller.dart';
import 'editor_route.dart';
import 'phone_orientation.dart';
import 'recording_controller.dart';
import 'timeline_controller.dart';

/// 往上滑這麼多像素，就放大到相機的最大倍數。
const double zoomFullDistance = 300;

/// 拍攝頁：相機畫面、錄影鈕（按住錄、放開停、上下滑變焦）、切換鏡頭。
/// 畫面只讀 [RecordingUiState]、叫 [RecordingController]，不自己判斷錄影的規則。
class CameraPage extends ConsumerStatefulWidget {
  const CameraPage({super.key});

  @override
  ConsumerState<CameraPage> createState() => _CameraPageState();
}

class _CameraPageState extends ConsumerState<CameraPage>
    with WidgetsBindingObserver {
  /// 開始這次按壓的那根手指，和它按下時的高度（算往上滑了多少）。
  int? _pointer;
  double _startY = 0;

  /// 錄影鈕縮小中：相機開始錄要一小段時間，先讓人知道按到了。
  bool _shrunk = false;

  /// 離開 app 之後（hidden、paused、detached）才回來；
  /// 系統對話框（例：權限）只會 inactive 再 resumed。
  bool _leftApp = false;

  @override
  void didChangeAppLifecycleState(AppLifecycleState lifecycle) {
    final controller = ref.read(recordingControllerProvider.notifier);
    if (lifecycle == AppLifecycleState.resumed) {
      final left = _leftApp;
      _leftApp = false;
      controller.resume(leftApp: left);
      return;
    }
    if (lifecycle != AppLifecycleState.inactive) _leftApp = true;
    // inactive、hidden、paused、detached：相機要被收走了
    controller.interrupt();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // 建畫面途中不能改狀態，等第一格畫完
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(recordingControllerProvider.notifier).openCamera();
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(recordingControllerProvider);
    final controller = ref.read(recordingControllerProvider.notifier);
    final session = ref.read(cameraSessionProvider);
    final timeline = ref.watch(timelineControllerProvider);
    final orientation = ref.watch(phoneOrientationProvider);
    // 版面固定直向，只有圖示和短字原地轉正（像手機內建相機）
    final turns = iconTurns(orientation.value ?? DeviceOrientation.portraitUp);
    final showPreview =
        state.machine.cameraAvailable &&
        state.phase != RecordingPhase.switching &&
        session.isOpen;

    return ColoredBox(
      color: Colors.black,
      child: SafeArea(
        child: Stack(
          children: [
            // 前鏡頭畫面本來就像照鏡子（套件預設），不用另外翻
            if (showPreview) Positioned.fill(child: session.buildPreview()),
            Positioned(
              top: 12,
              left: 16,
              right: 16,
              child: _TopStatus(state: state, turns: turns),
            ),
            Positioned(
              left: 16,
              right: 16,
              bottom: 24,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (state.error != null)
                    _Message(
                      state.error!,
                      color: Theme.of(context).colorScheme.error,
                    ),
                  if (state.notice != null)
                    _Message(state.notice!, color: Colors.white),
                  if (orientation.error case final error?)
                    _Message(
                      '讀不到手機方向，現在錄的影片一律標成直拿（橫拿錄的會是側躺的）。\n'
                      '$error',
                      color: Theme.of(context).colorScheme.error,
                    ),
                  if (!timeline.ready)
                    _Message(
                      timeline.error != null
                          ? '時間軸的存檔有問題，現在不能錄影。請按左下角進剪輯頁看完整錯誤、處理後再回來。'
                          : '整理中…（整理好才能錄影）',
                      color: Colors.white,
                    ),
                  if (state.phase == RecordingPhase.notReady)
                    FilledButton(
                      key: const ValueKey('retry-camera'),
                      onPressed: controller.openCamera,
                      child: const Text('重新開相機'),
                    ),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      _EditorButton(
                        // 錄影中（含開始中、停止中、收檔中、切換鏡頭中）不能離開；
                        // 相機打不開時照樣可以去剪輯
                        enabled:
                            state.phase == RecordingPhase.ready ||
                            state.phase == RecordingPhase.notReady,
                        timeline: timeline,
                        turns: turns,
                      ),
                      _recordButton(state, controller, timeline),
                      IconButton(
                        key: const ValueKey('switch-camera'),
                        color: Colors.white,
                        tooltip: '切換鏡頭',
                        onPressed: state.canSwitchCamera
                            ? controller.switchCamera
                            : null,
                        icon: _Upright(
                          turns: turns,
                          child: const Icon(Icons.cameraswitch),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 用 [Listener] 而不是按鈕：手指滑出按鈕後還要繼續收到移動和放開。
  Widget _recordButton(
    RecordingUiState state,
    RecordingController controller,
    TimelineState timeline,
  ) {
    final recording = state.phase == RecordingPhase.recording;
    final enabled =
        (state.phase == RecordingPhase.ready && timeline.ready) || recording;
    return Listener(
      key: const ValueKey('record-button'),
      onPointerDown: (event) {
        if (_pointer == null) {
          _pointer = event.pointer;
          _startY = event.position.dy;
          // 收檔中按下也算數（存好會接著錄），所以不能只看 [enabled]
          final counts =
              timeline.ready &&
              state.machine.cameraAvailable &&
              state.phase != RecordingPhase.switching;
          if (counts) setState(() => _shrunk = true);
        }
        controller.press(event.pointer);
      },
      onPointerMove: (event) {
        if (event.pointer != _pointer) return;
        controller.dragZoom(
          _startY - event.position.dy,
          fullDistance: zoomFullDistance,
        );
      },
      onPointerUp: (event) => _lift(event.pointer, controller),
      onPointerCancel: (event) => _lift(event.pointer, controller),
      child: Semantics(
        button: true,
        enabled: enabled,
        label: '按住錄影',
        // 只縮畫出來的圓，能按的範圍不變
        child: SizedBox.square(
          dimension: 80,
          child: AnimatedScale(
            key: const ValueKey('record-shrink'),
            scale: _shrunk ? 0.85 : 1,
            duration: const Duration(milliseconds: 80),
            child: Container(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 4),
                color: recording
                    ? Colors.red
                    : enabled
                    ? Colors.white24
                    : Colors.white10,
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _lift(int pointer, RecordingController controller) {
    if (pointer == _pointer) {
      _pointer = null;
      if (_shrunk) setState(() => _shrunk = false);
    }
    controller.release(pointer);
  }
}

/// 左下角進剪輯頁的按鈕：像手機相機角落的相簿縮圖，顯示最後一段的封面。
/// 最後一段的封面還沒做好或做失敗就顯示圖示（不拿別段的封面頂替）。
class _EditorButton extends ConsumerWidget {
  const _EditorButton({
    required this.enabled,
    required this.timeline,
    required this.turns,
  });

  final bool enabled;
  final TimelineState timeline;
  final double turns;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final covers = ref.watch(coversControllerProvider);
    final clips = timeline.clips;
    final cover = clips.isEmpty
        ? null
        : covers.ready[CoverMaker.nameFor(clips.last)];
    return IconButton(
      key: const ValueKey('open-editor'),
      tooltip: '剪輯',
      padding: EdgeInsets.zero,
      onPressed: enabled ? () => openEditor(context) : null,
      icon: Opacity(
        opacity: enabled ? 1 : 0.4,
        child: _Upright(
          turns: turns,
          child: Container(
            width: 48,
            height: 48,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: Colors.white, width: 2),
            ),
            child: cover != null
                ? Image.file(
                    File(cover),
                    key: const ValueKey('editor-cover'),
                    fit: BoxFit.cover,
                    // 封面檔讀不到（例：被刪掉）：顯示壞圖示，不假裝沒事
                    errorBuilder: (_, _, _) => const Icon(
                      Icons.broken_image,
                      key: ValueKey('editor-cover-broken'),
                      color: Colors.white,
                    ),
                  )
                : const _EditorIcon(),
          ),
        ),
      ),
    );
  }
}

/// 把圖示或短字原地轉正（手機橫拿時），版面不動。
class _Upright extends StatelessWidget {
  const _Upright({required this.turns, required this.child});

  final double turns;
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedRotation(
    turns: turns,
    duration: const Duration(milliseconds: 250),
    child: child,
  );
}

class _EditorIcon extends StatelessWidget {
  const _EditorIcon();

  @override
  Widget build(BuildContext context) =>
      const Icon(Icons.video_library, color: Colors.white);
}

class _TopStatus extends StatelessWidget {
  const _TopStatus({required this.state, required this.turns});

  final RecordingUiState state;
  final double turns;

  @override
  Widget build(BuildContext context) {
    const style = TextStyle(color: Colors.white, fontSize: 18);
    final text = switch (state.phase) {
      RecordingPhase.recording => '錄影中',
      RecordingPhase.stopping || RecordingPhase.saving => '儲存中…',
      _ => null,
    };
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        if (text != null)
          _Upright(
            turns: turns,
            child: Text(text, style: style),
          ),
        if (state.phase == RecordingPhase.recording) ...[
          _Upright(
            turns: turns,
            child: Text(
              '${_clock(state.elapsed)} / ${_clock(recordingLimit)}',
              style: style,
            ),
          ),
          if (state.zoom > 1)
            _Upright(
              turns: turns,
              child: Text('${_zoomText(state.zoom)}×', style: style),
            ),
        ],
      ],
    );
  }
}

String _clock(Duration d) {
  final seconds = d.inSeconds;
  return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
}

String _zoomText(double zoom) => zoom.toStringAsFixed(1);

class _Message extends StatelessWidget {
  const _Message(this.text, {required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    color: Colors.black54,
    padding: const EdgeInsets.all(8),
    margin: const EdgeInsets.only(bottom: 8),
    constraints: const BoxConstraints(maxHeight: 160),
    child: SingleChildScrollView(
      child: SelectableText(text, style: TextStyle(color: color)),
    ),
  );
}
