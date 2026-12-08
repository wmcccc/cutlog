// 實驗 R2（縮圖放哪）、R3 方法 1／2（影片放哪）、R4（怎麼找正式資料夾）。
// 打包時加 --dart-define=STORE_ONLY=true。
// 分三個階段，每次啟動跑一個，中間由電腦用 adb 做事：
//   1. 做縮圖、收影片      → adb shell am force-stop com.cutlog.app 再啟動
//   2. 重開 app 之後還在嗎 → adb shell pm clear --cache-only com.cutlog.app 再啟動
//   3. 清快取之後還在嗎    → 清掉測試資料夾
// 只動自己的 devtest_r 資料夾，不碰正式 app 的影片和匯出。
//
// R2 方法 2b（方法 2 的做法，但放暫存區）：再加 --dart-define=THUMBS_2B=true，
// 只跑 2b（資料夾 devtest_2b），一樣分三次啟動：
//   1. 做縮圖                 → force-stop 再啟動
//   2. 重開直接用；測試程式自己刪一部分要重做；最後印出 READY 並等著，
//      電腦跑 adb shell pm trim-caches 999G（會清手機上所有 app 的快取）
//                             → force-stop（需要的話再 trim 一次）再啟動
//   3. 看剩下什麼，清掉測試資料夾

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

const _thumbs2b = bool.fromEnvironment('THUMBS_2B');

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
    if (_thumbs2b) {
      await _run2b();
      if (leftForeground) fail('量測中離開了畫面', '時間不算數，要重跑');
      return;
    }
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

Future<void> _run2b() async {
  final cache = '${(await getTemporaryDirectory()).path}/devtest_2b';
  // 階段紀錄和備份放正式資料夾，清快取不會動到
  final files = '${(await getApplicationSupportDirectory()).path}/devtest_2b';
  final store = CachedThumbStore(() async => cache);
  final stateFile = File('$files/state.json');
  final state = stateFile.existsSync()
      ? jsonDecode(stateFile.readAsStringSync()) as Map<String, Object?>
      : null;
  void save(int phase, String directory) => stateFile.writeAsStringSync(
    jsonEncode({'phase': phase, 'directory': directory}),
    flush: true,
  );

  switch (state?['phase']) {
    case null:
      log('PHASE 2b-1');
      _remove(cache);
      _remove(files);
      Directory(files).createSync(recursive: true);
      status.value = '2b：做縮圖';
      final place = await store.open(longVideo);
      _check('2b 第一次沒有舊的', place.fine == null, place.directory);
      await _remake2b(store, place, '145 秒（2b）');
      save(1, place.directory);
    case 1:
      log('PHASE 2b-2');
      final directory = state!['directory']! as String;
      status.value = '2b：重開後';
      final watch = Stopwatch()..start();
      final hit = await store.open(longVideo);
      _check(
        '2b 重開後直接用',
        hit.fine != null && hit.warnings.isEmpty && hit.directory == directory,
        '${watch.elapsedMilliseconds} ms 拿到 ${hit.fine?.files.length} 張細縮圖'
            '${hit.warnings.join('\n')}',
      );
      if (hit.coarse == null || hit.fine == null) return;
      await _partialDeletes(store, cache, '$files/backup', hit);

      // 真的重做一次（上面只確認「要重做」）
      File(hit.fine!.files[hit.fine!.files.length ~/ 2]).deleteSync();
      final miss = await store.open(longVideo);
      _check('2b 缺一張後要重做', miss.fine == null, miss.warnings.join('\n'));
      status.value = '2b：重做縮圖';
      await _remake2b(store, miss, '145 秒（2b 缺一張後重做）');
      final again = await store.open(longVideo);
      _check(
        '2b 重做完又能直接用',
        again.fine != null && again.warnings.isEmpty,
        '${again.fine?.files.length} 張',
      );
      save(2, again.directory);
      await _waitForSystemClear(store, again);
    case 2:
      log('PHASE 2b-3');
      final directory = state!['directory']! as String;
      note('2b 重開後暫存區', _describeFolder(directory));
      final place = await store.open(longVideo);
      note(
        '2b 重開後打開',
        '${place.fine == null ? '要重做' : '直接用 ${place.fine!.files.length} 張'}'
            '\n${place.warnings.join('\n')}',
      );
      if (place.fine == null) {
        await _remake2b(store, place, '145 秒（2b 清掉後重做）');
        _check(
          '2b 清掉後重做完能直接用',
          (await store.open(longVideo)).fine != null,
          place.directory,
        );
      }
      _remove(cache);
      _remove(files);
      note('收尾', '2b 測試資料夾已清掉');
    default:
      fail('階段紀錄不認得', '$state\n請清掉 $files');
  }
}

Future<void> _remake2b(
  CachedThumbStore store,
  ThumbPlace place,
  String name,
) async {
  final (coarse, fine) = await _makeThumbs(name, longVideo, place.directory);
  await store.markComplete(place, coarse: coarse, fine: fine);
}

