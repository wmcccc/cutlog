package com.cutlog.app

import android.annotation.TargetApi
import android.content.ContentResolver
import android.content.ContentUris
import android.content.ContentValues
import android.content.Context
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.util.Log
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.io.IOException
import java.util.concurrent.Executors

/** 用 MediaStore 把影片存進相簿（Android 10 以上）。 */
class MediaStoreSaver(private val context: Context) : MethodChannel.MethodCallHandler {
    companion object {
        const val CHANNEL = "cutlog/media_store"
        private const val TAG = "MediaStoreSaver"

        // 整個 app 共用一條背景線，工作一件一件做：
        // 畫面不會卡，清半成品時也不會刪到正在寫的那支。
        private val worker = Executors.newSingleThreadExecutor()
        private val mainThread = Handler(Looper.getMainLooper())
    }

    /** 失敗原因，加上「清掉半成品」有沒有也失敗（null 代表相簿沒有殘留）。 */
    private class SaveFailure(cause: Throwable, val cleanupFailure: String?) :
        Exception(cause)

    private class UnsupportedVersion :
        Exception("需要 Android 10 以上，這支手機是 API ${Build.VERSION.SDK_INT}")

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val album = call.argument<String>("album")
        when (call.method) {
            "saveVideo" -> {
                val path = call.argument<String>("path")
                run(result) {
                    requireNotNull(path) { "沒有給 path" }
                    requireNotNull(album) { "沒有給 album" }
                    if (Build.VERSION.SDK_INT < 29) throw UnsupportedVersion()
                    save(File(path), album)
                }
            }
            "removeLeftovers" -> run(result) {
                requireNotNull(album) { "沒有給 album" }
                // Android 9 以下不會用這個方法存檔，所以不會有半成品
                if (Build.VERSION.SDK_INT < 29) 0 else removeLeftovers(album)
            }
            // 實驗 R4 方法 2：回傳 app 的正式資料夾
            "filesDir" -> result.success(context.filesDir.absolutePath)
            else -> result.notImplemented()
        }
    }

    /** 在背景做事，結果或完整錯誤送回主執行緒。 */
    private fun run(result: MethodChannel.Result, work: () -> Any) {
        worker.execute {
            try {
                val value = work()
                mainThread.post { result.success(value) }
            } catch (e: Throwable) {
                val failure = e as? SaveFailure
                val cause = failure?.cause ?: e
                Log.e(TAG, "失敗", e)
                val details = mapOf(
                    "trace" to cause.stackTraceToString(),
                    "cleanupFailure" to failure?.cleanupFailure,
                )
                mainThread.post { result.error(errorCode(cause), cause.toString(), details) }
            }
        }
    }

    private fun errorCode(e: Throwable): String {
        val text = e.toString()
        return when {
            e is UnsupportedVersion -> "UNSUPPORTED_VERSION"
            e is SecurityException || "EACCES" in text -> "PERMISSION_DENIED"
            "ENOSPC" in text || "No space left" in text -> "NOT_ENOUGH_SPACE"
            else -> "UNEXPECTED"
        }
    }

    private fun relativePath(album: String) = "${Environment.DIRECTORY_MOVIES}/$album/"

    @TargetApi(29)
    private fun collection(): Uri =
        MediaStore.Video.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)

    /** 登記（標成還沒寫完）→ 複製 → 拿掉標記。回傳在相簿裡的位置。 */
    @TargetApi(29)
    private fun save(source: File, album: String): String {
        val resolver = context.contentResolver
        // 先打開原檔：讀不到就不用在相簿登記任何東西
        FileInputStream(source).use { input ->
            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, source.name)
                put(MediaStore.MediaColumns.MIME_TYPE, "video/mp4")
                put(MediaStore.MediaColumns.RELATIVE_PATH, relativePath(album))
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            }
            val uri = resolver.insert(collection(), values)
                ?: throw IOException("系統不給登記新影片（insert 回傳 null）")
            try {
                val output = resolver.openOutputStream(uri)
                    ?: throw IOException("打不開寫入通道：$uri")
                output.use { input.copyTo(it, 64 * 1024) }
                val done = ContentValues().apply {
                    put(MediaStore.MediaColumns.IS_PENDING, 0)
                }
                val rows = resolver.update(uri, done, null, null)
                if (rows != 1) throw IOException("拿不掉「還沒寫完」標記，更新了 $rows 筆：$uri")
            } catch (e: Throwable) {
                throw SaveFailure(e, discard(resolver, uri))
            }
            return location(resolver, uri)
        }
    }

    /** 刪掉寫失敗的那筆。成功回傳 null，失敗回傳完整原因。 */
    private fun discard(resolver: ContentResolver, uri: Uri): String? = try {
        val rows = resolver.delete(uri, null, null)
        if (rows == 1) null else "刪除了 $rows 筆（應該是 1 筆）：$uri"
    } catch (e: Throwable) {
        "$uri\n${e.stackTraceToString()}"
    }

    /**
     * 系統實際存的資料夾和檔名（同名時系統會改名）。
     * 走到這裡影片已經存好了，查不到名字不能當成存檔失敗（會害使用者重存一支），
     * 所以改回傳系統編號，原因記在日誌。
     */
    @TargetApi(29)
    private fun location(resolver: ContentResolver, uri: Uri): String {
        try {
            val columns = arrayOf(
                MediaStore.MediaColumns.RELATIVE_PATH,
                MediaStore.MediaColumns.DISPLAY_NAME,
            )
            resolver.query(uri, columns, null, null, null)?.use {
                if (it.moveToFirst()) return it.getString(0) + it.getString(1)
            }
            Log.e(TAG, "影片已存好，但查不到檔名：$uri")
        } catch (e: Exception) {
            Log.e(TAG, "影片已存好，但查檔名失敗：$uri", e)
        }
        return uri.toString()
    }

    /** 只刪：cutlog 自己建的、在這個相簿資料夾、還標著「還沒寫完」的。 */
    @TargetApi(29)
    private fun removeLeftovers(album: String): Int {
        val resolver = context.contentResolver
        val selection = "${MediaStore.MediaColumns.OWNER_PACKAGE_NAME} = ? AND " +
            "${MediaStore.MediaColumns.RELATIVE_PATH} = ? AND " +
            "${MediaStore.MediaColumns.IS_PENDING} = 1"
        val args = arrayOf(context.packageName, relativePath(album))
        val columns = arrayOf(MediaStore.MediaColumns._ID)

        // 系統預設會把「還沒寫完」的藏起來，要特別說也要查它們
        val cursor = if (Build.VERSION.SDK_INT >= 30) {
            val query = includePending().apply {
                putString(ContentResolver.QUERY_ARG_SQL_SELECTION, selection)
                putStringArray(ContentResolver.QUERY_ARG_SQL_SELECTION_ARGS, args)
            }
            resolver.query(collection(), columns, query, null)
        } else {
            @Suppress("DEPRECATION")
            resolver.query(
                MediaStore.setIncludePending(collection()), columns, selection, args, null,
            )
        } ?: throw IOException("查不到相簿內容（query 回傳 null）")

        val ids = cursor.use { generateSequence { if (it.moveToNext()) it.getLong(0) else null }.toList() }
        val failures = mutableListOf<String>()
        var removed = 0
        for (id in ids) {
            val uri = ContentUris.withAppendedId(collection(), id)
            try {
                val rows = if (Build.VERSION.SDK_INT >= 30) {
                    resolver.delete(uri, includePending())
                } else {
                    @Suppress("DEPRECATION")
                    resolver.delete(MediaStore.setIncludePending(uri), null, null)
                }
                if (rows == 1) removed++ else failures.add("刪除了 $rows 筆：$uri")
            } catch (e: Exception) {
                failures.add("$uri\n${e.stackTraceToString()}")
            }
        }
        if (failures.isNotEmpty()) {
            throw IOException(
                "清掉 $removed 個，${failures.size} 個清不掉：\n${failures.joinToString("\n")}",
            )
        }
        return removed
    }

    @TargetApi(30)
    private fun includePending() = Bundle().apply {
        putInt(MediaStore.QUERY_ARG_MATCH_PENDING, MediaStore.MATCH_INCLUDE)
    }
}
