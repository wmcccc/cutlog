# PLAN.md

## 開發順序（2026-11-25 決定）
0. spike：匯入影片並預覽、FFmpeg 匯出（可丟掉的實驗）
1. 骨架：匯入影片 → 放上時間軸（存進 drift）→ 預覽 → 設剪點 → 匯出
2. 一次加一個功能，建議順序：功能一（相機）→ 功能二（照節拍錄）→ 剪輯操作 → 文字和時間戳 → 音樂 → 轉場
3. UI 美化

## 每一步結束時的判斷
- 達成：驗收條件全部打勾 → 做「整理」，再進下一步
- 部分達成：能用但不如預期 → 二選一：再試一輪，或寫進該功能 specs 檔的「已知限制」先往下走
- 做不到：停止寫程式，回聊天討論要不要換做法或技術，決定寫進下面的「決定與卡住的地方」

## 整理（每完成一步做一次）
- 請 AI 找出重複的程式碼、沒用到的套件和檔案，列給我看，我同意後才刪
- 回顧 ai-incidents.md，把重複出現的坑升級成 CLAUDE.md 的規則

## 現在在做
第 0 步：spike（內容見 specs/00-spike.md）

## 已完成
（做完一項就從「下一步」搬到這裡，並標上日期）

## 下一步
- [ ] 安裝 Flutter 和 Android Studio，`flutter doctor` 全部通過（研究建議全部裝在 Windows、不用 WSL，見 docs/spike-prep-research.md 第 1 節；開始前先跟我確認）
- [ ] 建立 git repo，放入 CLAUDE.md、PLAN.md、ai-incidents.md、specs/ 資料夾，做第一個 commit
- [ ] 準備兩支測試影片：一支橫拍、一支手機直拍
- [ ] 實驗 A：匯入影片並預覽
- [ ] 實驗 A2：兩段影片的轉場預覽
- [ ] 實驗 B：FFmpeg 匯出
- [ ] 回答 specs/00-spike.md 最後的三個問題，結果寫在下面的「spike 結果」

## 決定與卡住的地方
- 原本的 FFmpeg 套件 `ffmpeg_kit_flutter` 已停止維護。研究建議實驗 B 先用 `ffmpeg_kit_flutter_new_min_gpl`（有 x264、app 會變 GPL 授權，非商業可接受），使用前查 pub.dev 現況。見 docs/spike-prep-research.md 第 2 節。（2026-11-25）
- 預覽用官方 `video_player`（底層 ExoPlayer），剪輯與匯出用 FFmpeg。（2026-11-25 使用者確認）
- 拖動預覽若不夠順，下一步考慮 Android Media3 的 scrubbing mode（可能需要 platform channel）。見 docs/spike-prep-research.md 第 3 節。
- 風險：FFmpeg 社群分支是個人維護，未來可能停更。（2026-11-25）

## spike 結果
（實驗做完再填）
