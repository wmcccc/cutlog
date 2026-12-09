# PLAN.md

只放進度。

## 現在
第 2 步功能一：一般錄影（`specs/02-recording.md`），分支 `feat/02-recording`：spec 定稿（2026-12-09），產品規則已同步到 `specs/product.md`、`docs/product-decisions.md`、`specs/roadmap.md`。

roadmap 改順序：功能二（03）移到 08 後面（使用者決定，2026-12-09）。

進度（2026-12-09，目標：下午 code review 前做完小項 1、2，時間夠做小項 3 前半）：
- [x] 小項 1 邏輯層：`lib/logic/recording_state.dart`（錄影鈕狀態機，143 格完整表格測試）、`zoom.dart`（滑動距離 → 倍數）、`recorded_clip.dart`（少於 10 格丟掉）、`timeline.dart`（加一段、改一段）
- [x] 小項 2 資料層：`TimelineStore.append`、`replaceAt`（讀 + 改 + 寫在同一個交易，同時加 20 段一段不少；第 1 步的舊資料照樣讀）
- [x] 小項 3 前半：相機介面 `lib/media/camera_device.dart`、順序規則 `camera_session.dart`（錄影中被要求關相機 → 收完檔才關；出錯就關掉、下次重開）、假相機 `test/media/fake_camera_device.dart`
- [x] 小項 3 後半（電腦部分）：加 `camera` 0.12.2、真的相機 `lib/media/plugin_camera_device.dart`（用假的套件底層測）、手機實驗程式 `device_test/camera.dart`（R1、R7）
- 電腦 986 個測試全部通過，`flutter analyze` 沒有問題（2026-12-09）
- [x] 手機跑完 R1 方法 1～4（CameraX）、R7 方法 1：後鏡頭只有 30fps、前鏡頭檔案不是鏡像（數字見 spec）
- [x] 手機跑完 R1 方法 5（Camera2）：後鏡頭還是只有 30fps、前鏡頭檔案還是不是鏡像（數字見 spec）
- [x] 使用者定案錄影設定：CameraX、1080p、30fps；`camera_android` 已移除（程式裡的設定值接畫面時才寫）
- [x] 使用者定案鏡像（R7）：改產品規則，存下來的影片不鏡像、只有拍攝頁畫面鏡像；不用寫翻轉程式
- [x] 手機量完 R3 做法 1、3、4（前後鏡頭各 60 次，全部成功，數字見 spec）：做法 1 開頭少約 0.2～0.27 秒、按住 0.3 秒會被丟掉；做法 3 開頭少約 0.1～0.13 秒但檔案開頭有舊畫面和 0.2 秒時間空隙；做法 4 要剪點、固定偏 150 ms
- [x] 使用者定案 R3：做法 1（按下才開始錄）；上限：按下 → 第一格 ≤ 0.5 秒、放開 → 收好檔 ≤ 0.2 秒（已寫進 spec 驗收條件）
- [x] 使用者定案（product-decisions 第 35 題）：已搬進 `videos/`、沒存進時間軸的錄影（`rec_` 開頭）開 app 時自動加回時間軸；匯入的（`video_` 開頭）照舊只列出
- [x] 小項 4（電腦部分）：`VideoKeeper.keepRecording`（搬成 `rec_<微秒>.mp4`）、`orphanRecordings`（列出沒用到的 `rec_`）；`lib/media/recording_leftovers.dart`（刪快取區相機留下的 `REC*.mp4`）；`lib/logic/recover_recordings.dart`（哪些要加回、照錄影先後）。電腦 1015 個測試通過、`flutter analyze` 沒問題（2026-12-09）
- 小項 5 拆成 5a～5f（2026-12-09，使用者同意）：5a 錄影控制器 → 5b 拍攝頁畫面 → 5c 錄到一半相機自己出錯的通知 → 5d 中斷（背景、關螢幕）→ 5e 左右滑兩頁 + 開 app 清相機殘留 → 5f 權限（要問使用者）；之後手機實驗 R2、R4、R5、R6、R8
- [x] 5a 錄影控制器：`lib/ui/recording_controller.dart`（串起狀態機、相機、收檔、ffprobe 讀長度、60 秒計時、時間軸），35 個測試；電腦全部 1050 個測試通過、`flutter analyze` 沒問題（2026-12-09）。「錄影被中斷，已存下 N 秒」的提示文字已寫但還沒測（5d 補）
- [x] 5b 拍攝頁畫面 `lib/ui/camera_page.dart`（相機畫面、按住錄、滑出按鈕繼續錄、上下滑變焦、切換鏡頭、「0:12 / 1:00」、完整錯誤可選取、重試鈕）
- [x] 5c 相機錄到一半自己出錯：`CameraHandle.errors`／`CameraSession.errors`，出錯就關相機、通知畫面（錄到一半的檔案拿不到）
- [x] 5d 中斷：`RecordingController.interrupt()`／`resume()`，頁面用 lifecycle 呼叫；錄影中先收檔再關相機，存下並提示「錄影被中斷，已存下 N 秒」
- [x] 5e 左右滑兩頁 `lib/ui/home_shell.dart`（剪輯頁左、拍攝頁右，開 app 先看到拍攝頁）：錄影中、匯出中鎖住；滑到拍攝頁剪輯預覽停播；開 app 先清相機殘留（`deleteCameraLeftovers(getTemporaryDirectory)`）才開相機，清不掉的原因顯示在剪輯頁上方
- [x] 5f 權限：缺相機／麥克風分開說明、怎麼到設定打開；對話框造成的 inactive 不重問，離開 app 回來才重開；修掉「權限對話框把剛開好的相機關掉」
- 5a～5f 電腦：1108 個測試全過、`flutter analyze` 沒問題（2026-12-09）。**都還沒在手機上試過**
- [ ] 下一步（要手機）：裝上手機試小項 5，做 R2 方向、R4 按住錄 vs 滑頁、R5 縮圖搶效能、R6 離開拍攝頁相機開著或關掉（現在做成一直開著 = 方法 2）、R8 變焦手感（現在做成方法 1：線性、每次移動就設一次、滑 300 像素到最大倍數）；也要確認：前鏡頭畫面是鏡像但錄出來不是、權限對話框流程、錄影中切背景。選了不再詢問時的畫面也要看
- 手機實測（2026-12-09，裝了正式版）：錄影有存進時間軸（資料庫 3 段），但剪輯頁看不到：`restore` 遇到 2 段以上報錯「目前只支援 1 段」、錄完剪輯頁也不會更新。另外 `trim_controller` 存剪點用 `save([clip])` 會把整條時間軸蓋成 1 段（匯入一支錄好的就全不見）。還有 9 支 `rec_` 影片沒進時間軸，原因不明（6g 重現）
- [ ] **小項 6 進行中**（使用者決定：完整做完、版面照剪映；計劃與全部測試案例編號 1～97 在 `specs/02-recording.md` 的「小項 6 的決定與測試案例」）：
  - [x] 6a 時間軸控制器 `lib/ui/timeline_controller.dart`（19 個測試；電腦全部 1127 個通過，`flutter analyze` 沒問題）
  - [x] 6b 錄影接時間軸控制器（`recording_controller.dart` 錄好改走 `timelineControllerProvider.append`；案例 17～20 在 `recording_controller_test.dart` 的 K 組；21 要等 6c 剪輯頁能打開某一段才測得到；電腦 1131 個測試全過、`flutter analyze` 沒問題）
  - [x] 6c 版面＋片段列（`lib/ui/clip_strip.dart`、`import_page.dart`）＋點一段打開（`ImportController.open(index)`，`restore` 已拿掉）＋剪點只存回那一段（`TrimController` 改 `replaceAt`，不再放掉舊影片）；案例 22～50、80～86、90～96 的測試在 `trim_controller_test`、`clip_strip_test`、`startup_test`、`clip_label_test`
  - [x] 6d 匯入加到最後面再打開（案例 54～61，在 `trim_controller_test`）
  - [x] 6e 封面縮圖：`lib/media/cover_maker.dart`（`covers/<檔名>@<開頭格>.jpg`，先寫 `.part.jpg` 再改名）、`lib/ui/covers_controller.dart`（一次一張、錄影／匯出中先等、開 app 清沒用到的）；案例 63～70、89 有測試。71（直拍封面方向）要在手機上看
  - [x] 6f 開 app 找回 `rec_` 錄影＋列沒用到的匯入影片＋清空時間軸：`TimelineController.startup()`／`clear()`、`TimelineStore.appendAll`；整理中錄影／匯入停用（`TimelineState.ready`）；案例 51～53、72～79、83～88、97 有測試（88 找回超過 60 秒會跳過並提示）
  - 案例 21 由 29 涵蓋。電腦 1196 個測試全過、`flutter analyze` 沒問題（2026-12-09）
  - [ ] 6g 手機驗證：release 版已裝上手機（資料沒清，原本的 3 段＋9 支 `rec_` 還在，正好驗找回）；**手機螢幕鎖著，等使用者解鎖**。要看：開 app 找回提示、片段列與封面、點一段打開、改剪點只改那段、匯入、錄影接上、直拍封面方向（71）、前鏡頭鏡像、權限對話框、錄影中切背景
  - 做法與原本計畫的差別：`ImportLoaded` 改成帶 `clip`、`index`（預覽、縮圖、匯出照舊跟著它走）；測試用的 `trimOverrides` 預設換成「已讀完」的假時間軸（`readyTimeline: false` 用真的）
  - 要先寫測試、確認會失敗再做；使用者要求「一次把 6 全部做完」
