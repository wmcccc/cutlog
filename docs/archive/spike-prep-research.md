# spike 前置研究

最後更新：2026-11-25（夜間整理，給隔天開工用）

三個問題的結論：

1. **Flutter、Android 工具、Claude Code、cutlog 資料夾，全部放在 Windows，不要放 WSL。**
2. **實驗 B 先用 `ffmpeg_kit_flutter_new_min_gpl`。**
3. **實驗 A 先用官方 `video_player` 測；如果拖動時畫面不會跟著換，下一步是 Android 的「scrubbing mode」。**

另外有一件事需要你決定，在第 4 節。

---

## 1. Flutter 和 Android 工具要裝在哪裡

**結論：全部裝在 Windows。** 包括 Flutter、Android Studio、Claude Code，cutlog 資料夾也放在 Windows 的路徑下，例如 `C:\dev\cutlog`。

**理由**

- **官方教學就是 Windows 原生。** Flutter 官方的「在 Windows 上開發 Android app」教學，要求安裝 Git for Windows 和完整版 Android Studio，全部裝在 Windows 上。Android Studio 至少要預留 7.5 GB，建議 10 GB。
- **WSL2 不能直接用 USB 連手機。** 要另外裝 usbipd 這個工具，把 USB 轉給 WSL；或改用 Wi-Fi 連 adb。你的 spike 要用自己的手機測，這一步每次都要做，對初學者是額外的麻煩。
- **WSL2 裡建置可能比較慢。** 有開發者回報，在 WSL2 裡建置 Android 比原生 Windows 慢 5 到 10 倍（這是單一個人的經驗，不是正式測試）。
- **混合做法容易出錯。** 也有人把 Flutter 放 WSL、Android 工具放 Windows，但要寫包裝腳本把兩邊串起來，出問題時很難判斷是哪一邊的錯。
- **Claude Code 可以直接跑在 Windows。** 官方文件寫著可以原生在 Windows 執行，從 PowerShell 或 CMD 安裝即可，不需要 WSL。裝了 Git for Windows（Flutter 本來就要裝），Claude Code 就能使用 Bash 工具。
  - 代價：原生 Windows 版不支援 sandbox（限制指令權限的功能），只有 WSL2 版有。

**對你的影響**

- 你的 Linux 課照樣用 WSL，兩邊不衝突。
- cutlog 的所有操作改在 Windows 的 PowerShell 裡做。
- 明天第一句可以改成：
  > 先讀 PLAN.md。我要在 Windows（不用 WSL）安裝 Flutter 和 Android Studio，照 Flutter 官方的 Windows + Android 教學。一步一步帶我做，每一步做完停下來等我確認。

---

## 2. 實驗 B 用哪個 FFmpeg 套件

**結論：先用 `ffmpeg_kit_flutter_new_min_gpl`。**

**背景**：原本的 FFmpegKit 已經停止維護，現在有社群維護的分支 `ffmpeg_kit_flutter_new` 系列，總共 9 種組合：

| 套件 | 內容 | 含 GPL 編碼器 |
|---|---|---|
| `_min` | 只有核心，最小 | 否 |
| `_min_gpl` | 最小 + x264、x265 等 | 是 |
| `_https` / `_https_gpl` | 可讀網路檔案 | 後者是 |
| `_audio` | 音訊編碼器 | 否 |
| `_video` | 其他影片編碼器 | 否 |
| `_converter_gpl` | 常見格式轉換 | 是 |
| `_full` | 除了 GPL 以外全部 | 否 |
| `ffmpeg_kit_flutter_new` | 全部，含 GPL | 是 |

**為什麼選 `_min_gpl`**

- 你的底線是「匯出畫質不能變差」。最常見的控制畫質做法，是用 x264 編碼器的 CRF 參數（這點是一般知識，我沒有另外附來源），而 x264 只在 `_gpl` 版本裡。
- `_min_gpl` 是有 x264 的版本裡最小的，app 會比較小。之後需要更多功能再換。

**要知道的事**

- **授權**：這個套件本身是 LGPL 3.0，但因為含有 GPL 3.0 的元件，用了它的 app 會變成 GPL 3.0。對 cutlog 來說，非商業、只給自己和同學用，沒有問題；只是把 app 給別人時，對方有權要求你提供原始碼。
- **版本**：我讀到的最新版是 3.0.0，需要 Flutter 3.41 以上，內含 FFmpeg 8.1.3。版本會一直變，用之前請 AI 查 pub.dev 的現況。
- **硬體編碼**：頁面沒有寫 Android 的硬體編碼（`h264_mediacodec`）有沒有包含在這個版本。**未確認。** spike 時可以讓 AI 跑 `-encoders` 列出所有編碼器，看有沒有。
- **維護者**：看起來是個人維護（GitHub 帳號 sk3llo），不是官方。風險是哪天停止更新，cutlog 又要換套件。
- **Android 15 以上的 16KB 記憶體分頁**：這個分支有支援。

---

## 3. 實驗 A 用什麼預覽、怎麼拖動

