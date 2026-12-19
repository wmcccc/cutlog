# PLAN.md

只放進度。

## 現在
- 第 4 步文字（分支 `feat/04-text`，2026-12-19）：小項 0～8 全部做完，spec 已搬到 `docs/archive/04-text.md`，驗收條件逐條打勾；小項 6、7、8 待 commit。下一步：第 5 步 `05-music`（開新分支前先 commit 這一步）。手機現在裝的是正式版，`stayon` 已關。
  - 小項 8 收尾結果：預覽對匯出外框差 ≤ 0.3%、PSNR 54 dB、樣式面板和重開 app 都驗過（`docs/verified.md`），測試程式 `app/device_test/preview_compare.dart`（實驗程式，不 commit 與否由使用者決定）。
  - 這一步各小項的計畫、驗收和結果都在 `docs/archive/04-text.md`。

## 卡住或等我的事
- 小項 8 的手機測試程式曾誤呼叫 `startup()`（2026-12-19），可能放掉了使用者真實時間軸的相簿讀取權限：時間軸第 1 段（photopicker 5004）現在播不了，要請使用者重新匯入；已改成只讀 `load()`，坑寫在 `docs/device-testing.md`。
- ffprobe 偶發失敗（參數後面帶亂碼，`probe/N.out ... was already specified`）：正式 app 匯出前探測走同一條路，原因未查出，要不要另開一項由使用者決定。
- 使用者時間軸第 10 段（相簿匯入、原檔已不在）：匯出一定被拒，要不要刪掉由使用者決定。
- 匯入一支片段時曾多出第二份同一支（2026-12-12 手機上看到一次，原因不明、未重現）；再看到請告訴 AI。
- `specs/roadmap.md`「待處理」裡「要決定」的項目。
