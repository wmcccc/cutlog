# 手機裝機與測試

裝機、測試前才讀這份。測試手機：POCO F7 Pro（24117RK2CG）、Android 16。

## 連線
- 手機接 Windows，從 WSL 呼叫 **Windows 版 adb**：`/mnt/c/Users/ninaw/platform-tools/adb.exe`，**一定要加 `-P 5038`**（不然會被轉到 WSL 的 adb，它佔住 5037 埠，看不到手機）。
- 不要 `usbipd attach`（傳大檔會卡住）；接過的話先 `usbipd detach --busid 5-1`。

## 指令範本
```bash
# 打包（只打 arm64，約 38MB；手機測試版加 --target device_test/main.dart）
cd app && flutter build apk --release --target-platform android-arm64 --split-per-abi
cp build/app/outputs/flutter-apk/app-arm64-v8a-release.apk /mnt/c/Users/ninaw/Downloads/cutlog.apk

# 安裝、授權（手機測試要）、啟動、讀日誌
cd /mnt/c/Users/ninaw/platform-tools
./adb.exe -P 5038 install -r 'C:\Users\ninaw\Downloads\cutlog.apk'
./adb.exe -P 5038 shell pm grant com.cutlog.app android.permission.READ_MEDIA_VIDEO
./adb.exe -P 5038 shell monkey -p com.cutlog.app -c android.intent.category.LAUNCHER 1
./adb.exe -P 5038 logcat -d -s flutter
```
- 手機測試版（`device_test`）的 `--dart-define`：`FORCE_X264`、`GALLERY_ONLY`、`P6_ONLY`（都是 `=true`；不加就跑匯出的自動測試）。
- 驗「相簿位置（content URI）多段匯出」不用點選片器：4 支測試影片（規格見 `device_test/main.dart` 的 `_safTimeline`）推到 `Movies/cutlog-m3/`，查出 `_id` 後打包加 `--dart-define=SAF_IDS=a,b,c,d的編號`；成品在 `Movies/cutlog/saf_timeline.mp4`，看完刪掉。

## 注意事項
- 能自動做的測試 AI 自己做（使用者覺得手動測很累）。遙控手機只在 cutlog 在前景時截圖／點按。相簿選片器可以用來匯入測試片段（2026-12-12 使用者同意），限制：只選「測試影片」表裡的或使用者指定的片段，不瀏覽、不開其他個人檔案；驗完用 app 的刪除／復原把時間軸恢復原狀，並跟使用者說動過什麼。
- 手機查檔案只查測試資料夾（例：`relative_path LIKE 'Movies/cutlog-m3/%'`），不要用會比對到個人檔案的條件。
- 裝機要手機解鎖亮著、「USB 安裝」開著，視窗跳出要馬上按安裝。
- 解除安裝後重裝，`adb install` 可能被 MIUI 自動取消 → 先 `adb push` 把 apk 放到手機，再在手機上手動安裝。
- 打包卡在 Gradle lock：多半是 VSCode 的 Gradle／Java 擴充佔住，查出 PID、問過使用者再結束。
- 讀日誌反覆用 `logcat -d -s flutter` 查：不要 `logcat | tr` 邊收邊過濾（文字會被囤住、晚很久才出來），只看 app 的日誌（不然會比對到 adb 指令自己的日誌）；時機類測試用手機時間戳確認。
- shell 用 `until` 迴圈等條件時，`done` 之後明確 `return 0`（不然回傳的是迴圈內最後一個指令的結果）。
- 查存相簿的半成品：等幾分鐘再下結論，查的時候加 `?includePending=1`，隱藏的半成品才看得到。
- 正式的 `com.cutlog.app` 不要換裝 debug 版：換版本可能要解除安裝（資料會不見），MIUI 又擋 adb 安裝。
- 要靠人轉手機的測試（方向等）：請使用者用手指錄、錄時比手指數字標記第幾段，AI 只做檢查，不要用 adb 讀感應器代勞。
- 用 `exec-in` 把檔案寫進手機會沒送到也不報錯 → 先 `adb push` 到 `/data/local/tmp` 再 `run-as cp`，拉回來 `cmp` 一致才刪依賴它的東西。
- 「畫面被系統收掉」的情況電腦假物件測不出來（原生 `onDestroy` 回給 Dart 沒人收）→ 手機開「不保留活動」、離開 app 再回來實測。
- adb 模擬觸控在「錄影中切背景」曾得到假結果（沒提示、秒數不對）→ 這類用真手指確認。
- 要看 app 內部檔案、或要弄壞資料又不能動使用者的：暫時在 `build.gradle.kts` 加 `debug { applicationIdSuffix = ".wraptest" }`，打 `--debug` 版和正式版並存（`run-as` 可用），打完還原。第一次安裝要使用者在手機上手動點；測完解除安裝。安裝前用 `aapt2 dump packagename` 確認拿到的是測試版。
- 不要在 release 加 `isDebuggable`：一開就閃退（`dart.cc: unreachable code`），輸出檔名也變 `-debug.apk`，容易裝到舊檔。