**結論：先用官方 `video_player` 測。如果拖動時畫面不會跟著換，下一步是 Android 的 scrubbing mode。**

**為什麼「拖動時畫面跟著換」很難**

影片壓縮時，只有每隔一段時間的「關鍵格」是完整的畫面，中間的格只記錄跟前一格的差異。所以要跳到任意一格，播放器必須從前一個關鍵格開始，一格一格解碼過去。

拖動時，手指每移動一點就發出一次跳轉。一般的跳轉設計是給「偶爾跳一次」用的：每次新的跳轉都會中斷上一次、重設解碼器。結果就是手指一直在動，畫面卻可能一直來不及更新，等放手才出現。

**Flutter 的 `video_player`**

- 官方說明寫著，它在 Android 上的底層播放器是 ExoPlayer。

**Android 的 scrubbing mode**

- Android 的 Media3 1.8.0 新增了 scrubbing mode，專門給拖動時間軸使用。開啟後，播放器會：
  - 合併連續的跳轉，只保留最新的那一次
  - 拖動時關掉聲音，避免爆音
  - 提高解碼速度
  - 減少重設解碼器
- 限制：這是標示為「不穩定」的 API；開著時比較耗電，所以只在拖動時開、放手就關。
- **我沒有找到 Flutter 的 `video_player` 有提供這個功能。** 如果要用，可能要寫一小段 Android 原生程式（Kotlin），透過 Flutter 的 platform channel 呼叫。**未確認，等實驗 A 結果再說。**

**備案（如果上面都不夠順）**

- **時間軸縮圖**：每 0.5 到 1 秒先產生一張縮圖並存起來，拖動時顯示縮圖，放手才精準跳到那一格。不要試著每一格都產生縮圖。
- **每一格都是關鍵格的代理檔**：用 FFmpeg 的 `-g 1` 產生一份每格都是關鍵格的預覽用檔案，跳到哪一格都很快，但檔案會大很多。

---

## 4. 需要你決定的一件事

**預覽要用播放器（`video_player`，底層是 ExoPlayer），不是 FFmpeg。**

你在 11/4 決定「影片處理只用 FFmpeg，不搭配第二套引擎」。我的理解是：這指的是剪輯和匯出，而預覽播放本來就需要播放器，FFmpeg 不負責在畫面上播影片。

- 如果你同意這個理解，`CLAUDE.md` 要補一句「預覽用 video_player，剪輯與匯出用 FFmpeg」，免得 AI 誤會。
- 要注意的風險：預覽和匯出由不同的工具產生，畫面可能有細微差異。這跟之前提到的文字問題是同一類，spike 的實驗 B 比對原片和新片時，可以一起留意。

---

## 來源

1. [Start building Flutter Android apps on Windows（Flutter 官方）](https://docs.flutter.dev/get-started/install/windows/mobile)
2. [Install Android from Windows（Flutter 官方）](https://docs.flutter.dev/platform-integration/android/install-android/install-android-from-windows)
3. [Install Flutter on WSL2 and run apps in a physical device using ADB（Medium）](https://medium.com/@adhbbam/install-flutter-on-wsl2-and-run-apps-directly-in-wsa-or-in-a-physical-device-using-adb-3602f2053f8e)
4. [Flutter on WSL 慢 5–10 倍的經驗（GitHub Gist）](https://gist.github.com/tridungpham/cf563b62d76d78fcd3f18b9d9ec348e2)
5. [Flutter Development Setup for WSL2 + Windows Android Studio（DEV）](https://dev.to/abdullahyasir/flutter-development-setup-for-wsl2-windows-android-studio-complete-guide-4493)
6. [Claude Code setup（Anthropic 官方）](https://code.claude.com/docs/en/setup)
7. [ffmpeg_kit_flutter_new_min_gpl（pub.dev）](https://pub.dev/documentation/ffmpeg_kit_flutter_new_min_gpl/latest/)
8. [Fix 16KB page size issue on Flutter apps（Medium）](https://medium.com/top-rail/you-have-until-may-31-2026-heres-how-to-fix-16kb-page-size-issue-on-flutter-apps-f2dbf6c2a6a3)
9. [video_player（pub.dev 官方說明）](https://pub.dev/documentation/video_player/latest/)
10. [Scrubbing mode（Android 官方）](https://developer.android.com/media/media3/exoplayer/scrubbing)
11. [Media3 1.8.0 – What's new（Android Developers Blog）](https://android-developers.googleblog.com/2025/08/media3-180-whats-new.html?hl=en)
12. [ExoPlayer troubleshooting：跳轉要從關鍵格解碼（Android 官方）](https://developer.android.com/media/media3/exoplayer/troubleshooting?hl=en)
13. [Precise Mobile Trimming – Timeline Scrubbing（縮圖做法）](https://teletype.in/@webnum/precise-mobile-trimming-timeline-scrubbing-that)
14. [Video scrubbing on Android / Snapdragon（每格關鍵格 -g 1）](https://developer.qualcomm.com/forum/qdn-forums/mobile-technologies/multimedia-optimization-hexagon-sdk/video/27161)
