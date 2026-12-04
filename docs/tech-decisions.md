# 技術決定

## 目前採用的技術（不要擅自更換）
- 框架：Flutter
- 相機：`camera`（官方套件）
- 本機資料庫：`drift`
- 狀態管理：`riverpod`
- 影片處理（剪輯、匯出）：只用 FFmpeg（套件 `ffmpeg_kit_flutter_new_min_gpl`），不再搭配第二套影片引擎
- 預覽播放：用官方 `video_player`（Android 底層是 ExoPlayer）。FFmpeg 不負責在畫面上播放。預覽和匯出由不同工具產生，可能有細微差異，比對時要留意
- 節拍分析：伺服器端 madmom，伺服器用 FastAPI
- 架構四層：UI／邏輯／資料／媒體引擎，不改
- 時間軸資料：一份 JSON 陣列 `{file, start, end}`（`start`、`end` 是整數格數，1 格 = 1/60 秒），預覽和匯出都讀同一份；非破壞式，只存剪點，匯出時才真正處理影片

## 決定紀錄（日期、理由）
- 預覽用 `video_player`（ExoPlayer），剪輯匯出用 FFmpeg（2026-11-25）
- FFmpeg 套件用 `ffmpeg_kit_flutter_new_min_gpl`（原套件停止維護；個人維護，可能停更）（2026-11-25）
- 開發環境在 WSL；手機接 Windows，用 Windows 版 adb（2026-11-30）
- 拖動預覽用 FFmpeg 兩段式縮圖，不用 scrubbing mode；縮圖用 CPU 解碼（這支手機硬體解碼較慢）（2026-11-30）
- 轉場預覽用 FFmpeg 事先做轉場小檔，播放時「A → 小檔 → B」接著播（2026-11-30）
- 匯出用 FFmpeg `h264_mediacodec` 硬體編碼，x264 crf18 當備案；不用直接複製、混合剪、HEVC（2026-11-30）
- 剪點存成整數格數（1 格 = 1/60 秒），一律對齊格子，最短 1 格：避免小數誤差（2026-12-04）

## 已知限制（之後碰到再處理）
- 只測到 2 分半；影片更長時，縮圖會更久、更佔記憶體，可能要加縮圖快取。
- 硬體編碼在橫拍 60fps 的 SSIM 略低於 x264（0.979 對 0.984）；之後看得出差別就換回 x264 crf18。
- FFmpeg 套件是個人維護，可能停更。
- HDR／10-bit 錄的影片沒測過。
