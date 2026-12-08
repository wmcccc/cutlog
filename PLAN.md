# PLAN.md

只放進度。

## 現在
第 1 步骨架（`specs/01-skeleton.md`）：9 條驗收全部通過（2026-12-09），剩**整理**。

整理進度（2026-12-09）：
- 已刪（使用者同意）：R4 方法 2、R2 方法 1、R3 方法 2、R3 方法 3（含原生 `ContentVideos.kt`）、`device_test/stores.dart`。打包參數 `APP_DIR`、`THUMB_STORE`、`VIDEO_KEEP`、`STORE_ONLY`、`THUMBS_2B` 都沒了。電腦 693 個測試通過；正式版裝機後，重開、拖動、播放（有出聲）正常，剪點還在
- 已刪（使用者同意）：`device_test` 的 `SPEED_ONLY`、`SPACE_ONLY`、`PAUSE_ONLY`（量完或量不成；留 `GALLERY_ONLY`、`P6_ONLY` 當存相簿的手機檢查）
- 讀相簿權限 `READ_MEDIA_VIDEO`：查了官方文件，正式 app 不需要、手機自動測試需要；先留著，記在 `docs/tech-decisions.md` 已知限制，app 做完前再檢查（使用者決定，不上架 Google Play）
- 已刪（使用者同意）：整個 `spike/`（結果已在 `docs/archive/`，要找舊程式看 git 紀錄）
- 已升級（使用者同意）：`CLAUDE.md` 加 3 條（改檔用 Edit 工具、假資料照手機實測、驗證看實際結果）、`workflow.md` 加「刪檔用 `rm`」；手機相關的坑和原本在這裡的手機規則搬到 `docs/device-testing.md`「注意事項」
- 已清（使用者同意）：手機 `Movies/cutlog/` 的 12 支測試匯出（含 1 支在垃圾桶）、`com.example.spike` 和 2 個安裝檔、cutlog 的 app 資料；清完開 app 是空白畫面、沒有殘留影片提示
- 整理全部做完

接下來：使用者 commit，把 `feat/01-skeleton` merge 到 `master`

## 手機
規則、指令、注意事項見 `docs/device-testing.md`。
- 手機現況（2026-12-09 清理後）：裝的是目前程式的正式版（預設參數），app 資料已清空（沒有剪點、沒有影片）；`Movies/cutlog/` 是空的；舊實驗 app `com.example.spike` 和它的安裝檔已刪；讀相簿權限被清資料一起收回，跑手機自動測試前要再 `pm grant`；檔案管理的「安裝未知應用程式」可能開著

## 待做
- [ ] 背景匯出／背景存相簿（要前景服務 + 通知）：新需求，排進 roadmap 前要先討論；目前要開著 app
- [ ] 要決定：硬體編碼的位元率和畫質低於原片，關係到「畫質不能變差」；之後看得出差別就改用 x264 crf18（但 60fps 橫拍 x264 慢約 6 倍）。數字見 `docs/tech-decisions.md` 的「已知限制」
- [ ] 要決定：輸出檔的拍攝時間、機型等中繼資料全部沒跟著（只剩 encoder）
- [ ] 要決定：匯出時原片的 GPS 位置要不要清掉（之前記的是會跟著複製到輸出檔；測試用的原片沒有 GPS，沒驗到）
- [ ] 想讓使用者選輸出格式：要先改 `specs/product.md`、`specs/roadmap.md`，每種格式要各自實驗畫質

## 已完成
- [x] 第 1 步小項 7（UI）與驗收：匯入、播放與拖動、剪點、匯出與存相簿；R2、R3、R4 定案（結果見 spec）。手機 release 通過：直拍、橫拍、145 秒長片、取消、切到桌面再回來、匯出中強制關掉、x264 備案（自動測試 39 通過、0 失敗）。電腦 744 個測試通過（2026-12-09）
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
