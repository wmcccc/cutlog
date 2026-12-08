/// 最多試到第幾號；正常不會超過個位數。
const _maxNumber = 1000;

/// 匯出的檔名：`cutlog_年月日_時分秒.mp4`（手機的本地時間）。
///
/// [isTaken] 說這個名字被用掉時，依序試 `_2`、`_3`…；
/// 試到 [_maxNumber] 還沒有空的就丟 [StateError]。
String exportFileName(
  DateTime time, {
  required bool Function(String name) isTaken,
}) {
  final local = time.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  final stem =
      'cutlog_${local.year.toString().padLeft(4, '0')}'
      '${two(local.month)}${two(local.day)}_'
      '${two(local.hour)}${two(local.minute)}${two(local.second)}';

  for (var i = 1; i <= _maxNumber; i++) {
    final name = i == 1 ? '$stem.mp4' : '${stem}_$i.mp4';
    if (!isTaken(name)) return name;
  }
  throw StateError('找不到沒用過的檔名：$stem 到 ${stem}_$_maxNumber 都被用掉了');
}
