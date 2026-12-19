package com.cutlog.app

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.media.ExifInterface
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.system.Os
import android.util.Log
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.FileInputStream
import java.io.FileNotFoundException
import java.io.InputStream
import java.util.concurrent.Executors

/** 選相簿裡的影片、記住它的位置（content URI）和讀取權限。 */
class ContentVideos(
    private val activity: Activity,
    private val channel: MethodChannel,
) : MethodChannel.MethodCallHandler {
    companion object {
        const val CHANNEL = "cutlog/content_videos"
        private const val TAG = "ContentVideos"
        private const val PICK_REQUEST = 7301
        private const val FONT_REQUEST = 7302

        // 字型檔一次整個讀進記憶體，太大的不收（思源黑體一種字重約 5.6 MB）
        private const val MAX_FONT_BYTES = 100L * 1024 * 1024

        // 打開檔案可能很久（例如影片在雲端），不能卡住畫面
        private val worker = Executors.newCachedThreadPool()
        private val mainThread = Handler(Looper.getMainLooper())
    }

    /** 正在開著相簿、還沒回覆的那一次。 */
    private var picking: MethodChannel.Result? = null

    /** 正在開著檔案挑選畫面（選字型）、還沒回覆的那一次。 */
    private var pickingFont: MethodChannel.Result? = null

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "pick" -> pick(result)
            "pickFont" -> pickFont(result)
            "displayName" -> run(result) { displayName(uriOf(call)) }
            "readBytes" -> run(result) { readBytes(uriOf(call)) }
            "take" -> run(result) {
                activity.contentResolver.takePersistableUriPermission(
                    uriOf(call),
                    Intent.FLAG_GRANT_READ_URI_PERMISSION,
                )
                null
            }
            "release" -> run(result) {
                val uri = uriOf(call)
                // 對沒保留過的位置呼叫 release 會丟 SecurityException
                if (activity.contentResolver.persistedUriPermissions.any { it.uri == uri }) {
                    activity.contentResolver.releasePersistableUriPermission(
                        uri,
                        Intent.FLAG_GRANT_READ_URI_PERMISSION,
                    )
                }
                null
            }
            "persisted" -> run(result) {
                activity.contentResolver.persistedUriPermissions.map { it.uri.toString() }
            }
            "mimeType" -> run(result) { activity.contentResolver.getType(uriOf(call)) }
            "stat" -> run(result) {
                val uri = uriOf(call)
                val file = activity.contentResolver.openFileDescriptor(uri, "r")
                    ?: throw FileNotFoundException("系統打不開：$uri")
                file.use {
                    val stat = Os.fstat(it.fileDescriptor)
                    mapOf("size" to stat.st_size, "modified" to stat.st_mtime)
                }
            }
            "exifTime" -> run(result) { exifTime(call.argument<String>("uri")) }
            else -> result.notImplemented()
        }
    }

    /**
     * 照片 EXIF 的拍攝時間原文和時區（沒記就是 null）。位置可以是相簿位置或檔案路徑。
     * 先看 DateTimeOriginal（按快門的時間），沒有才用 DateTime（檔案修改時間）。
     * 時區（OffsetTime*）要 Android 12 以上才讀得到，讀不到就是 null，Dart 端照原樣顯示。
     */
    private fun exifTime(path: String?): Map<String, String?> {
        requireNotNull(path) { "沒有給 uri" }
        val stream: InputStream =
            if (path.startsWith("content://")) {
                activity.contentResolver.openInputStream(Uri.parse(path))
                    ?: throw FileNotFoundException("系統打不開：$path")
            } else {
                FileInputStream(path)
            }
        val fromExif = stream.use {
            val exif = ExifInterface(it)
            val original = exif.getAttribute("DateTimeOriginal")
            if (original != null) {
                mapOf(
                    "dateTime" to original,
                    "offset" to exif.getAttribute("OffsetTimeOriginal"),
                )
            } else {
                mapOf(
                    "dateTime" to exif.getAttribute("DateTime"),
                    "offset" to exif.getAttribute("OffsetTime"),
                )
            }
        }
        if (fromExif["dateTime"] != null || !path.startsWith("content://")) return fromExif
        // 系統選片器給的檔案已拿掉 EXIF（2026-12-18 手機實測 DateTimeOriginal、DateTime 都是 null），
        // 拍攝時間改問選片器的 DATE_TAKEN（毫秒，UTC）。
        val taken = dateTaken(Uri.parse(path)) ?: return fromExif
        val fmt = java.text.SimpleDateFormat("yyyy:MM:dd HH:mm:ss", java.util.Locale.US)
        fmt.timeZone = java.util.TimeZone.getTimeZone("UTC")
        return mapOf("dateTime" to fmt.format(java.util.Date(taken)), "offset" to "+00:00")
    }

    /** 選片器位置的 DATE_TAKEN（"datetaken"，毫秒）；沒記或查不到欄位就是 null。 */
    private fun dateTaken(uri: Uri): Long? {
        val cursor = activity.contentResolver.query(uri, arrayOf("datetaken"), null, null, null)
            ?: return null
        cursor.use {
            if (!it.moveToFirst() || it.isNull(0)) return null
            val ms = it.getLong(0)
            return if (ms > 0) ms else null
        }
    }

    /** 檔案的顯示名稱（含副檔名）；系統沒給就是 null。 */
    private fun displayName(uri: Uri): String? =
        activity.contentResolver.query(
            uri,
            arrayOf(OpenableColumns.DISPLAY_NAME),
            null,
            null,
            null,
        )?.use { if (it.moveToFirst()) it.getString(0) else null }

    /** 把整個檔案讀進來（字型用）；超過 [MAX_FONT_BYTES] 或打不開就丟錯。 */
    private fun readBytes(uri: Uri): ByteArray {
        val input = activity.contentResolver.openInputStream(uri)
            ?: throw FileNotFoundException("系統打不開：$uri")
        input.use {
            val out = java.io.ByteArrayOutputStream()
            val buffer = ByteArray(64 * 1024)
            while (true) {
                val n = it.read(buffer)
                if (n < 0) break
                if (out.size() + n > MAX_FONT_BYTES) {
                    throw java.io.IOException("檔案超過 ${MAX_FONT_BYTES / 1024 / 1024} MB，不是一般的字型檔：$uri")
                }
                out.write(buffer, 0, n)
            }
            return out.toByteArray()
        }
    }

    /** 開檔案挑選畫面選一個字型檔，回傳位置；按取消是 null。 */
    private fun pickFont(result: MethodChannel.Result) {
        if (pickingFont != null) {
            result.error("BUSY", "檔案挑選畫面已經開著了", null)
            return
        }
        // 字型檔的類型各家寫法不一（font/ttf、application/octet-stream…），所以不限類型
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT)
            .addCategory(Intent.CATEGORY_OPENABLE)
            .setType("*/*")
            .addFlags(
                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                    Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION,
            )
        pickingFont = result
        try {
            activity.startActivityForResult(intent, FONT_REQUEST)
        } catch (e: Exception) {
            pickingFont = null
            fail(result, e)
        }
    }

    private fun uriOf(call: MethodCall): Uri =
        Uri.parse(requireNotNull(call.argument<String>("uri")) { "沒有給 uri" })

    private fun pick(result: MethodChannel.Result) {
        if (picking != null) {
            result.error("BUSY", "相簿已經開著了", null)
            return
        }
        // Android 13 起用系統照片挑選工具，更舊的用系統檔案挑選畫面
        val intent = if (Build.VERSION.SDK_INT >= 33) {
            Intent(MediaStore.ACTION_PICK_IMAGES)
        } else {
            Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE)
        }
        // 照片和影片一起列（2026-12-08）；類型之後用 mimeType 問系統
        val types = arrayOf("image/*", "video/*")
        if (Build.VERSION.SDK_INT >= 33) {
            // 不設 type：選圖工具預設就是照片和影片都列
            intent.putExtra(Intent.EXTRA_MIME_TYPES, types)
        } else {
            intent.type = "*/*"
            intent.putExtra(Intent.EXTRA_MIME_TYPES, types)
        }
        picking = result
        try {
            activity.startActivityForResult(intent, PICK_REQUEST)
        } catch (e: Exception) {
            picking = null
            fail(result, e)
        }
    }

    /** 是選片的結果就處理掉並回傳 true。 */
    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode == FONT_REQUEST) {
            val fontResult = pickingFont ?: run {
                Log.w(TAG, "收到選字型的結果，但沒有人在等（結果碼 $resultCode）：$data")
                return true
            }
            pickingFont = null
            val fontUri = data?.data
            when {
                resultCode == Activity.RESULT_CANCELED -> fontResult.success(null)
                resultCode == Activity.RESULT_OK && fontUri != null ->
                    fontResult.success(fontUri.toString())
                else -> fontResult.error("PICK", "選字型沒有拿到檔案（結果碼 $resultCode，$data）", null)
            }
            return true
        }
        if (requestCode != PICK_REQUEST) return false
        val result = picking ?: run {
            // 選片途中畫面被系統收掉過：等結果的那一份已經不在了。
            // 按取消的話沒有東西不見，不用吵使用者
            Log.w(TAG, "收到選片結果，但沒有人在等（結果碼 $resultCode）：$data")
            if (resultCode != Activity.RESULT_CANCELED) channel.invokeMethod("pickLost", null)
            return true
        }
        picking = null
        val uri = data?.data
        when {
            resultCode == Activity.RESULT_CANCELED -> result.success(null)
            resultCode == Activity.RESULT_OK && uri != null -> result.success(uri.toString())
            else -> result.error("PICK", "選片沒有拿到影片（結果碼 $resultCode，$data）", null)
        }
        return true
    }

    private fun run(result: MethodChannel.Result, work: () -> Any?) {
        worker.execute {
            try {
                val value = work()
                mainThread.post { result.success(value) }
            } catch (e: Exception) {
                mainThread.post { fail(result, e) }
            }
        }
    }

    private fun fail(result: MethodChannel.Result, e: Exception) {
        result.error(e.javaClass.simpleName, Log.getStackTraceString(e), null)
    }
}
