package app.notty.notty

import android.Manifest
import android.app.Activity
import android.content.ContentUris
import android.content.Intent
import android.content.pm.PackageManager
import android.database.Cursor
import android.graphics.Bitmap
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.provider.Settings
import android.util.Size
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.concurrent.Executors

/**
 * Photos and videos of the phone with all their albums, for the app's own
 * chooser: Android's shows a handful of albums only. And the phone's gallery
 * app itself, for those who want that one.
 */
class PhoneGallery(private val activity: Activity) {
    companion object {
        const val ASK = 7441
        const val APP = 7442
        private const val SAMSUNG = "com.sec.android.gallery3d"
    }

    private val lists = Executors.newSingleThreadExecutor()
    private val thumbs = Executors.newFixedThreadPool(3)
    private val copies = Executors.newSingleThreadExecutor()
    private var asked: MethodChannel.Result? = null
    private var chosen: MethodChannel.Result? = null
    private var inPlace = false

    /** Why the gallery app did not open. */
    private var why = ""
    private val resolver get() = activity.contentResolver

    /** Whether the call was one of the gallery's. */
    fun handle(call: MethodCall, result: MethodChannel.Result): Boolean {
        when (call.method) {
            "galleryAccess" -> result.success(access())
            "galleryAsk" -> ask(result)
            "gallerySettings" -> {
                try {
                    activity.startActivity(
                        Intent(
                            Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                            Uri.parse("package:${activity.packageName}"),
                        )
                    )
                    result.success(true)
                } catch (e: Exception) {
                    result.success(false)
                }
            }
            "galleryItems" -> {
                val images = call.argument<Boolean>("images") == true
                val videos = call.argument<Boolean>("videos") == true
                run(lists, result) { items(images, videos) }
            }
            "galleryThumb" -> {
                val uri = uriOf(call)
                val video = call.argument<Boolean>("video") == true
                val id = (call.argument<Number>("id") ?: 0).toLong()
                val side = call.argument<Int>("side") ?: 320
                run(thumbs, result) { thumb(uri, id, video, side) }
            }
            "galleryCopy" -> {
                val uri = uriOf(call)
                val name = call.argument<String>("name") ?: "file"
                run(copies, result) { copy(uri, name) }
            }
            "galleryWhy" -> result.success(why)
            "galleryApp" -> openApp(
                call.argument<Boolean>("images") == true,
                call.argument<Boolean>("videos") == true,
                call.argument<Boolean>("many") == true,
                call.argument<Boolean>("direct") == true,
                result,
            )
            else -> return false
        }
        return true
    }

    private fun run(
        on: java.util.concurrent.Executor,
        result: MethodChannel.Result,
        work: () -> Any?,
    ) {
        on.execute {
            val r = try {
                work()
            } catch (e: Throwable) {
                null
            }
            activity.runOnUiThread { result.success(r) }
        }
    }

    private fun has(p: String) =
        activity.checkSelfPermission(p) == PackageManager.PERMISSION_GRANTED

    /** "all", "some" (Android 14: only the photos picked for the app) or "none". */
    private fun access(): String = when {
        Build.VERSION.SDK_INT >= 30 && Environment.isExternalStorageManager() -> "all"
        Build.VERSION.SDK_INT >= 33 ->
            if (has(Manifest.permission.READ_MEDIA_IMAGES) && has(Manifest.permission.READ_MEDIA_VIDEO)) "all"
            else if (Build.VERSION.SDK_INT >= 34 && has("android.permission.READ_MEDIA_VISUAL_USER_SELECTED")) "some"
            else "none"
        has(Manifest.permission.READ_EXTERNAL_STORAGE) -> "all"
        else -> "none"
    }

    private fun ask(result: MethodChannel.Result) {
        asked?.success(access())
        asked = result
        val want = when {
            Build.VERSION.SDK_INT >= 34 -> arrayOf(
                Manifest.permission.READ_MEDIA_IMAGES,
                Manifest.permission.READ_MEDIA_VIDEO,
                "android.permission.READ_MEDIA_VISUAL_USER_SELECTED",
            )
            Build.VERSION.SDK_INT >= 33 -> arrayOf(
                Manifest.permission.READ_MEDIA_IMAGES,
                Manifest.permission.READ_MEDIA_VIDEO,
            )
            else -> arrayOf(Manifest.permission.READ_EXTERNAL_STORAGE)
        }
        activity.requestPermissions(want, ASK)
    }

