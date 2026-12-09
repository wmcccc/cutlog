package com.cutlog.app

import android.content.Context
import android.view.OrientationEventListener
import io.flutter.plugin.common.EventChannel

/**
 * 把手機實際的方向（感應器角度）一直送給 Flutter。
 *
 * 拍攝頁固定直向，畫面方向看不出手機怎麼拿，所以直接讀感應器。
 * 送的是 OrientationEventListener 的原始角度（0～359，平放時 -1），
 * 換成直拿／左轉／右轉／倒拿的規則寫在 Dart（lib/logic/phone_orientation.dart），電腦上測得到。
 * 相機套件 camera_android_camerax 自己也是用 OrientationEventListener。
 */
class PhoneOrientationStream(private val context: Context) : EventChannel.StreamHandler {
    companion object {
        const val CHANNEL = "cutlog/phone_orientation"
    }

    private var listener: OrientationEventListener? = null

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        listener?.disable()
        val next = object : OrientationEventListener(context) {
            private var last: Int? = null

            // 感應器的回報在主執行緒（在主執行緒註冊），可以直接送給 Flutter
            override fun onOrientationChanged(orientation: Int) {
                if (orientation == last) return
                last = orientation
                events.success(orientation)
            }
        }
        if (!next.canDetectOrientation()) {
            listener = null
            events.error(
                "no_sensor",
                "這支手機讀不到方向感應器（OrientationEventListener.canDetectOrientation() 是 false）",
                null,
            )
            return
        }
        listener = next
        next.enable()
    }

    override fun onCancel(arguments: Any?) {
        listener?.disable()
        listener = null
    }
}
