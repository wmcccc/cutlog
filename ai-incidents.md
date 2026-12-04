# ai-incidents.md

踩坑紀錄。每筆只寫「問題 → 解法」，一兩行。重複出現或每次開發都會用到的，升級成 CLAUDE.md 的規則。

- `seekTo` 耗時量錯 → 效能看實機 release 實際順不順，不要看 `seekTo` 的回傳時間。
- usbipd 傳 APK 會卡住 → 改用 Windows 版 adb 走 USB（見 `docs/device-testing.md`）。
- `pkill -f` 把自己的 shell 一起殺掉 → 用 `pgrep` 查 PID 再 `kill`，或用 `TaskStop`。
- Windows adb 看不到手機（WSL 的 adb 佔住 5037 埠）→ 呼叫時加 `-P 5038`。
- app 讀不到 `Android/data/<app>/` 的檔案 → 影片放 `/sdcard/Movies/`，Manifest 加 `READ_MEDIA_VIDEO`，裝好後 `adb shell pm grant` 授權。
