/// 影片位置有兩種寫法：一般檔案路徑（`/` 開頭），
/// 或相簿給的位置（content URI，實驗 R3 方法 3）。
library;

const _scheme = 'content://';

bool isContentUri(String source) =>
    source.length > _scheme.length &&
    source.startsWith(_scheme) &&
    !source.contains('\u0000');
