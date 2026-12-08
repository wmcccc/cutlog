// 實驗 R2（縮圖放哪）、R3 方法 1／2（影片放哪）、R4（怎麼找正式資料夾）。
// 打包時加 --dart-define=STORE_ONLY=true。
// 分三個階段，每次啟動跑一個，中間由電腦用 adb 做事：
//   1. 做縮圖、收影片      → adb shell am force-stop com.cutlog.app 再啟動
//   2. 重開 app 之後還在嗎 → adb shell pm clear --cache-only com.cutlog.app 再啟動
//   3. 清快取之後還在嗎    → 清掉測試資料夾
// 只動自己的 devtest_r 資料夾，不碰正式 app 的影片和匯出。

import 'dart:convert';
import 'dart:io';

import 'package:app/media/app_directory.dart';
import 'package:app/media/thumb_store.dart';
import 'package:app/media/thumbnailer.dart';
import 'package:app/media/video_info.dart';
import 'package:app/media/video_keeper.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';

import 'main.dart';

class _Folders {
  _Folders(this.cache, this.files);

  /// 暫存區（「清除快取」會刪）。
  final String cache;

  /// 正式資料夾。
  final String files;

  File get state => File('$files/state.json');

  TempThumbStore get temp => TempThumbStore(() async => cache);
  CachedThumbStore get cached => CachedThumbStore(() async => files);
}

Future<void> storeExperiments() async {
  final folders = _Folders(
    '${(await getTemporaryDirectory()).path}/devtest_r',
    '${(await getApplicationSupportDirectory()).path}/devtest_r',
  );

  var leftForeground = false;
  final lifecycle = AppLifecycleListener(
    onStateChange: (state) {
      log('INFO app 狀態變成 ${state.name}');
      if (state != AppLifecycleState.resumed) leftForeground = true;
    },
  );
  try {
    final Map<String, Object?>? state = folders.state.existsSync()
        ? jsonDecode(folders.state.readAsStringSync()) as Map<String, Object?>
        : null;
    switch (state?['phase']) {
      case null:
        log('PHASE 1');
        await _first(folders);
      case 1:
        log('PHASE 2');
        await _afterRestart(folders, state!);
      case 2:
        log('PHASE 3');
        await _afterCacheClear(folders, state!);
      default:
        fail('階段紀錄不認得', '$state\n請清掉 ${folders.files}');
    }
    if (leftForeground) fail('量測中離開了畫面', '時間不算數，要重跑');
  } finally {
    lifecycle.dispose();
  }
}

Future<void> _first(_Folders folders) async {
  for (final dir in [folders.cache, folders.files]) {
    final d = Directory(dir);
    if (d.existsSync()) d.deleteSync(recursive: true);
    d.createSync(recursive: true);
  }

  final appDirectory = await _appDirectories();
  final videos = await _keepVideos(folders);

  // R2：兩種方法做縮圖的程式一樣，短片和 160 秒只量時間和大小
  for (final (name, video) in [('直拍 10 秒', portrait), ('160 秒', chinesePath)]) {
    status.value = '做縮圖：$name';
    final store = folders.temp;
    final place = await store.open(video);
    await _makeThumbs(name, video, place.directory);
    final problem = await store.discard(place);
    if (problem != null) fail('$name 清縮圖', problem);
  }

  status.value = '做縮圖：145 秒，方法 1';
  final temp = folders.temp;
  final tempPlace = await temp.open(longVideo);
  await _makeThumbs('145 秒（方法 1）', longVideo, tempPlace.directory);

  status.value = '做縮圖：145 秒，方法 2';
  final cached = folders.cached;
  final cachedPlace = await cached.open(longVideo);
  final (coarse, fine) = await _makeThumbs(
    '145 秒（方法 2）',
    longVideo,
    cachedPlace.directory,
  );
  final watch = Stopwatch()..start();
  await cached.markComplete(cachedPlace, coarse: coarse, fine: fine);
  note('方法 2 寫完成紀錄', '${watch.elapsedMilliseconds} ms');

  folders.state.writeAsStringSync(
    jsonEncode({
      'phase': 1,
      'tempThumbs': tempPlace.directory,
      'appDirectory': appDirectory,
      ...videos,
    }),
    flush: true,
  );
}

Future<void> _afterRestart(_Folders folders, Map<String, Object?> state) async {
  final appDirectory = await _appDirectories();
  _check('R4 重開後路徑不變', appDirectory == state['appDirectory'], '$appDirectory');
  _check('R3 方法 1 重開後影片還在', _exists(state['moved']), '${state['moved']}');
  _check('R3 方法 2 重開後影片還在', _exists(state['inCache']), '${state['inCache']}');

  status.value = '重開後：方法 2';
  var watch = Stopwatch()..start();
  final cachedPlace = await folders.cached.open(longVideo);
  final ms = watch.elapsedMilliseconds;
  _check(
    'R2 方法 2 重開後直接用',
    cachedPlace.fine != null && cachedPlace.warnings.isEmpty,
    '$ms ms 拿到 ${cachedPlace.fine?.files.length} 張細縮圖'
        '${cachedPlace.warnings.join('\n')}',
  );

  status.value = '重開後：方法 1';
  final old = Directory(state['tempThumbs']! as String);
  final oldThere = old.existsSync();
  watch = Stopwatch()..start();
  final tempPlace = await folders.temp.open(longVideo);
  note(
    'R2 方法 1 重開後',
    '上次的縮圖 ${oldThere ? '還在' : '不見了'}，'
        '開啟時清掉：${!old.existsSync()}（${watch.elapsedMilliseconds} ms），要重做',
  );
  await _makeThumbs('145 秒（方法 1 重開重做）', longVideo, tempPlace.directory);

  folders.state.writeAsStringSync(
    jsonEncode({...state, 'phase': 2, 'tempThumbs': tempPlace.directory}),
    flush: true,
  );
}

