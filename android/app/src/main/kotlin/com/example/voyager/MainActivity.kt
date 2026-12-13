package com.example.voyager

import android.app.Activity
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Intent
import android.os.Build
import android.provider.OpenableColumns
import android.os.PersistableBundle
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.TimeZone

class MainActivity : FlutterActivity() {
    // The backup export's save (see settings_page.dart): the file it copies,
    // and who hears where it went, while the system's save dialog is up.
    private var savePath: String? = null
    private var saveResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Saves a file the app wrote where the user picks, copied as a
        // stream: a backup handed over as bytes ran the app out of memory.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "voyager/save_document")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "save" -> {
                        if (saveResult != null) {
                            result.error("busy", "A save is already open", null)
                            return@setMethodCallHandler
                        }
                        savePath = call.argument<String>("path")
                        saveResult = result
                        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = call.argument<String>("mimeType")
                            putExtra(Intent.EXTRA_TITLE, call.argument<String>("name"))
                        }
                        startActivityForResult(intent, SAVE_DOCUMENT_REQUEST)
                    }
                    else -> result.notImplemented()
                }
            }
        // Secure Notes' clipboard (see secure_clipboard.dart).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "voyager/secure_clipboard")
            .setMethodCallHandler { call, result ->
                val clipboard = getSystemService(ClipboardManager::class.java)
                when (call.method) {
                    "copy" -> {
                        val clip = ClipData.newPlainText("", call.arguments as String)
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                            // ClipDescription.EXTRA_IS_SENSITIVE (API 33); keyboards
                            // read the same key below it.
                            clip.description.extras = PersistableBundle().apply {
                                putBoolean("android.content.extra.IS_SENSITIVE", true)
                            }
                        }
                        clipboard.setPrimaryClip(clip)
                        result.success(null)
                    }
                    "clear" -> {
                        // Needs no focus, unlike reading the clipboard.
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                            clipboard.clearPrimaryClip()
                        } else {
                            clipboard.setPrimaryClip(ClipData.newPlainText("", ""))
                        }
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        // This device's zone, which reminders are scheduled in so they keep
        // their wall-clock time (see reminder_os_notifier.dart).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "voyager/timezone")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "localZone" -> result.success(TimeZone.getDefault().id)
                    else -> result.notImplemented()
                }
            }
        // Back at the app's root while a sync runs (see
        // sync_foreground_service.dart): leaves the app without closing it.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "voyager/background")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "moveToBack" -> {
                        moveTaskToBack(true)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        // While the vault is unlocked, its photos and notes stay out of
        // screenshots and the recent-apps thumbnail (see secure_window.dart).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "voyager/secure_window")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "set" -> {
                        if (call.arguments as Boolean) {
                            window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                        } else {
                            window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                        }
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    @Deprecated("FlutterActivity is no ComponentActivity, so no result API")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != SAVE_DOCUMENT_REQUEST) return
        val result = saveResult ?: return
        val path = savePath
        saveResult = null
        savePath = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null || path == null) {
            result.success(null)
            return
        }
        // Off the main thread: a large backup takes a while to copy.
        Thread {
            try {
                contentResolver.openOutputStream(uri, "w")!!.use { out ->
                    File(path).inputStream().use { it.copyTo(out) }
                }
                val name = contentResolver.query(
                    uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null,
                )?.use { if (it.moveToFirst()) it.getString(0) else null }
                runOnUiThread { result.success(name ?: uri.toString()) }
            } catch (e: Exception) {
                runOnUiThread { result.error("save_failed", e.toString(), null) }
            }
        }.start()
    }

    companion object {
        private const val SAVE_DOCUMENT_REQUEST = 0x5a7e
    }
}
