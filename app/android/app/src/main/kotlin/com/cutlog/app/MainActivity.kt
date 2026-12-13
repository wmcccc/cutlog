package com.cutlog.app

import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var contentVideos: ContentVideos? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // 讓 Flutter 叫得到 Android 原生的存相簿程式
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, MediaStoreSaver.CHANNEL)
            .setMethodCallHandler(MediaStoreSaver(applicationContext))
        // 匯入影片：開系統選片器、保留相簿原檔的讀取權限
        val videosChannel =
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, ContentVideos.CHANNEL)
        val videos = ContentVideos(this, videosChannel)
        contentVideos = videos
        videosChannel.setMethodCallHandler(videos)
        // 整條播放時讓別的 app 的音樂暫停
        val focusChannel =
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, AudioFocus.CHANNEL)
        focusChannel.setMethodCallHandler(AudioFocus(applicationContext, focusChannel))
        // 手機實際怎麼拿（拍攝頁固定直向，要自己讀感應器）
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, PhoneOrientationStream.CHANNEL)
            .setStreamHandler(PhoneOrientationStream(applicationContext))
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (contentVideos?.onActivityResult(requestCode, resultCode, data) == true) return
        super.onActivityResult(requestCode, resultCode, data)
    }
}
