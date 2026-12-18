import 'clip.dart';
import 'frame_time.dart';
import 'video_source.dart';

/// 用哪種編碼器：硬體（h264_mediacodec）或軟體（x264）。
enum Encoder { hardware, software }

/// 匯出的幀率（產品第 47 題：先固定 30fps）。
const int exportFps = 30;

/// 時間軸上的一段，加上匯出時要知道的原片資訊。
class ExportSource {
  const ExportSource({
    required this.clip,
    required this.videoLength,
    required this.hasAudio,
    this.flattenOnBlack = false,
  });

  final Clip clip;

  /// 原片有透明（GIF）：縮放後疊在黑底上，透明的地方是黑色。
  /// 不處理的話手機實測會變白色（`docs/verified.md`）。
  final bool flattenOnBlack;

  /// 原片長度（格數），用來檢查剪點。
  final int videoLength;

  /// 原片沒有聲音時，那段放靜音。
  final bool hasAudio;
}

/// 一句文字畫好的透明圖片，和它要疊在匯出影片的哪裡、哪幾格。
///
/// [x]、[y] 是圖片左上角在匯出畫面的像素（可以是負數，超出畫面的部分被切掉）；
/// [start]～[end) 是輸出格（[exportFps]），結束那格不顯示。
class ExportTextImage {
  const ExportTextImage({
    required this.path,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    required this.start,
    required this.end,
  });

  final String path;
  final int x;
  final int y;
  final int width;
  final int height;
  final int start;
  final int end;

  /// 圖片有沒有任何一部分在 [canvasWidth]×[canvasHeight] 的畫面內。
  bool visibleIn(int canvasWidth, int canvasHeight) =>
      x < canvasWidth && x + width > 0 && y < canvasHeight && y + height > 0;
}

/// 匯出影片的寬高（轉正後看到的）。
class ExportCanvas {
  const ExportCanvas(this.width, this.height);

  final int width;
  final int height;

  @override
  bool operator ==(Object other) =>
      other is ExportCanvas && other.width == width && other.height == height;

  @override
  int get hashCode => Object.hash(width, height);

  @override
  String toString() => '$width×$height';
}

/// 決定匯出畫面大小。[sizes] 是每段轉正後的寬高，照時間軸順序。
///
/// 規則（`specs/product.md`「匯出」）：方向和比例跟第一段；短邊預設 1080，
/// 但不超過最大的片段（不放大）；全部是 4K（短邊至少 2160）時是 4K。
/// 寬高一律是偶數（yuv420p 的要求）。
ExportCanvas exportCanvas(List<({int width, int height})> sizes) {
  if (sizes.isEmpty) throw ArgumentError('時間軸沒有片段，不能決定匯出大小');
  for (final size in sizes) {
    if (size.width <= 0 || size.height <= 0) {
      throw ArgumentError('片段的寬高不正確：${size.width}×${size.height}');
    }
  }
  int shortOf(({int width, int height}) s) =>
      s.width < s.height ? s.width : s.height;

  final shorts = sizes.map(shortOf);
  final int target;
  if (shorts.every((s) => s >= 2160)) {
    target = 2160;
  } else {
    final largest = shorts.reduce((a, b) => a > b ? a : b);
    target = largest < 1080 ? largest : 1080;
  }

  final first = sizes.first;
  final firstShort = shortOf(first);
  final firstLong = first.width < first.height ? first.height : first.width;
  final shortSide = _even(target);
  // 用整數算長邊，避免小數誤差：短邊 × 第一段長邊 ÷ 第一段短邊，四捨五入
  final longSide = _even(
    (target * firstLong * 2 + firstShort) ~/ (firstShort * 2),
  );
  return first.width < first.height
      ? ExportCanvas(shortSide, longSide)
      : ExportCanvas(longSide, shortSide);
}

/// 往下取到偶數，最小 2。
int _even(int value) => value < 2 ? 2 : value - value % 2;