- 還沒處理：錄影中上下滑變焦會讓相機出錯關掉（`CancellationException: Task was cancelled`）。原因：變焦每 7 毫秒送一次（R8 方法 1），套件只認 `OperationCanceledException`，其他取消當成相機錯誤送出，我們 5c 又一律當致命錯誤。修法：變焦一次只送一個（只送最新的），5c 要分致命／不致命。不在小項 6 範圍
- 還沒處理：剪輯頁的錯誤文字（`SelectableText`）會吃掉左右滑換頁的手勢
- 已知缺口：開 app 清相機殘留失敗的原因只顯示在剪輯頁（拍攝頁看不到）
- 小項 4 還沒接上（接的時候注意）：
  - 小項 5：錄完 `stopVideoRecording` 拿到檔案 → `keepRecording`；開 app 時、**相機打開前**呼叫 `deleteCameraLeftovers(快取資料夾)`，失敗要顯示
  - 小項 6：開 app 時 `orphanRecordings` → 每支用 ffprobe 讀 → `planRecovery` → 加到時間軸最後面並提示；問題顯示出來。現在開 app 只要資料庫超過 1 段就報錯，要等剪輯頁支援多段才接
  - 小項 7：手機上實測「錄影中強制關掉」和「搬好檔、還沒寫進資料庫時強制關掉」
