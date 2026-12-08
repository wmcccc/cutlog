# PLAN.md

只放進度。

第 1 步骨架（`specs/01-skeleton.md`）：小項 1～6、7-1 完成；7-2～7-5 電腦部分完成。7-6 手機驗收進行中（正式版與 x264 備案已通過，剩 R2／R3）。

7-5 已做（2026-12-08，電腦 743 個測試通過、release 打包成功）：`lib/logic/export_name.dart`、`lib/ui/export_controller.dart`、`export_view.dart`、開 app 檢查、匯出時暫停預覽和第二段縮圖。
- 7-6 手機要特別看：匯出中取消；匯出時按播放會怎樣（播放鍵沒停用，只暫停一次）；縮圖暫停有沒有讓匯出變快；暫停後第二段縮圖有沒有重做完
- 已知：「存好了但刪不掉 app 那份」下次開 app 會又列成還沒存，再存會有兩份
- `device_test` 加了 `--dart-define=FORCE_X264=true`（正式畫面、硬體一定失敗）

7-6 已通過（2026-12-08，手機 release；電腦 743 個測試通過）：
- 匯入、播放、拖動（直拍、橫拍）；剪點、只播範圍、擋掉開頭≥結尾、強制關掉後讀回
- 硬體匯出：直拍、橫拍 30／60fps、145 秒長片（約 20 秒）；取消、切到桌面 5 秒再回來、匯出中強制關掉（相簿沒有半成品，重開可再匯出）；匯出中剪點和選片按鈕按不下去
- x264 備案：橫拍從畫面匯出（顯示完整硬體錯誤）；自動測試 39 通過、0 失敗（含直拍 1080×1920）
- 定案寫文件時要記：長片剛開始約 10 秒拖動是一格一格跳（第二段縮圖還沒做完，使用者看過）；匯出中按播放沒反應
- 定案寫文件時要記：硬體位元率實測低到來源的 63～68%（長片、直拍；只算畫面）；拿匯出檔再匯出掉到 43%、SSIM 0.987→0.980；直拍 5 秒自動測試 x264 SSIM 0.987 反而低於硬體 0.996（跟下面「要決定」的畫質項一起看）
- 匯出時暫停第二段縮圖：量過，保留（數字見 `docs/tech-decisions.md`）；暫停後縮圖有重做完（每次 727 張）。量法：`device_test` 加 `--dart-define=PAUSE_ONLY=true`
- R2／R3／R4 實驗（2026-12-08）：`device_test` 加 `--dart-define=STORE_ONLY=true`（`device_test/stores.dart`，分 3 階段，每次啟動跑一段）。R4 定方法 1（見 spec）。
  - R2 量到：145 秒片第一次做縮圖兩種都約 13.5 秒、31.4 MB；重開 app 方法 2 用 0.04 秒直接拿到，方法 1 要重做（14.6 秒）
  - R3 量到（影片是自己複製模擬，不是真的選片器）：方法 1 搬檔不到 1 毫秒、暫存區沒殘留；重開後兩種都還在
  - 沒量成：「清快取後」那段。`adb shell pm clear --cache-only` 卡超過 10 分鐘、沒清，原因沒查出
  - R2 方法 2b 量完（2026-12-08，數字見 spec）：缺檔會重做；但 app 開著時系統清快取一樣刪光（方法 1 也放暫存區）。等使用者選 1／2／2b，AI 建議 2
  - 可補量「清快取後」（不用再清）：`devtest_r` 停在第 3 階段、快取已清過，裝 `STORE_ONLY=true`（不加 `THUMBS_2B`）開一次即可
  - R3 方法 3 沒量（要點選片器），等使用者有空在手機上選幾次片再量、再決定；方法 1 真正的代價是選片器先複製整支影片（多佔空間、時間沒量到）
  - 手機已裝回正式版（2026-12-08，預設參數，裝完沒打開檢查）
- 還沒做：(1) R2／R3 使用者選 (2) 對 specs/01 的 9 條驗收、更新文件、移除沒採用的實驗程式（要同意）

7-4 已做（2026-12-08，電腦 616 個測試通過、release 打包成功）：`lib/logic/trim.dart`、`lib/ui/trim_controller.dart`、`lib/media/video_keeper.dart`（R3 方法 1、2）、`lib/media/app_directory.dart`（R4 兩種）、只播剪點範圍、開 app 讀回。
- R3 方法 3 已做（電腦 660 個測試通過、`VIDEO_KEEP=uri` 的 release 打包成功）：原生 `ContentVideos.kt`、`lib/media/content_videos.dart`、`content_uri_runner.dart`（FFmpeg 執行前把 content URI 換成 `saf:` 代號）；影片確定能用才保留權限
- 打包參數：`--dart-define=VIDEO_KEEP=move`（預設）／`cache`／`uri`；`--dart-define=APP_DIR=path_provider`（預設）／`channel`
- 7-6 手機要特別看：播放中按「設為開頭／結尾」差多少（播放位置每 0.1 秒才更新）；剪點結尾就是影片結尾時，播完有沒有停在開頭（播放器自己的「播完」處理可能蓋掉我們的跳轉）
- 7-6 方法 3 要特別看（電腦測不到原生部分）：選片、取消、播放、縮圖、匯出讀不讀得到；強制關掉、重開機後還在不在；原片刪掉／修剪後的錯誤訊息；換影片後舊權限有沒有放掉；雲端影片會不會很久