/// 把整條時間軸變成一次 FFmpeg 匯出指令的參數（只產生參數，不執行）。
///
/// 每段用 `-ss`／`-t` 讀進來，各自換成 [exportFps]、切到剪點長度、縮放加黑邊，
/// 再用 concat 接起來，只編碼一次。沒聲音的段放靜音，輸出一定有聲音。
///
/// 每個選項都是獨立的一項，路徑有空格或引號也不會出錯。
/// 剪點不合理時丟出 [ClipException]（訊息有第幾段）；其他問題丟出 [ArgumentError]。
/// [encoder] 預設是硬體編碼；x264 不用位元率，但位元率仍要大於 0（兩條路規則一致）。
/// 好幾個錯誤同時發生時，只報第一個，順序：
/// 沒有片段 → 各段（片段 → 輸入路徑）→ 畫面大小 → 輸出路徑 → 位元率。
List<String> buildExportArguments(
  List<ExportSource> sources, {
  required ExportCanvas canvas,
  required int bitrate,
  required String outputPath,
  Encoder encoder = Encoder.hardware,
  List<ExportTextImage> textImages = const [],
}) {
  if (sources.isEmpty) throw ArgumentError('時間軸沒有片段，不能匯出');
  for (var i = 0; i < sources.length; i++) {
    final source = sources[i];
    try {
      validateClip(source.clip, videoLength: source.videoLength);
    } on ClipException catch (e) {
      throw ClipException('第 ${i + 1} 段：${e.message}');
    }
    if (!source.clip.isSolid) _checkInputPath(source.clip.file, index: i);
  }
  if (canvas.width <= 0 ||
      canvas.height <= 0 ||
      canvas.width.isOdd ||
      canvas.height.isOdd) {
    throw ArgumentError('匯出畫面大小必須是正的偶數：$canvas');
  }
  _checkOutputPath(
    outputPath,
    inputs: [
      for (final s in sources)
        if (!s.clip.isSolid) s.clip.file,
    ],
  );
  if (bitrate <= 0) {
    throw ArgumentError('位元率必須大於 0：$bitrate');
  }
  for (var i = 0; i < textImages.length; i++) {
    _checkTextImage(textImages[i], index: i);
  }
  // 整張都在畫面外的看不到，不放進指令
  final texts = [
    for (final t in textImages)
      if (t.visibleIn(canvas.width, canvas.height)) t,
  ];

  return [
    '-n', // 輸出檔已存在時由 ffmpeg 拒絕，不覆蓋
    for (final source in sources) ..._inputOptions(source, sources),
    // 排在片段輸入後面。-threads 1：每張圖只用一條解碼執行緒，句數多時
    // 不讓執行緒數爆量（手機實測 340 句會閃退，見 docs/verified.md）
    for (final text in texts) ...['-threads', '1', '-i', text.path],
    '-filter_complex', _filterGraph(sources, canvas, texts),
    '-map', '[v]',
    '-map', '[a]',
    ..._videoOptions(encoder, bitrate),
    '-c:a', 'aac',
    '-b:a', '192k',
    outputPath,
  ];
}

/// 這一段要放進指令的輸入選項。黑白不用輸入（濾鏡自己產生）。
List<String> _inputOptions(ExportSource source, List<ExportSource> all) {
  final clip = source.clip;
  switch (clip.type) {
    case ClipType.black:
    case ClipType.white:
      return const [];
    case ClipType.photo:
      // 只讀一張，延長成需要的長度由濾鏡做（不用 -loop：手機實測 saf: 相簿位置
      // 搭 -loop 1 會讓 image2 解多工緒原生當掉，見 docs/verified.md）
      return ['-i', clip.file];
    case ClipType.freeze:
      // GIF 不能用 -ss（見 _gifCut），整個讀進來由濾鏡取那一格
      if (source.flattenOnBlack) return ['-i', clip.file];
      // 只讀停的那一格；後面用濾鏡複製成需要的長度
      return [
        '-ss',
        _seconds(clip.freezeAt),
        '-t',
        _seconds(framesPerSecond ~/ 2),
        '-i',
        clip.file,
      ];
    case ClipType.video:
      if (source.flattenOnBlack) return ['-i', clip.file];
      return [
        '-ss', _seconds(clip.start),
        // 用格數相減再換算，避免四捨五入的誤差
        '-t', _seconds(clip.end - clip.start),
        '-i', clip.file,
      ];
  }
}

