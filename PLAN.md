# PLAN.md

只放進度。

## 現在在做
第 1 步骨架（`specs/01-skeleton.md`），小項 2：邏輯層（時間軸片段、剪點檢查、JSON 轉換）。

- 分支：`feat/01-skeleton`（整步做完才 merge 到 `master`）
- 進度：`frame_time.dart` 完成（測試第 1～10、37～41 項綠燈）；全部測試 17 通過、32 失敗（`clip.dart`、`timeline_json.dart` 還是空外殼）
- 下一步：寫 `clip.dart` 的 `validateClip`（先問使用者）；測試若有錯，先講再改

## 待做
- [ ] 第 1 步骨架：小項 2～7

## 已完成
- [x] 安裝 Flutter、Android 工具（WSL）（2026-11-26）
- [x] git repo 與文件（2026-11-26）
- [x] 準備測試影片（2026-11-26；清單見 `docs/device-testing.md`）
- [x] 實驗 A：匯入與拖動預覽 — 達成，採用兩段式縮圖（2026-11-30）
- [x] 實驗 A2：轉場預覽 — 達成，採用方法 5（FFmpeg 轉場小檔）（2026-11-30）
- [x] 實驗 B：FFmpeg 匯出 — 達成，採用硬體編碼 h264_mediacodec，x264 當備案（2026-11-30）
- [x] 回答 spike 三個問題：技術不用改（2026-11-30）
- [x] 第 0 步整理：刪掉沒用的改造版播放器（`spike/packages/`）和範本資料夾 `cutlog/cutlog/`（2026-11-30）
- [x] 裝機改用 Windows 版 adb（`-P 5038`），可自動安裝與讀日誌（2026-11-30）
- [x] 寫好 `specs/01-skeleton.md`：TDD、由內往外 7 個小項（2026-12-04）
- [x] 整理 .md 檔分工，新增 `workflow.md`（2026-12-04）
- [x] 第 1 步小項 1：建立 `app/` 空專案和四層資料夾（2026-12-04）