**小項 7 的工作方式（使用者 2026-12-08 指定）**：使用者已同意完整計劃 `/home/ninaw/.claude/plans/stateful-wibbling-panda-of-f18f64d3-9011-48a7-8876-db8bf7d339ea.md`（7-2～7-6 全部案例、R2／R3／R4 實驗、5 個決定照計劃的建議）。照計劃連續做電腦部分（7-3 → 7-4 → 7-5），不用每小步停；要裝機、要選實驗方法、要加套件、同一錯誤修兩次沒好時才停。寫每塊測試前先把案例想到沒漏。

接下來：
1. 7-6 上面「還沒做」兩項；能自動做的 AI 自己做（使用者覺得手動測很累）。遙控手機只在 cutlog 在前景時截圖／點按，不碰相簿選片器

- 手機查檔案只查測試資料夾（例：`relative_path LIKE 'Movies/cutlog-m3/%'`），不要用會比對到個人檔案的條件

- 分支：`feat/01-skeleton`（整步做完才 merge 到 `master`）
- 縮圖位置實驗 R2 打包參數：`--dart-define=THUMB_STORE=temp`（預設，方法 1）／`cached`（方法 2）。方法 2 重選同一支影片不會命中快取（`image_picker` 每次給新路徑），「重開秒開」要等 7-4 存了路徑才量得到
- 手機相簿測試打包參數：`--dart-define=GALLERY_ONLY=true`／`P6_ONLY=true`／`SPEED_ONLY=true`／`SPACE_ONLY=true`
- 手機現況（2026-12-08）：裝的是目前程式的正式版（預設參數）；`Movies/cutlog/` 有今天的測試匯出（清掉前要問使用者）；長片的剪點結尾被改成 10.117 秒；檔案管理的「安裝未知應用程式」可能開著
- 打包卡在 Gradle lock：多半是 VSCode 的 Gradle／Java 擴充佔住，查出 PID、問過使用者再結束
- 手機測試打包：`cd app && flutter build apk --release --target device_test/main.dart --target-platform android-arm64 --split-per-abi`，包名 `com.cutlog.app`；POCO 裝機要手機解鎖亮著、「USB 安裝」開著，視窗跳出要馬上按安裝

## 待做
- [ ] 背景匯出／背景存相簿（要前景服務 + 通知）：新需求，排進 roadmap 前要先討論；目前要開著 app
- [ ] 要決定：硬體編碼輸出的位元率只有原片的 72～95%（我們要求跟原片一樣，編碼器沒做到），SSIM 也比 x264 低一點（橫拍 0.977 對 0.987）；關係到「畫質不能變差」，之後看得出差別就改用 x264 crf18（但 60fps 橫拍 x264 慢約 6 倍）
- [ ] 要決定：輸出檔的拍攝時間、機型等中繼資料全部沒跟著（只剩 encoder）；GPS 這幾支原片本來就沒有，沒驗到
- [ ] 第 1 步骨架：小項 7（7-1 完成；7-2 電腦部分完成：`lib/media/preview_player.dart`、`lib/ui/preview_controller.dart`、`lib/ui/preview_view.dart`，電腦 370 個測試通過，手機還沒看）
  - R3 背景：`image_picker` 給的是 cache 裡的複本（例：`/data/user/0/com.cutlog.app/cache/<亂碼>/5092.mp4`，原檔名也沒了）
  - 小項 7 要補：app 啟動時 `AppDatabase()`（正式資料庫檔 `cutlog`）只能在手機上驗證；載入影片後要用 `validateClip` 檢查讀出的剪點（資料層不檢查，決定見下方已完成）
  - 小項 7（UI）：要決定正式的匯出資料夾（`gallery_saver` 的 `exportDirectory`；`Directory.systemTemp` 在這支手機是 `/data/user/0/com.cutlog.app/code_cache`，系統可能清掉，不能用）；app 啟動時呼叫 `removeLeftovers()`（清存相簿的半成品）；匯出中按鈕要停用（避免連點）；抽縮圖（從小項 5 移過來）；app 啟動時呼叫「清殘留暫存檔」；改用 x264 時畫面要顯示硬體失敗原因
  - 匯出時原片的 GPS 位置會跟著複製到輸出檔，之後決定要不要清掉
  - 還沒排進哪一項：輸出檔名產生函式（`cutlog_年月日_時分秒`，時間當參數傳入，測試不用等真實時間）；之後想讓使用者選輸出格式（要先改 `specs/product.md`、`specs/roadmap.md`，每種格式要各自實驗畫質）

## 已完成
- [x] 第 1 步小項 7-1：匯入。新增套件 `image_picker`、`flutter_riverpod`；`lib/media/video_picker.dart`、`lib/ui/`（`import_controller`、`import_page`）。電腦 313 個測試通過；手機 release 版：直拍顯示 1080 × 1920／10.167 秒、橫拍 1920 × 1080／14.378 秒、取消後畫面不變。手機是 Android 16，開的是系統照片挑選工具（2026-12-08）
- [x] 第 1 步小項 6：存相簿（R1）。三種方法手機實測後採用方法 2：自己寫 Android 原生 MediaStore（`MediaStoreSaver.kt`、`MediaStoreGalleryWriter`），存到 `Movies/cutlog/`；強制關掉時半成品保持隱藏、下次開 app 清掉。移除套件 `gal`。匯出時就擋掉相簿存不進去的檔名（點開頭、副檔名不是小寫 `.mp4`）。電腦 275 個測試通過（2026-12-08）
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