/// 匯出時每段要幾格（[exportFps]）。
///
/// 按整條累計的位置分配：剪點是 1/60 秒、匯出是 1/30 秒，每段各自進位
/// 的話誤差會一段一段累加。每段至少 1 格。
List<int> exportFrameCounts(List<Clip> clips) {
  const perFrame = framesPerSecond ~/ exportFps;
  var source = 0;
  var used = 0;
  final counts = <int>[];
  for (final clip in clips) {
    source += clipFrames(clip);
    final wanted = (source + perFrame ~/ 2) ~/ perFrame - used;
    final count = wanted < 1 ? 1 : wanted;
    counts.add(count);
    used += count;
  }
  return counts;
}

/// 每段：影像換幀率、切長度、縮放加黑邊；聲音統一格式、補滿或切到同樣長度。
/// 最後全部接起來成為 [v]、[a]。
String _filterGraph(
  List<ExportSource> sources,
  ExportCanvas canvas,
  List<ExportTextImage> texts,
) {
  final w = canvas.width;
  final h = canvas.height;
  const audioFormat = 'aformat=sample_fmts=fltp:channel_layouts=stereo';
  final parts = <String>[];
  final pairs = StringBuffer();
  final counts = exportFrameCounts([for (final s in sources) s.clip]);
  const samplesPerFrame = 48000 ~/ exportFps;
  var nextInput = 0;
  for (var i = 0; i < sources.length; i++) {
    final source = sources[i];
    final samples = counts[i] * samplesPerFrame;
    if (source.clip.isStill) {
      final input = source.clip.isSolid ? -1 : nextInput++;
      parts.add(
        _stillVideo(
          source.clip,
          input,
          counts[i],
          i,
          canvas,
          flatten: source.flattenOnBlack,
        ),
      );
      parts.add(
        'anullsrc=channel_layout=stereo:sample_rate=48000,'
        '$audioFormat,atrim=end_sample=$samples[a$i]',
      );
      pairs.write('[v$i][a$i]');
      continue;
    }
    final input = nextInput++;
    // 換幀率後照格數切：原片實際幀率不是整數（如 60.024）時 FFmpeg 會多收
    // 1 格；tpad 是反過來少 1 格時用最後一格補上
    final clip = source.clip;
    // 變速：先改影像時間再換幀率，這樣 2 倍速不會先丟掉要用的格子
    final retime = clip.speed == defaultSpeed
        ? ''
        : 'setpts=(PTS-STARTPTS)*100/${clip.speed},';
    // 快轉時 fps 會每隔幾格丟一格（2 倍速＝丟一半，看起來一跳一跳）；
    // framerate 把相鄰格混合，動作比較連續（手機實測，docs/decisions.md）。
    // 慢轉是重複格，不需要混合
    final toFps = clip.speed > defaultSpeed
        ? 'framerate=fps=$exportFps'
        : 'fps=$exportFps';
    final cut = source.flattenOnBlack
        ? _gifCut(clip.start, clip.end - clip.start)
        : '';
    final fitted =
        '[$input:v]$cut$retime$toFps,tpad=stop_mode=clone:stop_duration=1,'
        'trim=end_frame=${counts[i]},setpts=PTS-STARTPTS,'
        'scale=$w:$h:force_original_aspect_ratio=decrease:force_divisible_by=2';
    parts.add(
      source.flattenOnBlack
          ? _overBlack(fitted, i, counts[i], canvas)
          : '$fitted,pad=$w:$h:(ow-iw)/2:(oh-ih)/2:color=black,setsar=1,'
                '$_toTv[v$i]',
    );
    final tempo = clip.speed == defaultSpeed
        ? ''
        : 'atempo=${(clip.speed / 100).toStringAsFixed(6)},';
    final gain = clip.volume == defaultVolume
        ? ''
        : 'volume=${(clip.volume / 100).toStringAsFixed(6)},';
    // 音量 0：直接放靜音（不用原片的聲音）
    final silent = !source.hasAudio || clip.volume == 0;
    parts.add(
      !silent
          ? '[$input:a]aresample=48000,$audioFormat,$tempo${gain}apad,'
                'atrim=end_sample=$samples,asetpts=PTS-STARTPTS[a$i]'
          : 'anullsrc=channel_layout=stereo:sample_rate=48000,'
                '$audioFormat,atrim=end_sample=$samples[a$i]',
    );
    pairs.write('[v$i][a$i]');
  }
  if (texts.isEmpty) {
    parts.add('${pairs}concat=n=${sources.length}:v=1:a=1[v][a]');
    return parts.join(';');
  }
  // 接起來後，文字一句一句疊上去（先疊的在下面）。疊完再明確轉一次 tv、yuv420p
  parts.add('${pairs}concat=n=${sources.length}:v=1:a=1[cv][a]');
  var previous = 'cv';
  for (var k = 0; k < texts.length; k++) {
    final text = texts[k];
    parts.add(
      '[$previous][${nextInput + k}:v]overlay=${text.x}:${text.y}:'
      "enable='between(n,${text.start},${text.end - 1})'[o$k]",
    );
    previous = 'o$k';
  }
  parts.add('[$previous]$_toTv[v]');
  return parts.join(';');
}