/// 一種一種弄壞：每次都要「整份重做」，再從備份放回去做下一種。
Future<void> _partialDeletes(
  CachedThumbStore store,
  String cache,
  String backup,
  ThumbPlace good,
) async {
  final directory = good.directory;
  final coarse = good.coarse!.files;
  final fine = good.fine!.files;
  _copyFolder(directory, backup);

  // (名稱, 怎麼弄壞, 警告裡要出現的路徑；null = 不該有警告)
  final cases = <(String, void Function(), String?)>[
    ('少第一張細縮圖', () => File(fine.first).deleteSync(), fine.first),
    (
      '少中間一張細縮圖',
      () => File(fine[fine.length ~/ 2]).deleteSync(),
      fine[fine.length ~/ 2],
    ),
    ('少最後一張細縮圖', () => File(fine.last).deleteSync(), fine.last),
    ('少一張第一段縮圖', () => File(coarse.last).deleteSync(), coarse.last),
    ('一張變成空檔', () => File(fine[1]).writeAsBytesSync([]), fine[1]),
    ('細縮圖資料夾整個不見', () => _remove('$directory/fine'), fine.first),
    ('只少完成紀錄', () => File('$directory/done.json').deleteSync(), null),
    ('這支影片的資料夾不見', () => _remove(directory), null),
    ('thumbs 資料夾不見', () => _remove('$cache/thumbs'), null),
    ('整個測試暫存區不見', () => _remove(cache), null),
  ];

  for (final (name, damage, expected) in cases) {
    status.value = '2b：$name';
    damage();
    final watch = Stopwatch()..start();
    final place = await store.open(longVideo);
    final warnings = place.warnings.join('\n');
    _check(
      '2b $name → 要重做',
      place.coarse == null &&
          place.fine == null &&
          !Directory(place.directory).existsSync() &&
          (expected == null ? warnings.isEmpty : warnings.contains(expected)),
      '${watch.elapsedMilliseconds} ms，'
          '${warnings.isEmpty ? '沒有警告' : warnings}',
    );

    _remove(directory);
    _copyFolder(backup, directory);
    final restored = await store.open(longVideo);
    if (restored.fine == null || restored.warnings.isNotEmpty) {
      fail('$name 之後放不回備份，後面不能測', restored.warnings.join('\n'));
      throw StateError('備份放回失敗');
    }
  }
  _remove(backup);
}

/// app 開著，等電腦叫系統清快取；每秒看一次還剩幾張。
Future<void> _waitForSystemClear(
  CachedThumbStore store,
  ThumbPlace place,
) async {
  final all = [...place.coarse!.files, ...place.fine!.files];
  int left() => all.where((f) => File(f).existsSync()).length;

  status.value = '2b：等系統清快取';
  log('READY 現在可以跑 pm trim-caches（共 ${all.length} 張）');
  final watch = Stopwatch()..start();
  var last = left();
  int? changedAt;
  while (watch.elapsed < const Duration(minutes: 3)) {
    await Future<void>.delayed(const Duration(seconds: 1));
    final now = left();
    if (now != last) {
      log('INFO 第 ${watch.elapsed.inSeconds} 秒剩 $now 張');
      last = now;
      changedAt = watch.elapsed.inSeconds;
    }
    // 10 秒沒再變就當作清完
    if (changedAt != null && watch.elapsed.inSeconds - changedAt >= 10) break;
  }
  note('2b app 開著時系統清快取', _describeFolder(place.directory));

  final after = await store.open(longVideo);
  _check(
    '2b 清完打開：缺了才重做、沒缺就直接用',
    (after.fine == null) ==
        (last < all.length ||
            !File('${place.directory}/done.json').existsSync()),
    '剩 $last／${all.length} 張，'
        '${after.fine == null ? '要重做' : '直接用'}\n${after.warnings.join('\n')}',
  );
  if (after.fine == null) {
    await _remake2b(store, after, '145 秒（2b 系統清掉後重做）');
  }
}

String _describeFolder(String directory) {
  final d = Directory(directory);
  if (!d.existsSync()) return '資料夾不見了：$directory';
  final names = d.listSync(recursive: true).whereType<File>().toList();
  final marker = File('$directory/done.json').existsSync();
  return '資料夾還在，${names.length} 個檔案，完成紀錄${marker ? '還在' : '不見了'}';
}

void _remove(String path) {
  final d = Directory(path);
  if (d.existsSync()) d.deleteSync(recursive: true);
}

void _copyFolder(String from, String to) {
  Directory(to).createSync(recursive: true);
  for (final entity in Directory(from).listSync(recursive: true)) {
    final target = '$to${entity.path.substring(from.length)}';
    if (entity is Directory) {
      Directory(target).createSync(recursive: true);
    } else if (entity is File) {
      File(target).parent.createSync(recursive: true);
      // copy 不保留修改時間沒關係：紀錄比對的是影片，不是縮圖
      entity.copySync(target);
    }
  }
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
