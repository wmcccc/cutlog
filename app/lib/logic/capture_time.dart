/// 拍攝時間：從檔案記的時間算出「開始拍的時間」，換成手機時區顯示。
/// 規則見 `specs/product.md`「時間戳」，手機實測見 `docs/verified.md`（小項 0-4）。
library;

/// 某個 UTC 時刻，手機時區比 UTC 快多少。用函式傳進來，是為了測試能換成固定時區，
/// 也讓夏令時間照「拍攝那一天」的時差算，不是照今天。
typedef ZoneOffset = Duration Function(DateTime utc);

/// 手機目前設定的時區。
Duration phoneZoneOffset(DateTime utc) => utc.toLocal().timeZoneOffset;

/// 早於這一年當成「沒有時間」（有些手機沒記時間時寫 1904 或 1970）。
const int firstValidYear = 1980;

/// 一支檔案的拍攝時間讀出來的結果。
sealed class CaptureInfo {
  const CaptureInfo();
}

/// 有時間。[wall] 是手機時區的「牆上時間」（用 UTC 型別的 DateTime 存，只看年月日時分）。
class CaptureAt extends CaptureInfo {
  const CaptureAt(this.wall);

  final DateTime wall;

  /// 畫在畫面上的字，例：`2026.12.20 09:41`。
  String get label => formatCapture(wall);

  @override
  bool operator ==(Object other) => other is CaptureAt && label == other.label;

  @override
  int get hashCode => label.hashCode;
}

/// 檔案本來就沒記時間（或記的不能用）。不顯示時間戳，[reason] 記下原因。
class CaptureNone extends CaptureInfo {
  const CaptureNone(this.reason);

  final String reason;

  @override
  bool operator ==(Object other) =>
      other is CaptureNone && reason == other.reason;

  @override
  int get hashCode => reason.hashCode;
}

/// 讀的過程出錯（權限沒了、檔案不見、程式給的資料不對）。[message] 是完整錯誤，
/// 要顯示給使用者，跟「本來就沒記」分開。
class CaptureError extends CaptureInfo {
  const CaptureError(this.message);

  final String message;

  @override
  bool operator ==(Object other) =>
      other is CaptureError && message == other.message;

  @override
  int get hashCode => message.hashCode;
}

/// `2026.01.05 07:03`；秒數不顯示（直接捨去）。
String formatCapture(DateTime wall) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${wall.year.toString().padLeft(4, '0')}.${two(wall.month)}.'
      '${two(wall.day)} ${two(wall.hour)}:${two(wall.minute)}';
}

final RegExp _isoPattern = RegExp(
  r'^(\d{4})-(\d{2})-(\d{2})[T ](\d{2}):(\d{2}):(\d{2})(?:\.\d+)?\s*(Z|[+-]\d{2}:?\d{2})?$',
);
final RegExp _exifPattern = RegExp(
  r'^(\d{4}):(\d{2}):(\d{2}) (\d{2}):(\d{2}):(\d{2})(?:\.\d+)?$',
);
final RegExp _offsetPattern = RegExp(r'^(Z|([+-])(\d{2}):(\d{2}))$');

/// 影片的時間。[creationTime] 是 ffprobe 讀到的 `creation_time`（UTC）。
///
/// [isEndTime]：這個時間是「錄完」的時間（相簿匯入的相機影片），要減掉
/// [videoSeconds]（影像長度）算回開始；app 自己錄的影片記的就是開始，不減。
CaptureInfo videoCaptureInfo({
  required String? creationTime,
  required double videoSeconds,
  required bool isEndTime,
  ZoneOffset zone = phoneZoneOffset,
}) {
  final raw = creationTime?.trim() ?? '';
  if (raw.isEmpty) return const CaptureNone('檔案沒有記拍攝時間');
  final m = _isoPattern.firstMatch(raw);
  if (m == null) return CaptureNone('拍攝時間的格式看不懂：「$creationTime」');
  final fields = [for (var i = 1; i <= 6; i++) int.parse(m.group(i)!)];
  var utc = _checked(fields);
  if (utc == null) return CaptureNone('拍攝時間不是真的日期：「$creationTime」');
  final offset = m.group(7);
  if (offset != null && offset != 'Z') {
    final sign = offset.startsWith('-') ? -1 : 1;
    final digits = offset.substring(1).replaceAll(':', '');
    final hours = int.parse(digits.substring(0, 2));
    final minutes = int.parse(digits.substring(2));
    utc = utc.subtract(Duration(minutes: sign * (hours * 60 + minutes)));
  }
  if (isEndTime) {
    if (!videoSeconds.isFinite || videoSeconds <= 0) {
      return CaptureError('影片長度不能用（$videoSeconds 秒），算不出開始拍的時間');
    }
    utc = utc.subtract(
      Duration(
        microseconds: (videoSeconds * Duration.microsecondsPerSecond).round(),
      ),
    );
  }
  if (utc.year < firstValidYear) {
    return CaptureNone(
      '拍攝時間早於 $firstValidYear 年（${utc.year} 年），當成沒有記：「$creationTime」',
    );
  }
  return CaptureAt(utc.add(zone(utc)));
}

/// 照片的時間。[dateTime] 是 EXIF 的 `2026:12:12 18:56:20`，[offset] 是
/// EXIF 的時區（`+08:00`、`Z`），沒有就照原樣顯示。
CaptureInfo photoCaptureInfo({
  required String? dateTime,
  String? offset,
  ZoneOffset zone = phoneZoneOffset,
}) {
  final raw = dateTime?.trim() ?? '';
  if (raw.isEmpty) return const CaptureNone('照片沒有記拍攝時間');
  final m = _exifPattern.firstMatch(raw);
  if (m == null) return CaptureNone('照片拍攝時間的格式看不懂：「$dateTime」');
  final fields = [for (var i = 1; i <= 6; i++) int.parse(m.group(i)!)];
  final wall = _checked(fields);
  if (wall == null) return CaptureNone('照片拍攝時間不是真的日期：「$dateTime」');
  if (wall.year < firstValidYear) {
    return CaptureNone(
      '照片拍攝時間早於 $firstValidYear 年（${wall.year} 年），當成沒有記：「$dateTime」',
    );
  }
  final zoneText = offset?.trim() ?? '';
  if (zoneText.isEmpty) return CaptureAt(wall);
  final o = _offsetPattern.firstMatch(zoneText);
  if (o == null) return CaptureNone('照片的時區格式看不懂：「$offset」');
  var minutes = 0;
  if (o.group(1) != 'Z') {
    minutes =
        (o.group(2) == '-' ? -1 : 1) *
        (int.parse(o.group(3)!) * 60 + int.parse(o.group(4)!));
  }
  final utc = wall.subtract(Duration(minutes: minutes));
  return CaptureAt(utc.add(zone(utc)));
}

/// 年月日時分秒組成真的日期；像 2 月 30 日、25 點這種會被 [DateTime] 自動進位，
/// 組回來跟原本不一樣就不算。
DateTime? _checked(List<int> f) {
  final t = DateTime.utc(f[0], f[1], f[2], f[3], f[4], f[5]);
  final same =
      t.year == f[0] &&
      t.month == f[1] &&
      t.day == f[2] &&
      t.hour == f[3] &&
      t.minute == f[4] &&
      t.second == f[5];
  return same ? t : null;
}
