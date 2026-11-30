# PLAN.md

只放進度。實驗計畫看 `specs/NN-*.md`，結果與操作細節看 `docs/spike-results.md`。

## 開發順序
見 `specs/roadmap.md`（00 spike → 01 骨架 → 02 專案與畫面框架 → 03～09 功能 → 10 UI 美化）。

## 每一步結束時的判斷
- 達成：驗收條件全部打勾 → 做「整理」，再進下一步
- 部分達成：再試一輪，或寫進 specs 的「已知限制」先往下走
- 做不到：停止寫程式，回聊天討論，決定寫進「決定」

整理（每完成一步做一次）：AI 列出重複程式碼、沒用到的套件和檔案，使用者同意後才刪；回顧 `ai-incidents.md`，重複的坑升級成 CLAUDE.md 規則。

## 現在在做
第 0 步 spike（`specs/00-spike.md`）。
- 第 0 步的實驗都完成，三個問題已回答（見 specs/00-spike.md）；下一步：「整理」，處理下面三件等使用者決定的事。
- 待使用者決定：
  - A 做完後的整理：`spike/packages/video_player_android/` 和 `pubspec.yaml` 的 `dependency_overrides` 已不用，可刪。
  - commit 12b1d81 誤收了 `spike/packages/video_player_android/android/.gradle/` 快取檔。
  - 專案根目錄的範本資料夾 `cutlog/cutlog/` 要不要刪。

## 已完成
- [x] 安裝 Flutter、Android 工具（WSL）（2026-11-26）
- [x] git repo 與文件（2026-11-26）
- [x] 準備測試影片（2026-11-26；清單見 `docs/spike-results.md`）
- [x] 實驗 A：匯入與拖動預覽 — 達成，採用兩段式縮圖（2026-11-30）
- [x] 實驗 A2：轉場預覽 — 達成，採用方法 5（FFmpeg 轉場小檔）（2026-11-30）
- [x] 實驗 B：FFmpeg 匯出 — 達成，採用硬體編碼 h264_mediacodec，x264 當備案（2026-11-30）
- [x] 回答 spike 三個問題：技術不用改（2026-11-30）
- [x] 裝機改用 Windows 版 adb（`-P 5038`），可自動安裝與讀日誌（2026-11-30）

## 待做
- [ ] 第 0 步的「整理」
- [ ] 第 1 步骨架：先寫 `specs/01-skeleton.md`

## 決定
- 預覽用 `video_player`（ExoPlayer），剪輯匯出用 FFmpeg（2026-11-25）
- FFmpeg 套件用 `ffmpeg_kit_flutter_new_min_gpl`（原套件停止維護；個人維護，可能停更）（2026-11-25）
- 開發環境在 WSL；手機接 Windows，用 Windows 版 adb（2026-11-30）
- 拖動預覽用 FFmpeg 兩段式縮圖，不用 scrubbing mode；縮圖用 CPU 解碼（這支手機硬體解碼較慢）（2026-11-30）
- 實驗先把所有方法列進 specs，再照順序全部跑完比較（2026-11-30）
- 轉場預覽用 FFmpeg 事先做轉場小檔，播放時「A → 小檔 → B」接著播（2026-11-30）
- 匯出用 FFmpeg `h264_mediacodec` 硬體編碼，x264 crf18 當備案；不用直接複製、混合剪、HEVC（2026-11-30）
