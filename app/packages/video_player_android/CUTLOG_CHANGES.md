# cutlog 對 video_player_android 2.13.0 的改動

原版：pub.dev 的 `video_player_android` 2.13.0。升級套件時，把下面這些重做一次。
目的：預覽音量放大到 200%（官方版在 Android 層把音量夾在 0～1；數據見 `docs/decisions.md`「預覽與剪點」）。

1. 新增 `android/src/main/kotlin/io/flutter/plugins/videoplayer/CutlogGain.kt`
   （`GainProcessor`：每個樣本乘倍數、約 20 ms 漸變；`CutlogGain`：登記每個播放器的處理器、建 `RenderersFactory`）。
2. `VideoPlayer.kt` 的 `setVolume`：值 ≥ 10 表示放大倍數（10＋倍數），交給 `CutlogGain.setGain`；其餘照舊（0～1）。
   不改 Pigeon 介面，Dart 端用 `VideoPlayerPlatform.instance.setVolume(playerId, 10 + 倍數)`。
3. `texture/TextureVideoPlayer.kt` 的 `create`：`ExoPlayer.Builder(context, CutlogGain.renderersFactory(...))`，
   建好後 `CutlogGain.register`。（platformview 版沒改：app 用 texture。）
4. 改了倍數約 450 ms 才聽得到（播放緩衝），所以每段要在打開時就設好。