    fun onPermissions(code: Int): Boolean {
        if (code != ASK) return false
        asked?.success(access())
        asked = null
        return true
    }

    private fun base(video: Boolean): Uri =
        if (video) MediaStore.Video.Media.EXTERNAL_CONTENT_URI
        else MediaStore.Images.Media.EXTERNAL_CONTENT_URI

    private fun uriOf(call: MethodCall): Uri = ContentUris.withAppendedId(
        base(call.argument<Boolean>("video") == true),
        (call.argument<Number>("id") ?: 0).toLong(),
    )

    /** Everything there is, the newest first, one list per item. */
    private fun items(images: Boolean, videos: Boolean): List<List<Any?>> {
        val out = ArrayList<List<Any?>>()
        if (images) read(false, out)
        if (videos) read(true, out)
        out.sortByDescending { it[5] as Long }
        return out
    }

    private fun read(video: Boolean, out: MutableList<List<Any?>>) {
        // The names of the columns are the same for photos and videos.
        val columns = mutableListOf(
            MediaStore.MediaColumns._ID,
            MediaStore.MediaColumns.DISPLAY_NAME,
            MediaStore.MediaColumns.SIZE,
            MediaStore.MediaColumns.DATE_MODIFIED,
            "datetaken",
            "bucket_id",
            "bucket_display_name",
            "_data",
        )
        if (video) columns.add("duration")
        if (Build.VERSION.SDK_INT >= 30) columns.add(MediaStore.MediaColumns.IS_FAVORITE)
        resolver.query(base(video), columns.toTypedArray(), null, null, null)?.use { c ->
            fun at(name: String) = c.getColumnIndex(name)
            val id = at(MediaStore.MediaColumns._ID)
            val name = at(MediaStore.MediaColumns.DISPLAY_NAME)
            val size = at(MediaStore.MediaColumns.SIZE)
            val changed = at(MediaStore.MediaColumns.DATE_MODIFIED)
            val taken = at("datetaken")
            val bucket = at("bucket_id")
            val album = at("bucket_display_name")
            val length = at("duration")
            val favorite = at("is_favorite")
            val path = at("_data")
            while (c.moveToNext()) {
                val shot = long(c, taken)
                out.add(
                    listOf(
                        c.getLong(id),
                        video,
                        text(c, name),
                        long(c, size),
                        long(c, length),
                        if (shot > 0) shot else long(c, changed) * 1000,
                        text(c, bucket),
                        text(c, album),
                        long(c, favorite) == 1L,
                        text(c, path),
                    )
                )
            }
        }
    }

    private fun long(c: Cursor, i: Int): Long = if (i < 0 || c.isNull(i)) 0L else c.getLong(i)

    private fun text(c: Cursor, i: Int): String = if (i < 0) "" else c.getString(i) ?: ""

    @Suppress("DEPRECATION")
    private fun thumb(uri: Uri, id: Long, video: Boolean, side: Int): ByteArray? {
        val b: Bitmap = (if (video) null else ownAvif(uri, side)) ?: (
            if (Build.VERSION.SDK_INT >= 29) resolver.loadThumbnail(uri, Size(side, side), null)
            else if (video) MediaStore.Video.Thumbnails.getThumbnail(
                resolver, id, MediaStore.Video.Thumbnails.MINI_KIND, null,
            )
            else MediaStore.Images.Thumbnails.getThumbnail(
                resolver, id, MediaStore.Images.Thumbnails.MINI_KIND, null,
            )
        ) ?: return null
        val out = ByteArrayOutputStream()
        b.compress(Bitmap.CompressFormat.JPEG, 85, out)
        b.recycle()
        return out.toByteArray()
    }

    /** An AVIF by our own decoder: of ten bits a colour the phone makes stripes. */
    private fun ownAvif(uri: Uri, side: Int): Bitmap? = try {
        val one = resolver.openInputStream(uri)?.use { i ->
            val head = ByteArray(256)
            var n = 0
            while (n < head.size) {
                val r = i.read(head, n, head.size - n)
                if (r < 0) break
                n += r
            }
            n > 16 && Avif.isOne(head.copyOf(n))
        } ?: false
        val whole = if (one) resolver.openInputStream(uri)?.use { Avif.read(it.readBytes()) } else null
        whole?.let {
            val k = side.toFloat() / maxOf(it.width, it.height)
            if (k >= 1f) it else Bitmap.createScaledBitmap(
                it, maxOf(1, Math.round(it.width * k)), maxOf(1, Math.round(it.height * k)), true,
            ).also { s -> if (s !== it) it.recycle() }
        }
    } catch (e: Exception) {
        null
    } catch (e: OutOfMemoryError) {
        null
    }