/// [fitted]（已縮放到框內、還沒補黑邊）疊在黑底中間，透明的地方是黑色，輸出 `[v$i]`。
/// 黑底是無限長，用 `shortest` 跟著畫面結束，再切成 [count] 格。
String _overBlack(String fitted, int i, int count, ExportCanvas canvas) =>
    '$fitted,format=rgba[g$i];'
    'color=c=black:s=${canvas.width}x${canvas.height}:r=$exportFps[bg$i];'
    '[bg$i][g$i]overlay=(W-w)/2:(H-h)/2:shortest=1:format=auto,'
    'trim=end_frame=$count,setpts=PTS-STARTPTS,setsar=1,$_toTv[v$i]';

/// 每一段送進 concat 前，明確轉成標準亮度範圍（tv，16～235）再轉 yuv420p。
///
/// 手機實測（FFmpeg 8.1.3）：時間軸有 JPEG 照片（全範圍 pc）時，沒有這一步整支
/// 輸出會被標成 `yuvj420p`／`color_range=pc`；電腦 FFmpeg 6.1 重現不了。
const _toTv = 'scale=out_range=tv,format=yuv420p';

/// GIF 取第 [start] 格起 [frames] 格（1 格 = 1/60 秒）。
///
/// 不用 `-ss`：手機實測 GIF 用 `-ss` 跳到最後一格開始之後會讀不到畫面
/// （匯出變全黑）。改成整個讀進來、先換成 60 格再照格數切，
/// 跟預覽小檔（`fps=60`）同一個格子。
String _gifCut(int start, int frames) =>
    'fps=$framesPerSecond,trim=start_frame=$start:end_frame=${start + frames},'
    'setpts=PTS-STARTPTS,';

