# 手機裝機與測試

裝機、測試前才讀這份。測試手機：POCO F7 Pro（24117RK2CG）、Android 16；效能一律用 release 模式。

## 連線
- 手機接 Windows，從 WSL 呼叫 **Windows 版 adb**：`/mnt/c/Users/ninaw/platform-tools/adb.exe`，**一定要加 `-P 5038`**（不然會被轉到 WSL 的 adb，看不到手機，見 `ai-incidents.md`）。
- 不要 `usbipd attach`（傳大檔會卡住）；接過的話先 `usbipd detach --busid 5-1`。

## 指令範本
以下是 spike 時用的版本；正式 app 要換掉資料夾、apk 檔名和套件名稱 `com.example.spike`。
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

## 測試影片
- app 要讀的測試影片放手機 `/sdcard/Movies/`，**不能放 `Android/data/<app>/`**（Permission denied，見 `ai-incidents.md`）；`AndroidManifest.xml` 要有 `READ_MEDIA_VIDEO`。

| 名稱 | 位置 | 規格 |
|---|---|---|
| 橫拍短片 `VID_20261124_111521.mp4` | DCIM/Camera | 1920×1080、60fps、14.4 秒、無旋轉 |
| 直拍短片 `VID_20261126_064721.mp4` | DCIM/Camera | 1920×1080、30fps、10.2 秒、旋轉 -90° |
| 長片 `lv_0_20261108163133.mp4`（使用者說的「11/8 那支」） | DCIM/Camera | 1920×1080、145 秒、129MB、關鍵格約每 3 秒 1 個 |
| `VID_20240304_154405.mp4`（AI 自己挑的，非使用者指定） | Pictures/Gallery/owner/我/ | 1920×1080、160 秒、94MB、關鍵格約每秒 1 個 |
