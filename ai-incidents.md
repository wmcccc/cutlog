# ai-incidents.md

踩坑的**暫存區**。每筆只寫「問題 → 解法」一兩行，之後要搬到該去的地方：通用規則 → `CLAUDE.md`、測試規則 → `.claude/rules/`、手機相關 → `docs/device-testing.md`、只跟一個程式檔有關 → 那個檔的註解。搬完就從這裡刪掉。

- 測試用 `pumpEventQueue()` 等真的檔案操作（建／刪資料夾），還沒做完就檢查，測試卡住 → 改成輪詢條件（`waitFor`），最多等 5 秒。
- Riverpod 3：沒人 `listen`／`watch` 的 provider 會被暫停，它聽的廣播串流（例：方向感應器）在暫停時送來的值直接丟掉 → 測試裡用 `container.listen` 模擬「畫面一直看著」。
- 「放開後卡一下」憑推算猜原因，改完照樣卡 → 體感問題先在手機上逐步計時、證據指到原因再改。
- 想讓 app 內部檔案可查，在 release 加 `isDebuggable` → 一開就閃退（`dart.cc: unreachable code`），輸出檔名也變 `-debug.apk`、差點裝到舊檔 → 用 `--debug` 版加 `applicationIdSuffix`，安裝前用 `aapt2 dump packagename` 確認。