/// 靜止段的影像：[input] 是輸入編號（黑白是 -1）、[count] 是匯出格數。
/// [flatten] 是定格的原片有透明（GIF）。
String _stillVideo(
  Clip clip,
  int input,
  int count,
  int i,
  ExportCanvas canvas, {
  bool flatten = false,
}) {
  final w = canvas.width;
  final h = canvas.height;
  const tail = 'setsar=1,$_toTv';
  switch (clip.type) {
    case ClipType.black:
    case ClipType.white:
      final color = clip.type == ClipType.black ? 'black' : 'white';
      return 'color=c=$color:s=${w}x$h:r=$exportFps,'
          'trim=end_frame=$count,setpts=PTS-STARTPTS,$tail[v$i]';
    case ClipType.photo:
      // 縮放後疊在黑底上：有透明的圖，透明的地方是黑色
      final secs = (count / exportFps + 1).toStringAsFixed(6);
      return 'color=c=black:s=${w}x$h:r=$exportFps:d=$secs[bg$i];'
          '[$input:v]trim=end_frame=1,setpts=PTS-STARTPTS,'
          'scale=$w:$h:force_original_aspect_ratio=decrease:force_divisible_by=2,'
          'format=rgba[ph$i];'
          '[bg$i][ph$i]overlay=(W-w)/2:(H-h)/2:format=auto,'
          'trim=end_frame=$count,setpts=PTS-STARTPTS,$tail[v$i]';
    case ClipType.freeze:
      final secs = (count / exportFps + 1).toStringAsFixed(6);
      // GIF 沒有 -ss 讀到那一格，由濾鏡取；一般影片已經 -ss 到那一格
      final pick = flatten
          ? _gifCut(clip.freezeAt, 1)
          : 'trim=end_frame=1,setpts=PTS-STARTPTS,';
      final fitted =
          '[$input:v]$pick'
          'tpad=stop_mode=clone:stop_duration=$secs,fps=$exportFps,'
          'trim=end_frame=$count,setpts=PTS-STARTPTS,'
          'scale=$w:$h:force_original_aspect_ratio=decrease:force_divisible_by=2';
      return flatten
          ? _overBlack(fitted, i, count, canvas)
          : '$fitted,pad=$w:$h:(ow-iw)/2:(oh-ih)/2:color=black,$tail[v$i]';
    case ClipType.video:
      throw StateError('影片不是靜止段');
  }
}

/// 影像編碼的參數。x264 用 crf 控制畫質，不用位元率。
List<String> _videoOptions(Encoder encoder, int bitrate) {
  switch (encoder) {
    case Encoder.hardware:
      return [
        '-c:v',
        'h264_mediacodec',
        '-b:v',
        '$bitrate',
        '-pix_fmt',
        'yuv420p',
      ];
    case Encoder.software:
      return [
        '-c:v', 'libx264', '-preset', 'medium', '-crf', '18', //
        '-pix_fmt', 'yuv420p',
      ];
  }
}

/// 格數換成秒數文字，固定 6 位小數（不會出現 1e10 這種寫法）。
String _seconds(int frames) => frameToSeconds(frames).toStringAsFixed(6);

/// 輸入可以是檔案路徑或相簿位置；輸出只能是檔案路徑。
void _checkInputPath(String path, {required int index}) {
  if (!path.startsWith('/') && !isContentUri(path)) {
    throw ArgumentError('第 ${index + 1} 段的路徑必須是絕對路徑（以 / 開頭）：$path');
  }
  if (path.contains('\u0000')) {
    throw ArgumentError('第 ${index + 1} 段的路徑含有空字元，不能使用');
  }
}

void _checkTextImage(ExportTextImage text, {required int index}) {
  final name = '第 ${index + 1} 張文字圖片';
  if (!text.path.startsWith('/') || text.path.contains('\u0000')) {
    throw ArgumentError('$name 的路徑不正確：${text.path}');
  }
  if (text.width <= 0 || text.height <= 0) {
    throw ArgumentError('$name 的大小不正確：${text.width}×${text.height}');
  }
  if (text.start < 0 || text.end <= text.start) {
    throw ArgumentError('$name 的時間不正確：${text.start}～${text.end} 格');
  }
}

void _checkOutputPath(String path, {required List<String> inputs}) {
  if (path.trim().isEmpty) {
    throw ArgumentError('輸出路徑是空的');
  }
  if (!path.startsWith('/')) {
    throw ArgumentError('輸出路徑必須是絕對路徑（以 / 開頭）：$path');
  }
  if (path.contains('\u0000')) {
    throw ArgumentError('輸出路徑含有空字元，不能使用');
  }
  // 只收小寫：存相簿那邊只認小寫 .mp4，大寫匯出了也存不進相簿
  if (!path.endsWith('.mp4')) {
    throw ArgumentError('輸出檔必須是 .mp4（副檔名只能小寫）：$path');
  }
  if (inputs.contains(path)) {
    throw ArgumentError('輸出不能跟原片是同一個檔案：$path');
  }
}