- 之後接畫面時注意（看原始碼得知，手機上沒驗過）：
  - 狀態機規定「每次回到可以錄都叫相機回 1 倍」，接的時候叫 `resetZoom`
  - `CameraDevice` 介面還收不到「錄到一半相機自己出錯」的通知，小項 5 要補
  - 停止錄影時套件若回報錯誤（例：空間不夠），拿不到檔案路徑；跟「中斷後已錄到的部分要留下」可能衝突，要實測
  - 套件的暫存影片放在 app 快取區（小項 4 清殘留檔時用）

## 手機
規則、指令、注意事項見 `docs/device-testing.md`。
- 手機現況（2026-12-09 R3 實驗後）：裝的是**延遲實驗版**（`device_test/latency.dart`，CameraX），不是正式版；`Movies/cutlog-r1/` 有 R1 實驗錄的影片（整步做完時清掉），R3 的影片已清掉；「接 USB 不熄屏」已改回；`Movies/cutlog/` 是空的；跑匯出的自動測試前要再 `pm grant` 讀相簿權限；檔案管理的「安裝未知應用程式」可能開著

## 待做
- [ ] 背景匯出／背景存相簿（要前景服務 + 通知）：新需求，排進 roadmap 前要先討論；目前要開著 app
- [ ] 要決定：硬體編碼的位元率和畫質低於原片，關係到「畫質不能變差」；之後看得出差別就改用 x264 crf18（但 60fps 橫拍 x264 慢約 6 倍）。數字見 `docs/tech-decisions.md` 的「已知限制」
- [ ] 要決定：輸出檔的拍攝時間、機型等中繼資料全部沒跟著（只剩 encoder）
- [ ] 要決定：匯出時原片的 GPS 位置要不要清掉（之前記的是會跟著複製到輸出檔；測試用的原片沒有 GPS，沒驗到）
- [ ] 想讓使用者選輸出格式：要先改 `specs/product.md`、`specs/roadmap.md`，每種格式要各自實驗畫質

## 已完成
- [x] 第 1 步骨架（`specs/01-skeleton.md`）：匯入 → 時間軸存 drift → 預覽與拖動 → 剪點 → 匯出（硬體編碼，x264 備案）→ 存相簿，7 個小項與 9 條驗收全部通過。手機 release 自動測試 39 通過、0 失敗；電腦 744 個測試通過。整理完（刪掉沒採用的實驗方法、`spike/`、手機測試檔；常踩的坑升級成 `CLAUDE.md` 規則），已 merge 進 `master`（2026-12-09；各小項細節見 spec 和 git 紀錄）
- [x] 第 0 步 spike（`docs/archive/00-spike.md`）：A 拖動預覽採用兩段式縮圖、A2 轉場預覽採用 FFmpeg 轉場小檔、B 匯出採用 `h264_mediacodec`（x264 備案）；技術不用改（2026-11-30）
- [x] 環境與文件：WSL 裝 Flutter／Android 工具、git repo、測試影片（清單見 `docs/device-testing.md`）、裝機用 Windows 版 adb（`-P 5038`）、`workflow.md` 和 .md 分工（2026-11-26～12-04）
