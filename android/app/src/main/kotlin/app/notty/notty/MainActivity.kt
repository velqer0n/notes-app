package app.notty.notty

import android.content.ContentValues
import android.content.Intent
import android.net.Uri
import android.provider.OpenableColumns
import android.media.MediaScannerConnection
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.provider.MediaStore
import android.view.WindowManager
import java.io.File
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

// FlutterFragmentActivity is required by local_auth (fingerprint).
class MainActivity : FlutterFragmentActivity() {
    private var channel: MethodChannel? = null

    /** What another app shared and Flutter hasn't picked up yet. */
    private var pendingShare: Map<String, Any?>? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        // Secure by default until the app says otherwise: nothing leaks into
        // screenshots or the recent-apps preview before the vault is unlocked.
        window.setFlags(WindowManager.LayoutParams.FLAG_SECURE, WindowManager.LayoutParams.FLAG_SECURE)
        super.onCreate(savedInstanceState)
        if (savedInstanceState == null) readShare(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (readShare(intent)) channel?.invokeMethod("sharedArrived", null)
    }

    /** Copies shared text and files (into the cache) while access lasts. */
    private fun readShare(intent: Intent?): Boolean {
        if (intent == null) return false
        val action = intent.action
        if (action != Intent.ACTION_SEND && action != Intent.ACTION_SEND_MULTIPLE) return false
        val uris = mutableListOf<Uri>()
        @Suppress("DEPRECATION")
        if (action == Intent.ACTION_SEND) {
            (intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM))?.let { uris.add(it) }
        } else {
            intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM)?.let { uris.addAll(it) }
        }
        val dir = File(cacheDir, "shared").apply { mkdirs() }
        val files = mutableListOf<Map<String, String>>()
        for (uri in uris) {
            try {
                var name = "file"
                contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
                    if (c.moveToFirst()) name = c.getString(0) ?: name
                }
                val mime = contentResolver.getType(uri) ?: intent.type ?: "application/octet-stream"
                val out = File(dir, "${System.nanoTime()}_${name.replace('/', '_')}")
                contentResolver.openInputStream(uri)?.use { input ->
                    out.outputStream().use { input.copyTo(it) }
                }
                files.add(mapOf("path" to out.path, "name" to name, "mime" to mime))
            } catch (e: Exception) {
            }
        }
        val text = intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString()
        val subject = intent.getStringExtra(Intent.EXTRA_SUBJECT)
        if (files.isEmpty() && text.isNullOrBlank()) return false
        pendingShare = mapOf("text" to (text ?: ""), "subject" to (subject ?: ""), "files" to files)
        // Handled: don't read it again when the activity is recreated.
        intent.action = null
        return true
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "notty/window")
        channel!!.setMethodCallHandler { call, result ->
                if (call.method == "setSecure") {
                    if (call.arguments == true) {
                        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                    } else {
                        window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                    }
                    result.success(null)
                } else if (call.method == "takeShared") {
                    result.success(pendingShare)
                    pendingShare = null
                } else if (call.method == "saveToPublic") {
                    try {
                        result.success(
                            saveToPublic(
                                call.argument<String>("path")!!,
                                call.argument<String>("name")!!,
                                call.argument<String>("mime")!!,
                                call.argument<Boolean>("image") == true,
                            )
                        )
                    } catch (e: Exception) {
                        result.error("save", e.message, null)
                    }
                } else {
                    result.notImplemented()
                }
            }
    }

    /** Copies a file into Pictures/Notty or Download/Notty; returns the place. */
    private fun saveToPublic(path: String, name: String, mime: String, image: Boolean): String {
        val src = File(path)
        val top = if (image) Environment.DIRECTORY_PICTURES else Environment.DIRECTORY_DOWNLOADS
        val label = if (image) "Галерея › Notty" else "Загрузки › Notty"
        if (Build.VERSION.SDK_INT >= 29) {
            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, name)
                put(MediaStore.MediaColumns.MIME_TYPE, mime)
                put(MediaStore.MediaColumns.RELATIVE_PATH, "$top/Notty")
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            }
            val collection = if (image)
                MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
            else
                MediaStore.Downloads.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
            val uri = contentResolver.insert(collection, values)
                ?: throw IllegalStateException("insert failed")
            contentResolver.openOutputStream(uri).use { out ->
                src.inputStream().use { it.copyTo(out!!) }
            }
            values.clear()
            values.put(MediaStore.MediaColumns.IS_PENDING, 0)
            contentResolver.update(uri, values, null, null)
        } else {
            @Suppress("DEPRECATION")
            val dir = File(Environment.getExternalStoragePublicDirectory(top), "Notty")
            dir.mkdirs()
            var out = File(dir, name)
            var i = 1
            while (out.exists()) {
                out = File(dir, "${out.nameWithoutExtension.substringBeforeLast(" (")} (${i++}).${out.extension}")
            }
            src.copyTo(out)
            MediaScannerConnection.scanFile(this, arrayOf(out.path), arrayOf(mime), null)
        }
        return label
    }
}
