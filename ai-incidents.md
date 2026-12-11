# ai-incidents.md

踩坑紀錄。每筆只寫「問題 → 解法」，一兩行。重複出現或每次開發都會用到的，升級成 CLAUDE.md 的規則。

- `seekTo` 耗時量錯 → 效能看實機 release 實際順不順，不要看 `seekTo` 的回傳時間。
- usbipd 傳 APK 會卡住 → 改用 Windows 版 adb 走 USB（見 `docs/device-testing.md`）。
- `pkill -f` 把自己的 shell 一起殺掉 → 用 `pgrep` 查 PID 再 `kill`，或用 `TaskStop`。
- Windows adb 看不到手機（WSL 的 adb 佔住 5037 埠）→ 呼叫時加 `-P 5038`。
- app 讀不到 `Android/data/<app>/` 的檔案 → 影片放 `/sdcard/Movies/`，Manifest 加 `READ_MEDIA_VIDEO`，裝好後 `adb shell pm grant` 授權。
- AI 用 shell 在背景改了 IDE 開著的檔案 → 存檔衝突、舊版蓋掉新版；AI 改檔用 Edit 工具，或請使用者先關掉分頁；被蓋掉就 `git restore`。
- 電腦測試用整數幀率（剛好 60），手機影片實際是 60.024，長度檢查被誤判失敗 → 假資料要貼近手機實測數字；手機實測影片的長度／幀率不要假設整數。
- `adb logcat | tr` 邊收邊過濾，文字被囤住，強制關 app 晚了 1 分半 → 反覆查 `adb logcat -d`；時機類測試要用手機時間戳確認。
- 點開頭的檔名（`.abc.mp4`）存進相簿回報成功，但系統當隱藏檔、相簿看不到，app 那份又刪了 → 存之前擋掉；手機上要用 MediaStore 紀錄確認，不能只看回傳成功。
- 在手機上等 logcat 出現某字串，比對到 adb 指令本身的日誌，一開始就誤觸發 → 只看 app 的日誌（`logcat -d -s flutter`）。
- shell 等待函式用 `until` 迴圈，等到了卻回報失敗（回傳的是迴圈內最後一個指令的結果）→ `done` 之後明確 `return 0`。
- 解除安裝 app 後，`adb install` 重裝被 MIUI 自動取消 → 先 `adb push` 把 apk 放到手機，再在手機上手動安裝。
- 存相簿到一半被強制關掉，馬上查半成品的結果不準 → 等幾分鐘再查才下結論；查的時候用 `?includePending=1`，隱藏的半成品才看得到。
- 測試用 `pumpEventQueue()` 等真的檔案操作（建／刪資料夾），還沒做完就檢查，測試卡住 → 改成輪詢條件（`waitFor`），最多等 5 秒。
- AI 用 `git rm` 刪檔，順便把刪除放進暫存區（違反「AI 不 git add」）→ 刪檔用 `rm`；放進去了就 `git reset -q -- <檔案>` 退回。
- widget 測試裡 `gesture.moveBy` 一次移到底，拖動軸的值沒更新 → 第一下移動只讓 Flutter 認出在拖，要分兩次移動。
- Android 跳權限對話框時 app 會變 `inactive`；若「inactive 就關相機」，會在使用者按允許的瞬間把剛開好的相機關掉（畫面卻以為好了），拒絕後回來還會重問一直跳 → 開相機途中被中斷就不算開好；缺權限時，只有真的離開過 app（hidden／paused）回來才重開。
- 測試用 `ValueKey('camera:$lens')`，列舉放進字串會變 `camera:CameraLens.back` → 用 `lens.name`。
- `PageView` 把滑開的頁面留著（keep alive）時，`find...findsNothing` 找得到它 → 用位置判斷在不在螢幕上；捲動動畫還沒停時點不到東西，要先 `pumpAndSettle`。
- AI 用 `sed -i` 改測試檔（違反「改檔用 Edit／Write」）→ 一律用 Edit。
- AI 又用 `python3`／`sed` 改了檔案（同一個坑，這次連 python 小腳本也算）→ 改檔一律用 Edit／Write；要大量改就多次 Edit。
- 錄影中上下滑變焦，放開手指時相機出錯關掉（`CancellationException: Task was cancelled`）：套件的 `setZoomLevel` 不丟例外，把「變焦被取消」塞進相機錯誤串流，`CameraController` 又只認第一個錯誤 → `PluginCameraDevice` 自己聽錯誤串流，只在變焦進行中收到 `CancellationException` 才不算出錯。
- `SelectableText`、`SelectionArea` 都會吃掉從文字上開始的左右滑（`PageView` 不換頁；普通 `Text` 不會）→ 使用者決定不改（2026-12-09）；之後覺得卡再改成「普通文字 + 複製鈕」。
- AI 又用 `python3` 改了檔案（第四次，2026-12-09 改 `recording_controller_test.dart`）→ 一律用 Edit／Write；要大量取代就用 Edit 的 `replace_all`。
- 橫向 `ListView` 加了一段之後，`position.maxScrollExtent` 要等下一次捲動才更新，馬上 `animateTo(clamp(…, maxScrollExtent))` 會停在舊的盡頭 → 用片段數 × 格寬自己算可捲到哪裡。
- Riverpod 3：沒人 `listen`／`watch` 的 provider 會被暫停，它聽的廣播串流（例：方向感應器）在暫停時送來的值直接丟掉 → 測試裡用 `container.listen` 模擬「畫面一直看著」。
- 變焦反應慢：`setZoomLevel` 要等相機真的套用（手機約 0.2～0.3 秒）才回覆，等它做完再送下一個就跟不上手指 → 每次直接送、不等；套件把「被新的取代」當成功。
- 做過封面（FFmpeg `-y`）之後匯出（`-n`）失敗：「Error, both -y and -n supplied」，硬體和 x264 都失敗；重開 app 同一段就成功 → FFmpeg 套件在 app 裡執行，`-y`／`-n` 留在全域變數不歸零；所有 FFmpeg 指令都不要用 `-y`，要覆蓋就自己先刪檔（封面已改，2026-12-09）。
- 「放開後卡一下」憑推算猜是回 1 倍，改完使用者說照樣卡；加計時才看到是收檔中的按下被丟掉 → 體感問題先在手機上逐步計時、證據指到原因再改。
- adb 讀感應器：`dumpsys sensorservice` 的加速度計數值是即時的，但 AI 寫的解析程式讀成空字串、還自己按了 2 次錄影 → 要靠人轉手機的測試，請使用者用手指錄、錄時比手指數字標記第幾段，AI 只做檢查。
- 從 WSL 用 Windows 版 adb 的 `exec-in` 把檔案寫進手機沒有送到、也沒報錯 → 先 `adb push` 到 `/data/local/tmp` 再 `run-as cp`，寫完拉回來 `cmp`，比對一致才刪依賴它的東西。
- 原生程式在 `onDestroy` 回錯誤給 Dart 沒人收得到（Dart 那份也一起關掉），電腦的假物件測試看不出來 → 「畫面被收掉」要在手機開「不保留活動」、離開 app 再回來實測。