    /** A copy to take into the notebook, under the file's own name. */
    /** Where the file itself lies, if it can be read there: no copy is needed. */
    private fun lying(uri: Uri): String? = try {
        resolver.query(uri, arrayOf("_data"), null, null, null)?.use { c ->
            if (c.moveToFirst()) c.getString(0) else null
        }?.takeIf {
            val f = File(it)
            it.startsWith("/storage/") && f.length() > 0 && f.inputStream().use { i -> i.read() } >= 0
        }
    } catch (e: Exception) {
        null
    }

    private fun copy(uri: Uri, name: String): String? {
        val top = File(activity.cacheDir, "gallery_pick")
        // Only empty ones go: files still waiting stay.
        top.listFiles()?.forEach { it.delete() }
        val dir = File(top, "${System.nanoTime()}").apply { mkdirs() }
        val out = File(dir, name.replace('/', '_').ifBlank { "file" })
        try {
            val input = resolver.openInputStream(uri) ?: return null
            input.use { i -> out.outputStream().use { i.copyTo(it) } }
            MainActivity.dateOf(activity, uri)?.let { out.setLastModified(it) }
            return out.path
        } catch (e: Exception) {
            out.delete()
            dir.delete()
            return null
        }
    }

    /** The gallery app; null in the answer: there is none that can. */
    private fun openApp(
        images: Boolean, videos: Boolean, many: Boolean, direct: Boolean, result: MethodChannel.Result,
    ) {
        chosen?.success(emptyList<String>())
        chosen = result
        inPlace = direct
        val type = if (images) "image/*" else "video/*"
        fun Intent.asked() = apply {
            if (images && videos) putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("image/*", "video/*"))
            putExtra(Intent.EXTRA_ALLOW_MULTIPLE, many)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        fun pick() = Intent(Intent.ACTION_PICK).setDataAndType(base(!images), type).asked()
        // Asked for one kind, Samsung's gallery shows that kind alone: for
        // both the type is open, and the two are named beside it.
        fun both(action: String) = Intent(action).setType("*/*").asked()
            .putExtra("CONTENT_TYPE", arrayOf("image/*", "video/*"))
        // Galleries differ in which of the ways they answer to.
        val ways = (if (images && videos) listOf(
            both(Intent.ACTION_GET_CONTENT).addCategory(Intent.CATEGORY_OPENABLE),
            both(Intent.ACTION_GET_CONTENT),
            both(Intent.ACTION_PICK),
        ) else emptyList()) + listOf(
            pick(),
            Intent(Intent.ACTION_PICK).setType(type).asked(),
            Intent(Intent.ACTION_PICK).setType("vnd.android.cursor.dir/" + if (images) "image" else "video").asked(),
            Intent(Intent.ACTION_GET_CONTENT).addCategory(Intent.CATEGORY_OPENABLE).setType(type).asked(),
            Intent(Intent.ACTION_GET_CONTENT).setType(type).asked(),
        )
        why = ""
        val said = LinkedHashSet<String>()
        for (i in ways.map { it.setPackage(SAMSUNG) } + pick()) {
            try {
                @Suppress("DEPRECATION")
                activity.startActivityForResult(i, APP)
                return
            } catch (e: Exception) {
                said.add(e.javaClass.simpleName + if (e is SecurityException) ": ${e.message}" else "")
            }
        }
        why = said.joinToString("; ")
        chosen = null
        result.success(null)
    }

    fun onResult(code: Int, ok: Boolean, data: Intent?): Boolean {
        if (code != APP) return false
        val result = chosen ?: return true
        chosen = null
        val uris = LinkedHashSet<Uri>()
        if (ok && data != null) {
            data.clipData?.let { c -> for (i in 0 until c.itemCount) c.getItemAt(i).uri?.let { uris.add(it) } }
            if (uris.isEmpty()) data.data?.let { uris.add(it) }
        }
        val direct = inPlace
        run(copies, result) {
            uris.mapNotNull { uri ->
                var name = ""
                try {
                    resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
                        if (c.moveToFirst()) name = c.getString(0) ?: ""
                    }
                } catch (e: Exception) {
                }
                (if (direct) lying(uri) else null) ?: copy(uri, name.ifBlank { "file" })
            }
        }
        return true
    }
}
