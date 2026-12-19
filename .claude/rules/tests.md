---
paths:
  - "app/test/**/*.dart"
---

- widget 測試：拖動要分兩次 `moveBy`（第一下只讓 Flutter 認出在拖）；捲動或換頁後先 `pumpAndSettle` 再點；`PageView` 滑開的頁面還活著，不能用 `findsNothing` 判斷在不在螢幕上，改用位置判斷。
- 不要用 `pumpEventQueue()` 等真的檔案操作（建／刪資料夾），還沒做完就檢查，測試會卡住：改成輪詢條件（`waitFor`），最多等 5 秒。
- Riverpod 3：沒人 `listen`／`watch` 的 provider 會被暫停，它聽的廣播串流（例：方向感應器）在暫停時送來的值直接丟掉：測試裡用 `container.listen` 模擬「畫面一直看著」。
- 字型：`FontLoader` 對壞檔、缺字型都不報錯，不能用「沒丟錯」判斷字型有沒有生效；比字寬或像素才準（缺的家族會退到 Ahem／Roboto，不是 `fontFamilyFallback`）。
