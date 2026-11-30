# ai-incidents.md

每次踩坑記一筆。同一種坑出現第二次，就升級成 CLAUDE.md 的規則。

## 格式
### YYYY-MM-DD 標題
- 現象：發生了什麼（附完整錯誤訊息）
- 原因：根本原因是什麼
- 怎麼解：最後怎麼修好
- 之後的規則：以後要遵守什麼（有的話）


### 2026-11-26 seekTo 耗時量錯東西
- 現象：想量拖動預覽的速度，量到的 `seekTo` 耗時不能代表畫面真的更新的時間。
- 原因：待補（細節當時沒記下；推測是量到的是呼叫回傳的時間，不是畫面換好的時間，沒把握）。
- 怎麼解：待補。
- 之後的規則：效能要以實體手機 release 模式「眼睛看到的順不順」為準（CLAUDE.md 已有類似規則）。


### 2026-11-30 usbipd 傳大檔案（APK）會卡住
- 現象：`adb install -r -t app-release.apk`（131.8MB）等 5 分鐘沒完成，也沒有錯誤訊息，手機沒跳安裝視窗。改用 `adb push` 推 131.8MB 的 APK，60 秒只傳到約 1.7MB；改打包 `--split-per-abi` 縮成 37.8MB 後，`adb push` 90 秒仍沒傳完。
- 原因：不是檔案太大，也不是手機設定或儲存空間（剩 239GB）。20MB 隨機資料可以 1.7 秒傳完（約 11 MB/s），但 APK 傳輸會卡到每秒約 150KB。根本原因沒查出來，只確定是 WSL 這條 usbipd 連線在傳 APK 時不穩。
- 怎麼解：臨時做法是把 APK 複製到 `C:\Users\ninaw\Downloads`，手動複製到手機再點開安裝。**根本解法**：改用 Windows 版 adb 走 USB，見下面「2026-11-30 Windows 版 adb 看不到手機」，安裝 38MB 的 APK 只要 3 秒。
- 之後的規則：APK 不要經過 usbipd 傳；用 Windows 版 adb（`-P 5038`）。同一種修法試兩次沒用就停下來討論（CLAUDE.md 已有）。

### 2026-11-30 `pkill -f` 把自己的 shell 殺掉
- 現象：`pkill -f "adb -s 5b8e6a7f install"; ...` 這串指令結束碼 144，後面的指令都沒跑。
- 原因：`-f` 是比對完整指令列，而這串指令本身的文字就包含那句，所以 pkill 連執行它的 shell 一起殺了。
- 怎麼解：改用 `TaskStop` 停背景工作，或用 `pgrep` 先查出 PID 再 `kill <PID>`。
- 之後的規則：不要用 `pkill -f` 比對跟自己指令文字相同的字串。

### 2026-11-30 Windows 版 adb 看不到手機（5037 埠被 WSL 佔住）
- 現象：手機 `usbipd detach` 回 Windows 後，從 WSL 執行 `adb.exe devices` 清單是空的；Windows 的裝置管理員有看到「ADB Interface」「POCO F7 Pro」狀態 OK；`tasklist` 看不到 adb.exe 在跑。
- 原因：WSL 裡本來就有 adb 伺服器佔著 5037 埠，WSL 會把 Windows 的 5037 轉給它，所以 `adb.exe` 其實是在跟 WSL 那個沒有手機的伺服器講話。（這是我根據現象推出來的，用換埠號驗證成立。）
- 怎麼解：`adb.exe -P 5038 devices`，Windows 版就會自己開一個伺服器在 5038 埠，看得到手機。第一次會是 `unauthorized`，手機按允許 USB 偵錯後變 `device`。
- 之後的規則：從 WSL 呼叫 Windows 版 adb 一律加 `-P 5038`；不要去 kill WSL 的 adb 伺服器。

### 2026-11-30 app 讀不到放在 `Android/data/<app>/` 的測試影片
- 現象：用 adb 建 `/sdcard/Android/data/com.example.spike/files/` 並放影片，app 內 `Directory.existsSync()` 丟出 `FileSystemException: Exists failed, path = '/storage/emulated/0/Android/data/com.example.spike/files' (OS Error: Permission denied, errno = 13)`；刪掉後讓 app 自己 `createSync` 也失敗：`PathAccessException: Creation failed, path = '/storage/emulated/0/Android/data/com.example.spike' (OS Error: Permission denied, errno = 13)`。
- 原因：Android 新版（這支是 Android 16）不讓 app 直接用路徑操作 `Android/data/<app>/`，要透過系統 API（`getExternalFilesDir`）；shell 建的資料夾擁有者是 shell。（FUSE 細節我沒有查證，這是依現象的推測。）
- 怎麼解：AndroidManifest 加 `READ_MEDIA_VIDEO`，裝好後 `adb shell pm grant com.example.spike android.permission.READ_MEDIA_VIDEO`，影片放 `/sdcard/Movies/bench.mp4`。app 讀得到，測速模式順利跑完。
- 之後的規則：給 app 測試檔，不要放 `Android/data/<app>/`；失敗要 try/catch 印完整錯誤（這次第一版沒包 try/catch，錯誤變成沒人看的 Unhandled Exception，我是翻 logcat 才找到）。
