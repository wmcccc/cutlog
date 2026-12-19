/// ffprobe 把結果（JSON）印在執行紀錄裡的哪一級：套件的 `Level.avLogStderr`（-16）。
/// 說明、警告都是別的等級（INFO 32、WARNING 24…），所以只挑這一級就不會混進雜訊，
/// 也不必用 `-o` 寫檔：套件的 ffprobe 漏了把 `-o` 的檔名歸零，同一條執行緒第二次
/// 用到會失敗（`was already specified`，見 `docs/device-testing.md`）。
const ffprobeOutputLevel = -16;

/// 從一次 ffprobe 的執行紀錄挑出結果文字；沒有結果那一級的紀錄就回傳空字串。
String ffprobeOutputFromLogs(Iterable<({int level, String message})> logs) => [
  for (final log in logs)
    if (log.level == ffprobeOutputLevel) log.message,
].join();
