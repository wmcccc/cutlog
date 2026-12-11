---
paths:
  - "app/test/**/*.dart"
---

- widget 測試：拖動要分兩次 `moveBy`（第一下只讓 Flutter 認出在拖）；捲動或換頁後先 `pumpAndSettle` 再點；`PageView` 滑開的頁面還活著，不能用 `findsNothing` 判斷在不在螢幕上，改用位置判斷。
