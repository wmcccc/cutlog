# PLAN.md

只放進度。

第 1 步骨架（`specs/01-skeleton.md`），小項 6：存相簿（R1）進行中。方法 1（`gal`）、2（原生 MediaStore）、3（FFmpeg 直接寫 `Movies/`）的手機實測做完（結果見 spec 的 R1）。

接下來照順序（每步先問使用者）：
1. 重做方法 2 的強制關掉測試（關掉後等 5 分鐘，查含 pending 的資料庫、使用者看相簿）：之前只查當下，無法跟方法 3 公平比較
2. 三種比較、決定留哪個，移除沒用的程式或套件
3. 要問使用者：`Exporter._checkFileName` 還允許點開頭檔名（匯出得了但存不進相簿），要不要擋
4. 清手機測試檔（見下方「手機現況」）
5. 要問使用者：要不要把兩個坑記進 `ai-incidents.md`（解除安裝後 `adb install` 被 MIUI 自動取消 → 改 `adb push` 後手動安裝；半成品要等幾分鐘再查才能下結論）

- 手機查檔案只查測試資料夾（例：`relative_path LIKE 'Movies/cutlog-m3/%'`），不要用會比對到個人檔案的條件

- 分支：`feat/01-skeleton`（整步做完才 merge 到 `master`）
- 手機相簿測試打包參數：`--dart-define=GALLERY_ONLY=true`／`P6_ONLY=true`／`SPEED_ONLY=true`／`SPACE_ONLY=true`；方法 2 再加 `--dart-define=GALLERY_METHOD=mediastore`
- 方法 3 打包再加 `--dart-define=METHOD3_ONLY=true --dart-define=M3_PHASE=kill|foreign|manual|main|reinstall`
- 手機現況（2026-12-07）：裝的是方法 3 `reinstall` 測試版（打開會重跑，不要點開）；測試檔：`Movies/cutlog-m3/cutlog/` 24 個、`Movies/cutlog-m3-speed/` 3 支、`Download/cutlog-m3-reinstall.apk`；之前的 `Movies/cutlog/`、`Pictures/cutlog/` 各 14 支（之後沒再查）；檔案管理的「安裝未知應用程式」可能開著
- 打包卡在 Gradle lock：多半是 VSCode 的 Gradle／Java 擴充佔住，查出 PID、問過使用者再結束
- 正式的匯出資料夾（`gallery_saver` 的 `exportDirectory`）還沒決定
- 手機測試打包：`cd app && flutter build apk --release --target device_test/main.dart --target-platform android-arm64 --split-per-abi`，包名 `com.cutlog.app`；POCO 裝機要手機解鎖亮著、「USB 安裝」開著，視窗跳出要馬上按安裝
- `Directory.systemTemp` 在這支手機是 `/data/user/0/com.cutlog.app/code_cache`（不是 cache，系統可能清掉），小項 6／7 決定正式輸出位置時要注意

## 待做
- [ ] 背景匯出／背景存相簿（要前景服務 + 通知）：新需求，排進 roadmap 前要先討論；目前要開著 app
- [ ] 要決定：硬體編碼輸出的位元率只有原片的 72～95%（我們要求跟原片一樣，編碼器沒做到），SSIM 也比 x264 低一點（橫拍 0.977 對 0.987）；關係到「畫質不能變差」，之後看得出差別就改用 x264 crf18（但 60fps 橫拍 x264 慢約 6 倍）
- [ ] 要決定：輸出檔的拍攝時間、機型等中繼資料全部沒跟著（只剩 encoder）；GPS 這幾支原片本來就沒有，沒驗到
- [ ] 第 1 步骨架：小項 6～7
  - 小項 7 要補：app 啟動時 `AppDatabase()`（正式資料庫檔 `cutlog`）只能在手機上驗證；載入影片後要用 `validateClip` 檢查讀出的剪點（資料層不檢查，決定見下方已完成）
  - 小項 6（存相簿）：輸出到公開 Movies 資料夾時，相簿可能看到還沒寫完的暫存檔，要確認
  - 小項 7（UI）：若採用方法 2，app 啟動時呼叫 `removeLeftovers()`；匯出中按鈕要停用（避免連點）；抽縮圖（從小項 5 移過來）；app 啟動時呼叫「清殘留暫存檔」；改用 x264 時畫面要顯示硬體失敗原因
  - 匯出時原片的 GPS 位置會跟著複製到輸出檔，之後決定要不要清掉
  - 還沒排進哪一項：輸出檔名產生函式（`cutlog_年月日_時分秒`，時間當參數傳入，測試不用等真實時間）；之後想讓使用者選輸出格式（要先改 `specs/product.md`、`specs/roadmap.md`，每種格式要各自實驗畫質）

## 已完成
- [x] 第 1 步小項 5：媒體引擎層（FFmpeg 匯出 + ffprobe 驗證）。新增套件 `ffmpeg_kit_flutter_new_min_gpl`；`lib/media/`（`media_runner`、`video_info`、`exporter`、`ffmpeg_kit_runner`）；`export_command` 加編碼器參數。流程：寫暫存檔 → ffprobe 驗證 → 改名成正式檔、不覆蓋；硬體失敗自動改 x264 並保留硬體錯誤；取消不重跑。長度誤差允許 2 格（手機影片實際幀率如 60.024，會多收 1 格）。電腦 225 個測試通過；手機（POCO F7 Pro）測 7 種剪法 × 硬體／x264，另含取消、連續匯出 10 次、強制關掉後清暫存檔：通過 39、失敗 0（2026-12-07）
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
- [x] 第 1 步小項 2：邏輯層（格數換算、剪點檢查、時間軸 JSON），49 個測試全部通過（2026-12-04）
- [x] 小項 2 補強：假設使用者會手動改存檔，補齊例外（秒數太大、負的影片長度、空白路徑、重複／不認識的欄位等），71 個測試全部通過（2026-12-07）
- [x] 第 1 步小項 3：邏輯層，從片段組出 FFmpeg 匯出指令（只產生參數）。加 `-n` 不覆蓋；路徑須為絕對路徑、輸出須 `.mp4`；29 個新測試，全部共 100 個通過（2026-12-07）
- [x] 第 1 步小項 4：資料層，drift 存讀時間軸（一列存一份 JSON，交易寫入）。新增套件 `drift`、`drift_flutter`、`drift_dev`、`build_runner`；10 個新測試，全部共 110 個通過。決定：資料層只檢查格式，剪點合不合理由 UI 層用 `validateClip` 檢查（2026-12-07）
