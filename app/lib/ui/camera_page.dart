import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../logic/recording_state.dart';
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
    with WidgetsBindingObserver, AutomaticKeepAliveClientMixin {
  /// 開始這次按壓的那根手指，和它按下時的高度（算往上滑了多少）。
  int? _pointer;
  double _startY = 0;

  /// 左右滑到別頁時不能把這一頁丟掉（錄影狀態、相機都在這裡）。
  @override
  bool get wantKeepAlive => true;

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
    super.build(context); // AutomaticKeepAliveClientMixin 要求
    final state = ref.watch(recordingControllerProvider);
    final controller = ref.read(recordingControllerProvider.notifier);
    final session = ref.read(cameraSessionProvider);
    final timeline = ref.watch(timelineControllerProvider);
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
              child: _TopStatus(state: state),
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
                  if (!timeline.ready)
                    _Message(
                      timeline.error != null
                          ? '時間軸的存檔有問題，現在不能錄影。請滑到剪輯頁看完整錯誤、處理後再回來。'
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
                      const SizedBox(width: 48),
                      _recordButton(state, controller, timeline),
                      IconButton(
                        key: const ValueKey('switch-camera'),
                        color: Colors.white,
                        tooltip: '切換鏡頭',
                        onPressed: state.canSwitchCamera
                            ? controller.switchCamera
                            : null,
                        icon: const Icon(Icons.cameraswitch),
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
        child: Container(
          width: 80,
          height: 80,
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
    );
  }

  void _lift(int pointer, RecordingController controller) {
    if (pointer == _pointer) _pointer = null;
    controller.release(pointer);
  }
}

class _TopStatus extends StatelessWidget {
  const _TopStatus({required this.state});

  final RecordingUiState state;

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
        if (text != null) Text(text, style: style),
        if (state.phase == RecordingPhase.recording) ...[
          Text(
            '${_clock(state.elapsed)} / ${_clock(recordingLimit)}',
            style: style,
          ),
          if (state.zoom > 1) Text('${_zoomText(state.zoom)}×', style: style),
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
