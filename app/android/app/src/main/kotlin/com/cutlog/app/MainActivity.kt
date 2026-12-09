package com.cutlog.app

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // 讓 Flutter 叫得到 Android 原生的存相簿程式
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, MediaStoreSaver.CHANNEL)
            .setMethodCallHandler(MediaStoreSaver(applicationContext))
        // 手機實際怎麼拿（拍攝頁固定直向，要自己讀感應器）
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, PhoneOrientationStream.CHANNEL)
            .setStreamHandler(PhoneOrientationStream(applicationContext))
    }
}
