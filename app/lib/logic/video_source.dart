/// 影片位置有兩種寫法：app 裡的檔案路徑（`/` 開頭），
/// 或匯入時記下的相簿位置（Android 的 content URI）。
library;

/// 是相簿位置，不是檔案路徑。
bool isContentUri(String source) => source.startsWith('content://');
