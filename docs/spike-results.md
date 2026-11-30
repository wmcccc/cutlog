# spike 結果與操作紀錄

要查細節才讀這份；每次開新對話不用讀。實驗計畫（要試哪些方法、怎樣算過關）在 `specs/00-spike.md`。

測試手機：POCO F7 Pro（24117RK2CG）、Android 16，全部是 release 模式。

---

## 一、裝機與自動測試（之後都用這套）

### 連線
- 用 **Windows 版 adb**：`C:\Users\ninaw\platform-tools\adb.exe`，從 WSL 直接呼叫，**一定要加 `-P 5038`**（不然會被轉到 WSL 的 adb，看不到手機，見 `ai-incidents.md`）。
- 手機要接在 Windows，不要 `usbipd attach`；接過的話先 `usbipd detach --busid 5-1`。
- usbipd + WSL adb 傳大檔會卡住，不再使用。

### 指令
```bash
# 打包（只打 arm64，約 38MB）
cd spike && flutter build apk --release --target-platform android-arm64 --split-per-abi
cp build/app/outputs/flutter-apk/app-arm64-v8a-release.apk /mnt/c/Users/ninaw/Downloads/cutlog-spike.apk

# 安裝（約 3 秒）、授權、啟動、讀日誌
cd /mnt/c/Users/ninaw/platform-tools
./adb.exe -P 5038 install -r 'C:\Users\ninaw\Downloads\cutlog-spike.apk'
./adb.exe -P 5038 shell pm grant com.example.spike android.permission.READ_MEDIA_VIDEO
./adb.exe -P 5038 shell monkey -p com.example.spike -c android.intent.category.LAUNCHER 1
./adb.exe -P 5038 logcat -d | grep -E "BENCH|AUTO"
```

### app 裡的自動測試開關（`spike/lib/main.dart`）
- **測速模式**（`_runBenchmarkIfPresent`）：手機上有 `/sdcard/Movies/bench.mp4` 才會在啟動時跑，結果印 `BENCH`。目前改名成 `bench_off.mp4` 停用。要測別的設定就改 `variants`。
- **自動開檔**（`_autoOpenIfPresent`）：有 `/sdcard/Movies/auto.mp4` 就啟動時自動打開並印 `AUTO`。驗完要刪，不然使用者開 app 會自動載入。
- 影片要放 `/sdcard/Movies/`，**不能放 `Android/data/<app>/`**（Permission denied，見 `ai-incidents.md`）；`AndroidManifest.xml` 已為此加 `READ_MEDIA_VIDEO`。

### 測試影片
| 名稱 | 位置 | 規格 |
|---|---|---|
| 橫拍短片 `VID_20261124_111521.mp4` | DCIM/Camera | 1920×1080、60fps、14.4 秒、無旋轉 |
| 直拍短片 `VID_20261126_064721.mp4` | DCIM/Camera | 1920×1080、30fps、10.2 秒、旋轉 -90° |
| 長片 `lv_0_20261108163133.mp4`（使用者說的「11/8 那支」） | DCIM/Camera | 1920×1080、145 秒、129MB、關鍵格約每 3 秒 1 個 |
| `VID_20240304_154405.mp4`（AI 自己挑的，非使用者指定） | Pictures/Gallery/owner/我/ | 1920×1080、160 秒、94MB、關鍵格約每秒 1 個 |

---

## 二、實驗 A：匯入與拖動預覽（達成，2026-11-30）

| 版本 | 做法 | 結果 |
|---|---|---|
| 1 | 拖動中直接 `seekTo` | 手指停下來畫面才換（每次跳轉打斷上一次沒解完的） |
| 2 | FFmpeg CPU 抽縮圖（每秒 5 張、240px），拖動顯示縮圖 | 順，但 14 秒影片等約 3 秒、縮圖糊（240px 放大約 5 倍） |
| 2b | 同上加 `-skip_frame nokey` | 0.38 秒，但每秒才一張不同的圖，很卡、很糊 |
| 3 | ExoPlayer scrubbing mode（複製官方 `video_player_android` 2.13.0 加頻道） | 會跟著換但**有點卡** → 部分達成 |
| 4 | FFmpeg 硬體解碼 `h264_mediacodec` 抽縮圖（每秒 5 張、480px） | 效果好，但 2.5 分鐘影片要 **13 秒** |
| **5** | **兩段式：先每 4 秒 1 張（4 個同時跑），背景再 CPU 解碼補到每秒 5 張** | **拖動很順、換圖無閃跳、直拍方向正確、尾端與放手後播放聲音正常** → 達成 |

其他：加了 FFmpeg 後 APK 從 17.9MB 變 101.5MB（未拆架構）；拆 arm64 後 38MB。

第五版自動驗證（11/8 長片）：第一段 3.03 秒 37 張、第二段 9.94 秒 727 張，無錯誤。

第三版已知限制（已不用）：`playerId` 官方標成只給測試用；scrubbing mode 是 `@UnstableApi`；Media3 1.9.2 有拖到尾端可能卡住的 bug（1.11.0 修正，這次沒踩到）。

### 縮圖測速（2026-11-30，自動跑）

**11/8 長片（使用者指定，以這份為準）**
| 設定 | 秒數 | 輸出 |
|---|---|---|
| 硬體解碼 完整每秒 5 張 480px（第四版） | 13.00（與使用者實測一致） | 727 張 |
| CPU 解碼 完整每秒 5 張 | 9.21 | 727 張 |
| CPU 只解關鍵格 | 2.29 | 49 張（約每 3 秒 1 張） |
| CPU 切 4 段同時跑 | 8.43 | 727 張 |
| 40 個時間點各抽 1 張（依序） | 5.26 | 37 張 |
| 同上，4 個同時跑 | 2.98 | 37 張 |

**VID_20240304_154405.mp4（AI 自己挑的）**
| 設定 | 秒數 | 輸出 |
|---|---|---|
| 硬體解碼 每秒 5 張 480px JPEG | 17.7（重跑 17.9） | 800 |
| 同上不輸出 JPEG（`-f null`） | 18.1 | 0 |
| 硬體解碼 每秒 2 張 360px | 17.2 | 320 |
| 硬體解碼 fast_bilinear | 18.2 | 800 |
| 硬體解碼 每 2 秒 1 張 | 17.3 | 80 |
| CPU 解碼 每秒 5 張 | 9.4／9.46 | 800 |
| CPU 只解關鍵格 | 3.28 | 166（約每秒 1 張） |
| CPU 切 4 段同時跑 | 9.25 | 800 |
| 40 個時間點各抽 1 張（依序／4 個同時） | 4.21／2.07 | 40 |

**結論**
- 時間幾乎全花在「把整支影片解碼」；JPEG、縮放、張數多寡影響很小。
- 這支手機上硬體解碼比 CPU 慢（13.0 對 9.2 秒）。
- 切段同時跑沒用（CPU 解碼本來就多執行緒）；但「指定時間點各抽 1 張」4 個同時跑有效（約快一倍）。
- 關鍵格間隔看影片（每 1～3 秒不等），只解關鍵格不能保證密度。

---

## 三、實驗 A2：轉場預覽
（還沒做）

## 四、實驗 B：FFmpeg 匯出
（還沒做）
