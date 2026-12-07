package com.cutlog.app

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // 讓 Flutter 叫得到 Android 原生的存相簿程式
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, MediaStoreSaver.CHANNEL)
            .setMethodCallHandler(MediaStoreSaver(applicationContext))
    }
}