Future<void> _afterCacheClear(
  _Folders folders,
  Map<String, Object?> state,
) async {
  note(
    'R2 方法 1 清快取後',
    '縮圖${Directory(state['tempThumbs']! as String).existsSync() ? '還在' : '不見了'}',
  );
  final cachedPlace = await folders.cached.open(longVideo);
  _check(
    'R2 方法 2 清快取後直接用',
    cachedPlace.fine != null,
    '${cachedPlace.fine?.files.length} 張${cachedPlace.warnings.join('\n')}',
  );
  _check('R3 方法 1 清快取後影片還在', _exists(state['moved']), '${state['moved']}');
  note(
    'R3 方法 2 清快取後',
    '影片${_exists(state['inCache']) ? '還在' : '不見了'}：${state['inCache']}',
  );

  for (final dir in [folders.cache, folders.files]) {
    final d = Directory(dir);
    if (d.existsSync()) d.deleteSync(recursive: true);
  }
  note('收尾', '測試資料夾已清掉');
}

/// R4：兩種方法各叫 20 次。回傳路徑。
Future<String?> _appDirectories() async {
  final paths = <String, String>{};
  for (final method in ['path_provider', 'channel']) {
    final find = appDirectoryFor(method);
    final times = <int>[];
    for (var i = 0; i < 20; i++) {
      final watch = Stopwatch()..start();
      paths[method] = await find();
      times.add(watch.elapsedMicroseconds);
    }
    final first = times.first;
    times.sort();
    note(
      'R4 $method',
      '${paths[method]}\n第一次 $first 微秒，中間值 ${times[times.length ~/ 2]} 微秒',
    );
  }
  _check('R4 兩種方法路徑一樣', paths['path_provider'] == paths['channel'], '$paths');
  return paths['path_provider'];
}

/// R3：自己在暫存區放一份複本，模仿 image_picker 給的檔案。
Future<Map<String, String>> _keepVideos(_Folders folders) async {
  Future<String> picked(String name) async {
    final dir = Directory('${folders.cache}/$name')..createSync();
    final watch = Stopwatch()..start();
    final copy = await File(longVideo).copy('${dir.path}/5092.mp4');
    note(
      'R3 複製 145 秒影片到暫存區（$name）',
      '${watch.elapsedMilliseconds} ms，${_megabytes(copy.lengthSync())}',
    );
    return copy.path;
  }

  status.value = 'R3：收影片';
  final forMove = await picked('picked_move');
  final mover = MoveVideoKeeper(() async => folders.files);
  var watch = Stopwatch()..start();
  final moved = await mover.keep(forMove);
  note('R3 方法 1 搬檔', '${watch.elapsedMicroseconds} 微秒\n$moved');
  _check(
    'R3 方法 1 搬完暫存區沒有殘留',
    !File(forMove).existsSync() && File(moved).existsSync(),
    moved,
  );

  final forCache = await picked('picked_cache');
  watch = Stopwatch()..start();
  final inCache = await const CacheVideoKeeper().keep(forCache);
  note('R3 方法 2 不搬', '${watch.elapsedMicroseconds} 微秒\n$inCache');

  return {'moved': moved, 'inCache': inCache};
}

/// 做兩段縮圖，記時間、張數、大小。
Future<(ThumbSet, ThumbSet)> _makeThumbs(
  String name,
  String video,
  String directory,
) async {
  final info = await readVideoInfo(runner, video);
  final watch = Stopwatch()..start();
  final job = Thumbnailer(runner).start(
    videoPath: video,
    videoLength: Duration(
      microseconds: (info.videoSeconds * Duration.microsecondsPerSecond)
          .round(),
    ),
    directory: directory,
  );
  var coarseMs = 0;
  final coarseDone = job.coarse.then((set) {
    coarseMs = watch.elapsedMilliseconds;
    return set;
  });
  final (coarse, fine) = await (coarseDone, job.fine).wait;
  final fineMs = watch.elapsedMilliseconds;

  var bytes = 0;
  for (final path in [...coarse.files, ...fine.files]) {
    bytes += File(path).lengthSync();
  }
  note(
    'R2 縮圖 $name',
    '第一段 $coarseMs ms（${coarse.files.length} 張），'
        '第二段在第 $fineMs ms 做完（${fine.files.length} 張），'
        '共 ${_megabytes(bytes)}',
  );
  return (coarse, fine);
}

void _check(String name, bool ok, String detail) =>
    ok ? pass(name, detail) : fail(name, detail);

bool _exists(Object? path) => path is String && File(path).existsSync();

String _megabytes(int bytes) =>
    '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
