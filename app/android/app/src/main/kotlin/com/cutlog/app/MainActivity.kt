package com.cutlog.app

import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var contentVideos: ContentVideos? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // 讓 Flutter 叫得到 Android 原生的存相簿程式
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, MediaStoreSaver.CHANNEL)
            .setMethodCallHandler(MediaStoreSaver(applicationContext))
        // 實驗 R3 方法 3：用相簿位置讀影片
        val videos = ContentVideos(this)
        contentVideos = videos
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, ContentVideos.CHANNEL)
            .setMethodCallHandler(videos)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (contentVideos?.onActivityResult(requestCode, resultCode, data) == true) return
        // 其他的（例如 image_picker）照原本的路走
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun onDestroy() {
        contentVideos?.abandonPick()
        super.onDestroy()
    }
}
