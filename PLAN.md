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

### 進度暫存（2026-11-26 停在這裡，下次從這裡接）
- 正在做：實驗 A 的「拖動預覽」，試 ExoPlayer 的 scrubbing mode（第三版 `spike/lib/main.dart`）。
- 程式已改好，`flutter analyze` 無錯誤，release APK 已打包成功（131.8MB）；**還沒裝到手機、還沒測**。安裝時手機斷線（Windows 的 `usbipd list` 也看不到手機，可能是線鬆了或 USB 模式跳回僅充電）。
- 下次開始的步驟：
  1. 手機重插 USB（選「檔案傳輸」、允許 USB 偵錯）→ PowerShell 跑 `usbipd attach --wsl --busid <編號>`（編號用 `usbipd list` 查，之前是 5-1）
  2. 在 `spike/` 跑 `flutter install --release`（或重跑 `flutter build apk --release` 再裝）
  3. 用兩支測試影片測：拖動時畫面會不會跟著手指換、順不順、**拖到最尾端會不會卡住**、放手後播放和聲音有沒有恢復
  4. 結果寫進下面的「spike 結果」，再決定實驗 A 算達成／部分達成
- 這版的做法：
  - 把官方 `video_player_android` 2.13.0 複製到 `spike/packages/video_player_android/`（刪掉用不到的 example、test、pigeons），只在 `VideoPlayerPlugin.kt` 加一個 `cutlog/scrubbing` 頻道（標 `[cutlog spike 加的]`），用 `spike/pubspec.yaml` 的 `dependency_overrides` 換掉官方版。
  - Dart 端：開始拖動 → 暫停、開 scrubbing mode；拖動中每次移動都 `seekTo`；放手 → 最後一次 `seekTo`、關 scrubbing mode、原本在播就繼續播；畫面關掉時也關 scrubbing mode。
  - 縮圖做法已從程式拿掉（結果記在下面）。
- 還沒做、待同意：把這次踩的坑記到 `ai-incidents.md`（usbipd 斷線、INSTALL_FAILED_USER_RESTRICTED、seekTo 耗時量錯東西、`flutter run` 放背景會卡住要改用 build + install）；處理專案根目錄的範本資料夾 `cutlog/cutlog/`。

## 已完成
（做完一項就從「下一步」搬到這裡，並標上日期）
- [x] 安裝 Flutter 和 Android 工具，`flutter doctor` 全部通過（裝在 WSL，用 usbipd 連手機）（2026-11-26）
- [x] 建立 git repo，放入文件，做第一個 commit（2026-11-26）
- [x] 準備兩支測試影片（2026-11-26，都在手機相簿 DCIM/Camera）：
  - 橫拍：`VID_20261124_111521.mp4`（1920×1080、60fps、14.4 秒、無旋轉標記）
  - 直拍：`VID_20261126_064721.mp4`（1920×1080、30fps、10.2 秒、旋轉 -90 度）

## 下一步
- [ ] 實驗 A：匯入影片並預覽
- [ ] 實驗 A2：兩段影片的轉場預覽
- [ ] 實驗 B：FFmpeg 匯出
- [ ] 回答 specs/00-spike.md 最後的三個問題，結果寫在下面的「spike 結果」

## 決定與卡住的地方
- 原本的 FFmpeg 套件 `ffmpeg_kit_flutter` 已停止維護。研究建議實驗 B 先用 `ffmpeg_kit_flutter_new_min_gpl`（有 x264、app 會變 GPL 授權，非商業可接受），使用前查 pub.dev 現況。見 docs/spike-prep-research.md 第 2 節。（2026-11-25）
- 預覽用官方 `video_player`（底層 ExoPlayer），剪輯與匯出用 FFmpeg。（2026-11-25 使用者確認）
- 拖動預覽若不夠順，下一步考慮 Android Media3 的 scrubbing mode（可能需要 platform channel）。見 docs/spike-prep-research.md 第 3 節。
- 風險：FFmpeg 社群分支是個人維護，未來可能停更。（2026-11-25）
- 環境改裝在 WSL（不照研究筆記建議的 Windows），手機用 usbipd 連線。拔線、重開機後要在 Windows PowerShell 重跑 `usbipd attach --wsl --busid <編號>`（編號先用 `usbipd list` 查）。（2026-11-26）

## spike 結果
（實驗做完再填）

### 實驗 A（進行中，2026-11-26 的中間結果；都是實體手機 POCO F7 Pro、Android 16）
- 選影片、播放、聲音：都正常。直拍影片顯示是直的（video_player 回報 1080×1920）。
- 第一版：拖動時直接 `seekTo`，手指停下來畫面才換。原因：每次新的跳轉都打斷上一次還沒解完的（官方 `video_player` 沒開 scrubbing mode）。
- 第二版：拖動時改顯示 FFmpeg 事先抽的縮圖（每秒 5 張、高 240px）→ 拖動順，但 14 秒影片要等約 3 秒才抽完，而且縮圖糊。
  - 慢的原因：FFmpeg 用 CPU 把每一格都解碼（電腦上量到約 80% 時間在解碼），沒用手機的硬體解碼器（`h264_mediacodec`，打包的 FFmpeg 裡有）。
  - 糊的原因（推測）：240px 被放大約 5 倍；改 480px 在電腦上幾乎不增加時間。
- 第二版改良（`-skip_frame nokey` 只解關鍵格）：0.38 秒，但測試影片每 1 秒才一個關鍵格，所以一秒只有一張不同的圖，很卡、很糊。
- 加了 FFmpeg 後 APK 從 17.9MB 變 101.5MB（release）。
- 已知限制（scrubbing 版）：`VideoPlayerController.playerId` 官方標成只給測試用，spike 用 ignore 註解先用；Media3 1.9.2 有「拖到最尾端可能卡住」的已知 bug（1.11.0 修正）；scrubbing mode 是 `@UnstableApi`。
- 備案（還沒試）：FFmpeg 加 `-c:v h264_mediacodec` 硬體解碼抽縮圖；先關鍵格、背景再抽完整的兩段式縮圖。