- 手機螢幕鎖住（`dumpsys power` 的 `mWakefulness=Asleep`）時，`screencap` 拿到的是全黑圖，不是 app 壞了；要使用者先解鎖，AI 不碰鎖屏。
- 手機測試版要讀相簿裡的圖片（GIF、照片）：`AndroidManifest.xml` 暫時加 `READ_MEDIA_IMAGES`＋`pm grant`，測完要拿掉（正式版走選片器授權，不需要）。測試圖用 `adb push` 放 `Pictures/cutlog-m3/`，必要時用 `MEDIA_SCANNER_SCAN_FILE` 廣播讓它進相簿資料庫。
- 照片（JPEG）手機測試要連封面、預覽一起看：FFmpeg 對單張 JPEG 加 `-ss` 會沒有輸出（電腦 6.1、手機 8.1.3 都是），只驗匯出看不出來。測不同大小的圖時，放 `Pictures/cutlog-m3/` 並用 `MEDIA_SCANNER_SCAN_FILE`，選片器最新的在最上面；測完把自己放的圖刪掉。
- 手機上讀畫面文字：`uiautomator dump` 放到 `Pictures/cutlog-m3/` 再 `cat`，用 grep 取 `content-desc="62.033 / 67.033 秒"` 就知道播放線時間，比看截圖準。逐格比對用 g_seq.gif（紅色通道＝5×格數）；匯出是 30fps，取樣時間要對準 1/30 秒的整數倍（如 63.400），落在兩格中間會取到下一格。
- 匯出有照片時要 `ffprobe` 看 `pix_fmt` 和 `color_range`：手機 FFmpeg 8.1.3 會把 JPEG 照片的全範圍（pc）帶進整支輸出，變成 `yuvj420p`／`pc`（電腦 6.1 不會）。每段結尾已明確轉 `scale=out_range=tv,format=yuv420p`；改到濾鏡結尾時要在手機重驗。
- GIF 用 `-ss` 跳到「最後一格開始之後」會讀不到畫面（手機 FFmpeg 8.1.3；電腦 6.1 重現不了，所以電腦測不出來）：匯出的 GIF 段改用 `fps=60,trim=start_frame` 照格數切。**匯出有 GIF 時，除了 `ffprobe` 長度，還要取像素確認畫面不是全黑**（長度對、畫面全黑是真的發生過）。
- 在手機上取單一像素顏色：`-vf scale=1:1:flags=area`（整張平均）或 `format=rgb24,crop=1:1:0:0`（左上角）；yuv420p 的畫面直接 `crop=1:1` 會被進位成 0 而失敗，要先轉 rgb24。輸出用 `-f rawvideo -pix_fmt rgb24`，讀檔案的前 3 個位元組。取樣時間不要超過最後一格的開始時間，不然輸出是空的。

## 測試影片
- app 要讀的測試影片放相簿資料夾（位置見下表），**不能放 `Android/data/<app>/`**（Permission denied）；`AndroidManifest.xml` 要有 `READ_MEDIA_VIDEO`。

| 名稱 | 位置 | 規格 |
|---|---|---|
| 橫拍短片 `VID_20261124_111521.mp4` | DCIM/Camera | 1920×1080、60fps、14.4 秒、無旋轉 |
| 直拍短片 `VID_20261126_064721.mp4` | DCIM/Camera | 1920×1080、30fps、10.2 秒、旋轉 -90° |
| 長片 `lv_0_20261108163133.mp4`（使用者說的「11/8 那支」） | DCIM/Camera | 1920×1080、145 秒、129MB、關鍵格約每 3 秒 1 個 |
| `VID_20240304_154405.mp4`（AI 自己挑的，非使用者指定） | Pictures/Gallery/owner/我/ | 1920×1080、160 秒、94MB、關鍵格約每秒 1 個 |

## 用真的 app 畫面做手機測試的坑（第 4 步小項 8，2026-12-19）
- 手機測試版裡開真的剪輯頁（`device_test/preview_compare.dart`）時，**不能呼叫 `timelineControllerProvider.startup()`**：它的「整理」會放掉時間軸沒用到的相簿讀取權限、刪 GIF 預覽小檔、把 app 資料夾裡的錄影撿回時間軸。這些是手機上真的 app 共用的，不是記憶體資料庫的；測試時間軸是空的，等於叫它全部放掉。只讀用 `load()`。
- 預覽截圖的測試中途螢幕睡著，Flutter 就不再畫新的一格，截到的是舊畫面（結果看起來像「換了格但畫面不變」）。跑之前手機要解鎖，並用 `adb shell svc power stayon true`（接 USB 時不熄屏）；測完 `svc power stayon false`。
- **ffprobe 不要用 `-o`**（2026-12-19 查出原因並改掉）：套件的 ffprobe 每次執行前沒把 `-o` 的檔名歸零，檔名存在「每條執行緒各一份」的變數裡；套件用 10 條執行緒輪流跑，第 11 個工作起重用到跑過 `-o` 的執行緒就失敗（`Argument '.../N.out' provided as output filename, but '<亂碼>' was already specified`）。**而且那條執行緒之後連沒用 `-o` 的 ffprobe 也會往亂碼檔名寫而失敗**，所以要比兩種寫法，得各在全新的程序裡測。現在改成從執行紀錄挑「結果那一級」（`probe_output.dart`）。
- 手機測試版（`device_test`）跑在正式 app 的套件名下，相簿權限和 GIF 預覽小檔是真實的：`preview_compare.dart` 把「放掉相簿權限」和「刪 GIF 小檔」換成一呼叫就丟錯的假物件，誤呼叫 `startup()` 也不會動到真實資料。新的剪輯頁手機測試照這樣做。
