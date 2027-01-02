package app.notty.notty

import java.lang.ref.WeakReference
import android.content.Context
import android.content.ContentValues
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.media.ExifInterface
import android.media.MediaMetadataRetriever
import android.content.Intent
import android.net.Uri
import android.provider.OpenableColumns
import android.media.MediaScannerConnection
import android.os.Build
import android.os.Bundle
import android.os.ParcelFileDescriptor
import android.os.Environment
import android.provider.CalendarContract
import android.provider.MediaStore
import android.view.WindowManager
import java.io.File
import com.ryanheise.audioservice.AudioServiceFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

// Audio keeps playing with the screen off and shows its controls in the
// notification shade (audio_service); a FragmentActivity, as local_auth needs.
class MainActivity : AudioServiceFragmentActivity() {
    companion object {
        /** What the app asked for last, kept for as long as it runs. */
        private var secure = true

        /** Since when Flutter has been starting; 0: its first screen came. */
        private var startingSince = 0L
        private const val TOO_LONG = 25_000L

        /** What another app shared and Flutter hasn't picked up yet. */
        private var pendingShare: Map<String, Any?>? = null
        private var running: WeakReference<MainActivity>? = null

        /** Given over by [OpenActivity]: the app asks for it when it starts. */
        fun arrived(share: Map<String, Any?>) {
            pendingShare = share
            running?.get()?.channel?.invokeMethod("sharedArrived", null)
        }

        /** A copy in the cache, made while access lasts. */
        fun copyIn(context: Context, uri: Uri, type: String?): Map<String, String>? {
            val dir = File(context.cacheDir, "shared").apply { mkdirs() }
            var name = uri.lastPathSegment?.substringAfterLast('/') ?: "file"
            context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
                if (c.moveToFirst()) name = c.getString(0) ?: name
            }
            val mime = context.contentResolver.getType(uri) ?: type ?: "application/octet-stream"
            val out = File(dir, "${System.nanoTime()}_${name.replace('/', '_')}")
            val input = context.contentResolver.openInputStream(uri) ?: return null
            try {
                input.use { i -> out.outputStream().use { i.copyTo(it) } }
            } catch (e: Exception) {
                out.delete()
                throw e
            }
            dateOf(context, uri)?.let { out.setLastModified(it) }
            return mapOf("path" to out.path, "name" to name, "mime" to mime)
        }

        /** When what [uri] points at was made; null when nobody says. */
        fun dateOf(context: Context, uri: Uri): Long? {
            fun ask(column: String): Long = try {
                context.contentResolver.query(uri, arrayOf(column), null, null, null)?.use { c ->
                    if (c.moveToFirst() && !c.isNull(0)) c.getLong(0) else 0L
                } ?: 0L
            } catch (e: Exception) {
                0L
            }
            return listOf(ask("datetaken"), ask("last_modified"), ask("date_modified") * 1000)
                .firstOrNull { it > 0 }
        }
    }

    private var channel: MethodChannel? = null
    private val sound by lazy { SoundTools(applicationContext) }
    private val videoParts = VideoParts()
    private val video by lazy { VideoTools(applicationContext) }
    private val gallery by lazy { PhoneGallery(this) }
    private val light by lazy { LightPage(applicationContext) }
    private val crypt = FileCrypt()
    private val boxes = ArchiveTools()
    private val small by lazy { VideoTools(applicationContext) }

    override fun onCreate(savedInstanceState: Bundle?) {
        // Secure by default until the app says otherwise: nothing leaks into
        // screenshots or the recent-apps preview before the vault is unlocked.
        // Android may make the window anew while the app itself goes on
        // running: then what it said last holds.
        if (secure) {
            window.setFlags(WindowManager.LayoutParams.FLAG_SECURE, WindowManager.LayoutParams.FLAG_SECURE)
        }
        super.onCreate(savedInstanceState)
        if (savedInstanceState == null) readShare(intent)
    }

    private val watch = android.os.Handler(android.os.Looper.getMainLooper())

    override fun onResume() {
        super.onResume()
        watch.postDelayed(::lookAtStart, TOO_LONG)
    }

    override fun onPause() {
        watch.removeCallbacksAndMessages(null)
        super.onPause()
    }

    /** An empty window instead of the app: started anew, once in ten minutes
     *  at most. */
    private fun lookAtStart() {
        val since = startingSince
        if (since == 0L) return
        val left = TOO_LONG - (android.os.SystemClock.elapsedRealtime() - since)
        if (left > 0) {
            watch.postDelayed(::lookAtStart, left)
            return
        }
        val kept = getSharedPreferences("start", MODE_PRIVATE)
        val now = System.currentTimeMillis()
        if (now - kept.getLong("again", 0) in 0..600_000) return
        kept.edit().putLong("again", now).commit()
        android.util.Log.w("notty", "the first screen never came: again")
        restart()
    }

    private fun restart() {
        val i = packageManager.getLaunchIntentForPackage(packageName) ?: return
        startActivity(Intent.makeRestartActivityTask(i.component))
        Runtime.getRuntime().exit(0)
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (gallery.onResult(requestCode, resultCode == RESULT_OK, data)) return
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        if (gallery.onPermissions(requestCode)) return
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        readShare(intent)
    }

    /**
     * Copies shared text and files (into the cache) while access lasts. In a
     * thread of its own: a film on the UI thread froze the app.
     */
    private fun readShare(intent: Intent?) {
        if (intent == null) return
        val action = intent.action
        if (action != Intent.ACTION_SEND && action != Intent.ACTION_SEND_MULTIPLE) return
        val uris = mutableListOf<Uri>()
        @Suppress("DEPRECATION")
        if (action == Intent.ACTION_SEND) {
            (intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM))?.let { uris.add(it) }
        } else {
            intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM)?.let { uris.addAll(it) }
        }
        val type = intent.type
        val text = intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString()
        val subject = intent.getStringExtra(Intent.EXTRA_SUBJECT)
        // Handled: don't read it again when the activity is recreated.
        intent.action = null
        if (uris.isEmpty()) {
            if (!text.isNullOrBlank()) shared(text, subject, emptyList())
            return
        }
        val app = applicationContext
        val main = android.os.Handler(mainLooper)
        fun say(words: String) = android.widget.Toast.makeText(app, words, android.widget.Toast.LENGTH_LONG).show()
        val slow = Runnable { say("Беру файлы, подождите…") }
        main.postDelayed(slow, 1500)
        Thread {
            val files = mutableListOf<Map<String, String>>()
            var lost = 0
            var full = false
            for (uri in uris) {
                try {
                    copyIn(app, uri, type)?.let { files.add(it) } ?: lost++
                } catch (e: Exception) {
                    lost++
                    full = full || noRoom(e)
                }
            }
            main.post {
                main.removeCallbacks(slow)
                if (lost > 0) {
                    say(
                        if (full) "Не хватает места: не взято файлов $lost. Большой файл добавьте из заметки: «Файл» → «Переместить»"
                        else "Не удалось взять файлов: $lost"
                    )
                }
                if (files.isNotEmpty() || !text.isNullOrBlank()) shared(text, subject, files)
            }
        }.start()
    }

    private fun shared(text: String?, subject: String?, files: List<Map<String, String>>) =
        arrived(mapOf("text" to (text ?: ""), "subject" to (subject ?: ""), "files" to files))

    private fun noRoom(e: Throwable): Boolean =
        generateSequence(e) { it.cause }.any { it.message?.contains("ENOSPC") == true }

    /** A page is being read: the volume buttons turn it. */
    private var volumeKeys = false

    override fun dispatchKeyEvent(event: android.view.KeyEvent): Boolean {
        val up = event.keyCode == android.view.KeyEvent.KEYCODE_VOLUME_UP
        if (!volumeKeys || !up && event.keyCode != android.view.KeyEvent.KEYCODE_VOLUME_DOWN) {
            return super.dispatchKeyEvent(event)
        }
        if (event.action == android.view.KeyEvent.ACTION_DOWN) channel?.invokeMethod("volume", up)
        return true
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "notty/window")
        running = WeakReference(this)
        channel!!.setMethodCallHandler { call, result ->
                if (call.method.startsWith("gallery") && gallery.handle(call, result)) {
                    // Answered there.
                } else if (call.method.startsWith("light") && light.handle(call, result)) {
                    // Its page answers.
                } else if (call.method.startsWith("crypt") && crypt.handle(call, result)) {
                    // Its threads answer.
                } else if (call.method.startsWith("box") && boxes.handle(call, result)) {
                    // Its threads answer.
                } else if (call.method == "setSecure") {
                    secure = call.arguments == true
                    if (call.arguments == true) {
                        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                    } else {
                        window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                    }
                    result.success(null)
                } else if (call.method == "copiedAt") {
                    // Only the time: the words are not read here.
                    val clip = getSystemService(CLIPBOARD_SERVICE) as android.content.ClipboardManager
                    val about = clip.primaryClipDescription
                    result.success(
                        if (about != null && Build.VERSION.SDK_INT >= 26) about.timestamp else null
                    )
                } else if (call.method == "addCalendarEvent") {
                    // The calendar's own "new event" screen, filled in: no
                    // calendar permission, the person saves it there.
                    val start = (call.argument<Number>("start") ?: 0).toLong()
                    val allDay = call.argument<Boolean>("allDay") == true
                    val i = Intent(Intent.ACTION_INSERT)
                        .setData(CalendarContract.Events.CONTENT_URI)
                        .putExtra(CalendarContract.Events.TITLE, call.argument<String>("title") ?: "")
                        .putExtra(CalendarContract.Events.DESCRIPTION, call.argument<String>("description") ?: "")
                        .putExtra(CalendarContract.EXTRA_EVENT_BEGIN_TIME, start)
                        .putExtra(CalendarContract.EXTRA_EVENT_END_TIME, start + if (allDay) 86400000L else 1800000L)
                        .putExtra(CalendarContract.EXTRA_EVENT_ALL_DAY, allDay)
                    if (call.argument<Boolean>("weekly") == true) {
                        i.putExtra(CalendarContract.Events.RRULE, "FREQ=WEEKLY")
                    }
                    try {
                        startActivity(i)
                        result.success(true)
                    } catch (e: Exception) {
                        result.success(false)
                    }
                } else if (call.method == "videoFrame") {
                    // The frame on screen of a paused video, as a JPEG file.
                    Thread {
                        val r = MediaMetadataRetriever()
                        try {
                            r.setDataSource(call.argument<String>("path")!!)
                            val us = (call.argument<Number>("ms") ?: 0).toLong() * 1000
                            val bmp = if (call.argument<Boolean>("player") == true) video.played(call.argument<String>("path")!!, us / 1000)
                                else video.frame(r, call.argument<String>("path")!!, us, true)
                            val out = File(call.argument<String>("out")!!)
                            if (bmp == null) {
                                runOnUiThread { result.success(false) }
                            } else {
                                // A preview is asked for small, a kept frame whole.
                                val side = (call.argument<Number>("side") ?: 0).toInt()
                                val k = side.toFloat() / maxOf(bmp.width, bmp.height)
                                val pic = if (side == 0 || k >= 1f) bmp else Bitmap.createScaledBitmap(
                                    bmp, maxOf(1, (bmp.width * k).toInt()), maxOf(1, (bmp.height * k).toInt()), true)
                                out.outputStream().use {
                                    pic.compress(Bitmap.CompressFormat.JPEG, if (side == 0) 92 else 82, it)
                                }
                                runOnUiThread { result.success(true) }
                            }
                        } catch (e: Throwable) {
                            runOnUiThread { result.success(false) }
                        } finally {
                            r.release()
                        }
                    }.start()
                } else if (call.method == "setWallpaper") {
                    // which: 1 home screen, 2 lock screen, 3 both.
                    Thread {
                        try {
                            val wm = android.app.WallpaperManager.getInstance(this)
                            val which = (call.argument<Number>("which") ?: 3).toInt()
                            File(call.argument<String>("path")!!).inputStream().use {
                                wm.setStream(it, null, true, which)
                            }
                            runOnUiThread { result.success(true) }
                        } catch (e: Exception) {
                            runOnUiThread { result.success(false) }
                        }
                    }.start()
                } else if (call.method == "soundDecode" || call.method == "soundEncode") {
                    Thread {
                        val path = call.argument<String>("path")!!
                        val out = call.argument<String>("out")!!
                        val r: Any? = if (call.method == "soundDecode") sound.decode(path, out)
                            else sound.encode(
                                path, out, call.argument<Int>("rate")!!, call.argument<Int>("bits")!!,
                                call.argument<Int>("channels") ?: 2,
                            )
                        runOnUiThread { result.success(r) }
                    }.start()
                } else if (call.method == "soundStop") {
                    sound.stop = true
                    result.success(true)
                } else if (call.method == "pcmStart") {
                    result.success(sound.start(call.argument<Int>("rate")!!))
                } else if (call.method == "pcmWrite") {
                    sound.write(call.argument<ByteArray>("data")!!) {
                        runOnUiThread { result.success(true) }
                    }
                } else if (call.method == "pcmHead") {
                    result.success(sound.head())
                } else if (call.method == "pcmStop") {
                    sound.close()
                    result.success(true)
                } else if (call.method == "ringtone") {
                    Thread {
                        val ok = sound.ringtone(
                            call.argument<String>("path")!!, call.argument<String>("name")!!,
                        )
                        runOnUiThread { result.success(ok) }
                    }.start()
                } else if (call.method == "videoInfo" || call.method == "videoStrip") {
                    Thread {
                        val path = call.argument<String>("path")!!
                        val r: Any? = if (call.method == "videoInfo") video.info(path)
                            else video.strip(
                                path, call.argument<List<Int>>("ms")!!,
                                call.argument<Int>("height")!!, call.argument<String>("dir")!!,
                            )
                        runOnUiThread { result.success(r) }
                    }.start()
                } else if (call.method == "videoMake") {
                    video.make(call.argument("spec")!!, call.argument<String>("out")!!) { result.success(it) }
                } else if (call.method == "videoReverse") {
                    video.reverse(
                        call.argument<String>("path")!!,
                        call.argument<Number>("from")!!.toLong(), call.argument<Number>("to")!!.toLong(),
                        call.argument<Int>("side")!!, call.argument<Int>("bits")!!,
                        call.argument<String>("out")!!,
                    ) { result.success(it) }
                } else if (call.method == "videoProgress") {
                    result.success(video.progress())
                } else if (call.method == "videoSmall") {
                    // Apart from the editor's: both may be at work.
                    small.small(
                        call.argument<String>("path")!!, call.argument<Int>("side")!!,
                        call.argument<Int>("bits")!!, call.argument<Boolean>("sound") == true,
                        (call.argument<Number>("from") ?: 0).toLong(), (call.argument<Number>("to") ?: 0).toLong(),
                        call.argument<String>("out")!!,
                    ) { result.success(it) }
                } else if (call.method == "videoSmallProgress") {
                    result.success(small.progress())
                } else if (call.method == "videoSmallStop") {
                    small.stop()
                    result.success(true)
                } else if (call.method == "clipText") {
                    // A copied link may lie there as an address and not as
                    // words, and not always in the first place.
                    val clip = getSystemService(CLIPBOARD_SERVICE) as android.content.ClipboardManager
                    val said = try {
                        clip.primaryClip?.let { c ->
                            (0 until c.itemCount).firstNotNullOfOrNull { n ->
                                val i = c.getItemAt(n)
                                val u = i.uri?.toString()
                                i.text?.toString()?.takeIf { it.isNotBlank() }
                                    ?: u?.takeIf { it.startsWith("http") }
                                    ?: i.htmlText?.let { h ->
                                        android.text.Html.fromHtml(h, 0).toString().takeIf { it.isNotBlank() }
                                    }
                            }
                        }
                    } catch (e: Exception) {
                        null
                    }
                    result.success(said)
                } else if (call.method == "clipKind") {
                    // Only what kind it is: nothing is read here.
                    val clip = getSystemService(CLIPBOARD_SERVICE) as android.content.ClipboardManager
                    val about = clip.primaryClipDescription
                    result.success(
                        when {
                            about == null -> null
                            about.hasMimeType("image/*") -> "image"
                            about.hasMimeType("text/*") -> "text"
                            else -> null
                        }
                    )
                } else if (call.method == "clipImage") {
                    val clip = getSystemService(CLIPBOARD_SERVICE) as android.content.ClipboardManager
                    val uri = clip.primaryClip?.let { c ->
                        (0 until c.itemCount).firstNotNullOfOrNull { c.getItemAt(it).uri }
                    }
                    Thread {
                        val path = try {
                            uri?.let { u ->
                                val ext = android.webkit.MimeTypeMap.getSingleton()
                                    .getExtensionFromMimeType(contentResolver.getType(u)) ?: "png"
                                val f = File(cacheDir, "copied_${System.currentTimeMillis()}.$ext")
                                contentResolver.openInputStream(u)?.use { i ->
                                    f.outputStream().use { o -> i.copyTo(o) }
                                    f.path
                                }
                            }
                        } catch (e: Exception) {
                            null
                        }
                        runOnUiThread { result.success(path) }
                    }.start()
                } else if (call.method == "videoStop") {
                    video.stop()
                    result.success(true)
                } else if (call.method == "videoPartsPlan" || call.method == "videoPart" || call.method == "videoJoin") {
                    Thread {
                        val r: Any = when (call.method) {
                            "videoPartsPlan" -> videoParts.plan(
                                call.argument<String>("path")!!,
                                call.argument<Number>("limit")!!.toLong(),
                            )
                            "videoPart" -> videoParts.make(
                                call.argument<String>("path")!!,
                                call.argument<String>("out")!!,
                                call.argument<Number>("from")!!.toLong(),
                                call.argument<Number>("to")!!.toLong(),
                                call.argument<Boolean>("last") == true,
                            )
                            else -> videoParts.join(
                                call.argument<List<String>>("paths")!!,
                                call.argument<String>("out")!!,
                            )
                        }
                        runOnUiThread { result.success(r) }
                    }.start()
                } else if (call.method == "videoPartsDone") {
                    result.success(videoParts.done)
                } else if (call.method == "videoPartsStop") {
                    videoParts.stop()
                    result.success(true)
                } else if (call.method == "videoAudio" || call.method == "videoCut") {
                    // Copies tracks as they are (no re-encoding: quick, no
                    // loss): the sound alone as .m4a, or a piece of the video.
                    val audioOnly = call.method == "videoAudio"
                    val from = (call.argument<Number>("fromMs")?.toLong() ?: 0L) * 1000
                    val to = call.argument<Number>("toMs")?.toLong()?.times(1000)
                    Thread {
                        val r = remux(
                            call.argument<String>("path")!!,
                            call.argument<String>("out")!!,
                            audioOnly, from, to,
                        )
                        runOnUiThread { result.success(r) }
                    }.start()
                } else if (call.method == "setBrightness") {
                    // Only this window; null gives it back to the phone.
                    val v = call.argument<Double>("value")
                    val lp = window.attributes
                    lp.screenBrightness = v?.toFloat()
                        ?: android.view.WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
                    window.attributes = lp
                    result.success(true)
                } else if (call.method == "battery") {
                    val b = getSystemService(BATTERY_SERVICE) as android.os.BatteryManager
                    val p = b.getIntProperty(android.os.BatteryManager.BATTERY_PROPERTY_CAPACITY)
                    result.success(if (p in 0..100) p else null)
                } else if (call.method == "volumeKeys") {
                    volumeKeys = call.argument<Boolean>("on") == true
                    result.success(true)
                } else if (call.method == "keepScreenOn") {
                    val flag = android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
                    if (call.argument<Boolean>("on") == true) window.addFlags(flag)
                    else window.clearFlags(flag)
                    result.success(true)
                } else if (call.method == "underCutout") {
                    // By default Android keeps a full-screen window off the
                    // cutout: it shrank and grew with every tap on a page.
                    if (Build.VERSION.SDK_INT >= 28) {
                        val p = window.attributes
                        p.layoutInDisplayCutoutMode =
                            if (call.argument<Boolean>("on") == true)
                                android.view.WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
                            else android.view.WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_DEFAULT
                        window.attributes = p
                    }
                    result.success(true)
                } else if (call.method == "apkInfo") {
                    val path = call.argument<String>("path")!!
                    Thread {
                        val r = try {
                            ApkFiles.info(applicationContext, path)
                        } catch (e: Throwable) {
                            null
                        }
                        runOnUiThread { result.success(r) }
                    }.start()
                } else if (call.method == "startIs") {
                    startingSince = if (call.arguments == "starting") android.os.SystemClock.elapsedRealtime() else 0
                    result.success(null)
                } else if (call.method == "restart") {
                    result.success(null)
                    restart()
                } else if (call.method == "openFile") {
                    result.success(OpenFile.run(this, call.argument<String>("path")!!))
                } else if (call.method == "abis") {
                    result.success(Build.SUPPORTED_ABIS.toList())
                } else if (call.method == "installParts") {
                    val paths = call.argument<List<String>>("paths")!!
                    Thread {
                        // It may answer twice when Android changes its mind.
                        val said = java.util.concurrent.atomic.AtomicBoolean()
                        val done = { r: String ->
                            if (said.compareAndSet(false, true)) runOnUiThread { result.success(r) }
                        }
                        try {
                            AppInstall.run(this, paths, done)
                        } catch (e: Throwable) {
                            done(e.message ?: e.javaClass.simpleName)
                        }
                    }.start()
                } else if (call.method == "gameData") {
                    val id = call.argument<String>("id")!!
                    val paths = call.argument<List<String>>("paths")!!
                    Thread {
                        val ok = AppInstall.data(id, paths)
                        runOnUiThread { result.success(ok) }
                    }.start()
                } else if (call.method == "openApp") {
                    val i = packageManager.getLaunchIntentForPackage(call.argument<String>("id")!!)
                    if (i != null) startActivity(i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    result.success(i != null)
                } else if (call.method == "apkPath") {
                    // The installed APK, byte for byte as it was installed:
                    // an update patch is made against it.
                    result.success(applicationInfo.sourceDir)
                } else if (call.method == "getBrightness") {
                    val v = window.attributes.screenBrightness
                    result.success(
                        if (v >= 0) v.toDouble() else try {
                            android.provider.Settings.System.getInt(
                                contentResolver,
                                android.provider.Settings.System.SCREEN_BRIGHTNESS,
                            ) / 255.0
                        } catch (e: Exception) { 0.5 }
                    )
                } else if (call.method == "enterPip") {
                    if (android.os.Build.VERSION.SDK_INT >= 26) {
                        val w = call.argument<Int>("w") ?: 16
                        val h = call.argument<Int>("h") ?: 9
                        // Android allows 2.39:1 at the widest.
                        val ratio = android.util.Rational(w, h)
                        val clamped = when {
                            ratio.toFloat() > 2.39f -> android.util.Rational(239, 100)
                            ratio.toFloat() < 1 / 2.39f -> android.util.Rational(100, 239)
                            else -> ratio
                        }
                        val ok = try {
                            enterPictureInPictureMode(
                                android.app.PictureInPictureParams.Builder()
                                    .setAspectRatio(clamped).build()
                            )
                        } catch (e: Exception) { false }
                        result.success(ok)
                    } else {
                        result.success(false)
                    }
                } else if (call.method == "openUri") {
                    // A picked file read where it lies (a pack of gigabytes
                    // is not copied): its descriptor, as a path Dart opens.
                    try {
                        val uri = Uri.parse(call.argument<String>("uri")!!)
                        val pfd = contentResolver.openFileDescriptor(uri, "r")!!
                        val size = pfd.statSize
                        val fd = pfd.detachFd()
                        result.success(mapOf("path" to "/proc/self/fd/$fd", "fd" to fd, "size" to size))
                    } catch (e: Exception) {
                        result.success(null)
                    }
                } else if (call.method == "closeFd") {
                    try {
                        ParcelFileDescriptor.adoptFd(call.argument<Int>("fd")!!).close()
                    } catch (e: Exception) {
                    }
                    result.success(null)
                } else if (call.method == "copyUri") {
                    // When it cannot be read in place (a cloud provider):
                    // a copy, off the UI thread.
                    Thread {
                        val ok = try {
                            val uri = Uri.parse(call.argument<String>("uri")!!)
                            val out = File(call.argument<String>("out")!!)
                            contentResolver.openInputStream(uri)!!.use { input ->
                                out.outputStream().use { input.copyTo(it, 1 shl 16) }
                            }
                            true
                        } catch (e: Exception) {
                            false
                        }
                        runOnUiThread { result.success(ok) }
                    }.start()
                } else if (call.method == "canReadPhone") {
                    result.success(canReadPhone())
                } else if (call.method == "askReadPhone") {
                    askReadPhone(result)
                } else if (call.method == "imagePart") {
                    // A strip of a manhwa is taller than the screen's chip can
                    // draw: Flutter would shrink it, so it comes in pieces.
                    val data = call.argument<ByteArray>("data")!!
                    val top = call.argument<Int>("top")!!
                    val rows = call.argument<Int>("height")!!
                    pictures.execute {
                        val r = try {
                            imagePart(data, top, rows)
                        } catch (e: Throwable) {
                            null
                        }
                        runOnUiThread { result.success(r) }
                    }
                } else if (call.method == "avif") {
                    val data = call.arguments as ByteArray
                    pictures.execute {
                        val r = try {
                            Avif.moving(data) ?: Avif.bmp(data)
                        } catch (e: Throwable) {
                            null
                        }
                        runOnUiThread { result.success(r) }
                    }
                } else if (call.method == "avifSpoiled") {
                    val data = call.arguments as ByteArray
                    pictures.execute {
                        val r = try {
                            Avif.spoiled(data)
                        } catch (e: Throwable) {
                            false
                        }
                        runOnUiThread { result.success(r) }
                    }
                } else if (call.method == "joinRows") {
                    pictures.execute {
                        val r = try {
                            joinRows(
                                call.argument<List<Map<String, Any>>>("parts")!!,
                                call.argument<Int>("width")!!,
                                call.argument<Int>("height")!!,
                                call.argument<String>("out")!!,
                                call.argument<Int>("quality")!!,
                            )
                        } catch (e: Throwable) {
                            false
                        }
                        runOnUiThread { result.success(r) }
                    }
                } else if (call.method == "charging") {
                    val m = getSystemService(Context.BATTERY_SERVICE) as android.os.BatteryManager
                    result.success(m.isCharging)
                } else if (call.method == "stayAwake") {
                    awake(call.arguments == true)
                    result.success(null)
                } else if (call.method == "freeSpace") {
                    result.success(filesDir.usableSpace)
                } else if (call.method == "clearPickerCache") {
                    // Copies the file picker left behind (a pack picked
                    // before, gigabytes).
                    Thread {
                        try {
                            File(cacheDir, "file_picker").deleteRecursively()
                            File(cacheDir, "gallery_pick").deleteRecursively()
                        } catch (e: Exception) {
                        }
                        runOnUiThread { result.success(null) }
                    }.start()
                } else if (call.method == "takeShared") {
                    result.success(pendingShare)
                    pendingShare = null
                } else if (call.method == "saveToPublic") {
                    // A film takes its time: not on the UI thread.
                    Thread {
                        val answer: () -> Unit = try {
                            val r = saveToPublic(
                                call.argument<String>("path")!!,
                                call.argument<String>("name")!!,
                                call.argument<String>("mime")!!,
                                call.argument<Boolean>("image") == true,
                                call.argument<ByteArray>("key"),
                                call.argument<Number>("at")?.toLong(),
                            );
                            { result.success(r) }
                        } catch (e: Exception) {
                            { result.error("save", if (noRoom(e)) "на телефоне не хватает места" else e.toString(), null) }
                        }
                        runOnUiThread(answer)
                    }.start()
                } else if (call.method == "cutPhoto") {
                    val data = call.argument<ByteArray>("data")!!
                    val crop = call.argument<List<Double>>("crop")!!
                    val turns = call.argument<Int>("turns") ?: 0
                    val flip = call.argument<Boolean>("flip") ?: false
                    Thread {
                        val r = try {
                            cutPhoto(data, crop, turns, flip)
                        } catch (e: Throwable) {
                            null
                        }
                        runOnUiThread { result.success(r) }
                    }.start()
                } else if (call.method == "compressImage") {
                    val path = call.argument<String>("path")!!
                    val maxSide = call.argument<Int>("maxSide") ?: 2048
                    val quality = call.argument<Int>("quality") ?: 80
                    // Decoding a big photo takes a moment: not on the UI thread.
                    Thread {
                        val r = try {
                            compressImage(path, maxSide, quality)
                        } catch (e: Throwable) {
                            path
                        }
                        runOnUiThread { result.success(r) }
                    }.start()
                } else if (call.method == "openSaved") {
                    try {
                        val uri = Uri.parse(call.argument<String>("uri")!!)
                        val mime = call.argument<String>("mime")
                        val view = Intent(Intent.ACTION_VIEW).apply {
                            setDataAndType(uri, mime)
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        startActivity(Intent.createChooser(view, null))
                        result.success(true)
                    } catch (e: Exception) {
                        result.success(false)
                    }
                } else {
                    result.notImplemented()
                }
            }
    }

    /** A piece of a photo with every pixel as it was, turned by quarters only.
     *  Null for a kind that is not read by pieces. */
    private fun cutPhoto(data: ByteArray, crop: List<Double>, turns: Int, flip: Boolean): String? {
        fun at(i: Int) = if (i < data.size) data[i].toInt() and 255 else 0
        val jpeg = at(0) == 0xff && at(1) == 0xd8
        val png = at(0) == 0x89 && at(1) == 0x50
        val webp = at(0) == 0x52 && at(1) == 0x49 && at(8) == 0x57 && at(9) == 0x45
        if (!jpeg && !png && !webp) return null
        // How the file itself asks to be turned, then how it was asked for.
        val m = Matrix()
        val how = try {
            ExifInterface(data.inputStream())
                .getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)
        } catch (e: Exception) {
            0
        }
        if (how == 2 || how == 5 || how == 7 || how == 4) m.postScale(-1f, 1f)
        when (how) {
            3, 4 -> m.postRotate(180f)
            5 -> m.postRotate(270f)
            6 -> m.postRotate(90f)
            7 -> m.postRotate(90f)
            8 -> m.postRotate(270f)
        }
        m.postRotate(90f * turns)
        if (flip) m.postScale(-1f, 1f)
        @Suppress("DEPRECATION")
        val whole = android.graphics.BitmapRegionDecoder.newInstance(data, 0, data.size, false) ?: return null
        val w = whole.width
        val h = whole.height
        // The turned photo's corner goes to zero; the piece back in the file.
        val all = android.graphics.RectF(0f, 0f, w.toFloat(), h.toFloat())
        m.mapRect(all)
        val place = Matrix(m).apply { postTranslate(-all.left, -all.top) }
        val piece = android.graphics.RectF(
            Math.round(crop[0] * all.width()).toFloat(), Math.round(crop[1] * all.height()).toFloat(),
            Math.round(crop[2] * all.width()).toFloat(), Math.round(crop[3] * all.height()).toFloat(),
        )
        val back = Matrix()
        if (!place.invert(back)) return null
        back.mapRect(piece)
        val r = android.graphics.Rect(
            Math.round(piece.left).coerceIn(0, w - 1), Math.round(piece.top).coerceIn(0, h - 1), 0, 0,
        )
        r.right = Math.round(piece.right).coerceIn(r.left + 1, w)
        r.bottom = Math.round(piece.bottom).coerceIn(r.top + 1, h)
        var bmp = whole.decodeRegion(r, BitmapFactory.Options().apply {
            inPreferredConfig = Bitmap.Config.ARGB_8888
        }) ?: return null
        whole.recycle()
        if (!m.isIdentity) bmp = Bitmap.createBitmap(bmp, 0, 0, bmp.width, bmp.height, m, false)
        val dir = File(cacheDir, "c_${System.nanoTime()}").apply { mkdirs() }
        // WebP holds no side longer than this.
        val small = Build.VERSION.SDK_INT >= 30 && maxOf(bmp.width, bmp.height) <= 16383
        val out = File(dir, if (small) "photo.webp" else "photo.png")
        val ok = out.outputStream().use {
            if (small) bmp.compress(Bitmap.CompressFormat.WEBP_LOSSLESS, 40, it)
            else bmp.compress(Bitmap.CompressFormat.PNG, 100, it)
        }
        bmp.recycle()
        if (ok) return out.path
        dir.deleteRecursively()
        return null
    }

    private val pictures = java.util.concurrent.Executors.newFixedThreadPool(2)

    /** The last tall AVIF, whole: its pieces are asked for one after another. */
    private var tall: Pair<Int, Bitmap>? = null

    @Synchronized
    private fun avifPart(data: ByteArray, top: Int, rows: Int): Map<String, Any>? {
        val key = data.contentHashCode()
        val b = tall?.takeIf { it.first == key }?.second ?: run {
            tall?.second?.recycle()
            tall = null
            (Avif.read(data) ?: return null).also { tall = key to it }
        }
        val h = minOf(b.height - top, rows)
        if (h <= 0) return null
        val whole = java.nio.ByteBuffer.allocate(b.width * h * 4)
        if (top == 0 && h == b.height && b.rowBytes == b.width * 4) {
            b.copyPixelsToBuffer(whole)
        } else {
            val part = Bitmap.createBitmap(b.width, h, Bitmap.Config.ARGB_8888)
            android.graphics.Canvas(part).drawBitmap(b, 0f, -top.toFloat(), null)
            part.copyPixelsToBuffer(whole)
            part.recycle()
        }
        if (top + h >= b.height) {
            tall = null
            b.recycle()
        }
        return mapOf("rgba" to whole.array(), "width" to b.width, "height" to h)
    }

    /**
     * One tall picture of pieces lying one under another, written to [out].
     * A piece: its picture, the rows taken of it, and the height they get.
     */
    private fun joinRows(parts: List<Map<String, Any>>, width: Int, height: Int, out: String, quality: Int): Boolean {
        val whole = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        try {
            val canvas = android.graphics.Canvas(whole)
            canvas.drawColor(android.graphics.Color.WHITE)
            val paint = android.graphics.Paint(android.graphics.Paint.FILTER_BITMAP_FLAG)
            var y = 0
            for (p in parts) {
                val data = p["data"] as ByteArray
                val top = p["top"] as Int
                val rows = p["rows"] as Int
                val tall = p["height"] as Int
                val to = android.graphics.Rect(0, y, width, y + tall)
                if (Avif.isOne(data)) {
                    val b = Avif.read(data) ?: return false
                    canvas.drawBitmap(b, android.graphics.Rect(0, top, b.width, top + rows), to, paint)
                    b.recycle()
                } else {
                    @Suppress("DEPRECATION")
                    val d = android.graphics.BitmapRegionDecoder.newInstance(data, 0, data.size, false) ?: return false
                    try {
                        // Two thousand rows at a time: a page lies in memory once.
                        var done = 0
                        while (done < rows) {
                            val n = minOf(2000, rows - done)
                            val b = d.decodeRegion(android.graphics.Rect(0, top + done, d.width, top + done + n), null)
                                ?: return false
                            val a = y + (done.toLong() * tall / rows).toInt()
                            val z = y + ((done + n).toLong() * tall / rows).toInt()
                            canvas.drawBitmap(b, null, android.graphics.Rect(0, a, width, z), paint)
                            b.recycle()
                            done += n
                        }
                    } finally {
                        d.recycle()
                    }
                }
                y += tall
            }
            return File(out).outputStream().use { whole.compress(Bitmap.CompressFormat.JPEG, quality, it) }
        } finally {
            whole.recycle()
        }
    }

    private fun imagePart(data: ByteArray, top: Int, rows: Int): Map<String, Any>? {
        if (Avif.isOne(data)) return avifPart(data, top, rows)
        @Suppress("DEPRECATION")
        val d = android.graphics.BitmapRegionDecoder.newInstance(data, 0, data.size, false) ?: return null
        try {
            val area = android.graphics.Rect(0, top, d.width, minOf(d.height, top + rows))
            if (area.height() <= 0) return null
            val o = BitmapFactory.Options().apply { inPreferredConfig = Bitmap.Config.ARGB_8888 }
            val b = d.decodeRegion(area, o) ?: return null
            val out = java.nio.ByteBuffer.allocate(b.width * b.height * 4)
            // Rows without padding, whatever the bitmap has.
            if (b.rowBytes == b.width * 4) {
                b.copyPixelsToBuffer(out)
            } else {
                val whole = Bitmap.createBitmap(b.width, b.height, Bitmap.Config.ARGB_8888)
                android.graphics.Canvas(whole).drawBitmap(b, 0f, 0f, null)
                whole.copyPixelsToBuffer(out)
                whole.recycle()
            }
            val r = mapOf("rgba" to out.array(), "width" to b.width, "height" to b.height)
            b.recycle()
            return r
        } finally {
            d.recycle()
        }
    }

    private val wake by lazy {
        (getSystemService(Context.POWER_SERVICE) as android.os.PowerManager)
            .newWakeLock(android.os.PowerManager.PARTIAL_WAKE_LOCK, "notty:work")
            .apply { setReferenceCounted(false) }
    }

    /** Long work goes on with the screen off; let go by itself if forgotten. */
    private fun awake(on: Boolean) {
        try {
            if (on) wake.acquire(10 * 60 * 1000L) else if (wake.isHeld) wake.release()
        } catch (e: Exception) {
        }
    }

    /** Folders of the phone: all files (Android 11+), the storage permission before it. */
    private fun canReadPhone(): Boolean =
        if (Build.VERSION.SDK_INT >= 30) Environment.isExternalStorageManager()
        else checkSelfPermission(android.Manifest.permission.READ_EXTERNAL_STORAGE) ==
            android.content.pm.PackageManager.PERMISSION_GRANTED

    private fun askReadPhone(result: MethodChannel.Result) {
        try {
            if (Build.VERSION.SDK_INT >= 30) {
                val own = Intent(
                    android.provider.Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION,
                    Uri.parse("package:$packageName"),
                )
                try {
                    startActivity(own)
                } catch (e: Exception) {
                    startActivity(Intent(android.provider.Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION))
                }
            } else {
                requestPermissions(
                    arrayOf(
                        android.Manifest.permission.READ_EXTERNAL_STORAGE,
                        android.Manifest.permission.WRITE_EXTERNAL_STORAGE,
                    ),
                    7431,
                )
            }
            result.success(true)
        } catch (e: Exception) {
            result.success(false)
        }
    }

    /** What the file really is, by its first bytes (names may lack an extension). */
    private fun sniffImage(f: File): Pair<String, String>? {
        val b = ByteArray(12)
        val n = f.inputStream().use { it.read(b) }
        if (n < 4) return null
        fun at(i: Int, vararg v: Int) = v.withIndex().all { (k, x) -> (b[i + k].toInt() and 0xFF) == x }
        return when {
            at(0, 0xFF, 0xD8, 0xFF) -> "image/jpeg" to "jpg"
            at(0, 0x89, 0x50, 0x4E, 0x47) -> "image/png" to "png"
            at(0, 0x47, 0x49, 0x46) -> "image/gif" to "gif"
            n >= 12 && at(0, 0x52, 0x49, 0x46, 0x46) && at(8, 0x57, 0x45, 0x42, 0x50) -> "image/webp" to "webp"
            at(0, 0x42, 0x4D) -> "image/bmp" to "bmp"
            Avif.isOne(f) -> "image/avif" to "avif"
            n >= 12 && at(4, 0x66, 0x74, 0x79, 0x70) -> "image/heic" to "heic"
            else -> null
        }
    }

    /**
     * Copies a file into Pictures/Notty (pictures) or Download/Notty.
     * Returns "place\nuri\nmime\nname".
     */
    private fun saveToPublic(
        path: String, name0: String, mime0: String, image0: Boolean, key: ByteArray?, at: Long?,
    ): String {
        val src = File(path)
        val write: (java.io.OutputStream) -> Unit = { o ->
            if (key != null) crypt.pour(src, key, o) else src.inputStream().use { it.copyTo(o) }
        }
        if (!src.exists() || src.length() == 0L) throw IllegalStateException("файл пуст")
        var name = name0.ifBlank { "notty" }
        var mime = mime0
        var image = image0
        // With a [key] it is one of the vault, and no picture.
        if (key == null && (image || mime.startsWith("image/") || mime == "application/octet-stream")) {
            val sniffed = sniffImage(src)
            if (sniffed != null) {
                mime = sniffed.first
                image = true
                if (!name.lowercase().endsWith(".${sniffed.second}") &&
                    !(sniffed.second == "jpg" && name.lowercase().endsWith(".jpeg"))) {
                    name = "${name.substringBeforeLast('.', name)}.${sniffed.second}"
                }
            } else if (!mime.startsWith("image/")) {
                image = false
            }
        }
        if (Build.VERSION.SDK_INT >= 29) {
            return try {
                insertMedia(write, name, mime, image, at)
            } catch (e: Exception) {
                if (!image) throw e
                insertMedia(write, name, mime, false, at)
            }
        }
        val top = if (image) Environment.DIRECTORY_PICTURES else Environment.DIRECTORY_DOWNLOADS
        @Suppress("DEPRECATION")
        val dir = File(Environment.getExternalStoragePublicDirectory(top), "Notty")
        dir.mkdirs()
        var out = File(dir, name)
        var i = 1
        while (out.exists()) {
            out = File(dir, "${File(name).nameWithoutExtension} ($i).${File(name).extension}")
            i++
        }
        try {
            out.outputStream().use(write)
        } catch (e: Exception) {
            out.delete()
            throw e
        }
        if (at != null) out.setLastModified(at)
        MediaScannerConnection.scanFile(this, arrayOf(out.path), arrayOf(mime), null)
        val place = if (image) "Галерея, альбом «Notty» (Pictures/Notty)" else "Файлы › Загрузки › Notty (Download/Notty)"
        return "$place\n${Uri.fromFile(out)}\n$mime\n${out.name}"
    }

    /**
     * Gives a saved file the time it had. The gallery sorts by the time the
     * phone's list holds, so the list looks at the file again after.
     */
    private fun redate(uri: Uri, mime: String, at: Long) {
        try {
            val path = contentResolver.query(uri, arrayOf("_data"), null, null, null)?.use { c ->
                if (c.moveToFirst()) c.getString(0) else null
            } ?: return
            if (!File(path).setLastModified(at)) return
            val seen = java.util.concurrent.CountDownLatch(1)
            MediaScannerConnection.scanFile(this, arrayOf(path), arrayOf(mime)) { _, _ -> seen.countDown() }
            seen.await(3, java.util.concurrent.TimeUnit.SECONDS)
        } catch (e: Exception) {
            // The file is saved, only its date is today's.
        }
    }

    private fun insertMedia(write: (java.io.OutputStream) -> Unit, name: String, mime: String, image: Boolean, at: Long?): String {
        val top = if (image) Environment.DIRECTORY_PICTURES else Environment.DIRECTORY_DOWNLOADS
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, name)
            put(MediaStore.MediaColumns.MIME_TYPE, mime)
            put(MediaStore.MediaColumns.RELATIVE_PATH, "$top/Notty")
            put(MediaStore.MediaColumns.IS_PENDING, 1)
            if (at != null) put(MediaStore.MediaColumns.DATE_TAKEN, at)
        }
        val collection = if (image)
            MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        else
            MediaStore.Downloads.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        val uri = contentResolver.insert(collection, values)
            ?: throw IllegalStateException("MediaStore insert failed")
        try {
            val out = contentResolver.openOutputStream(uri)
                ?: throw IllegalStateException("no output stream")
            out.use(write)
            values.clear()
            values.put(MediaStore.MediaColumns.IS_PENDING, 0)
            contentResolver.update(uri, values, null, null)
        } catch (e: Exception) {
            contentResolver.delete(uri, null, null)
            throw e
        }
        var shown = name
        contentResolver.query(uri, arrayOf(MediaStore.MediaColumns.DISPLAY_NAME), null, null, null)?.use { c ->
            if (c.moveToFirst()) shown = c.getString(0) ?: name
        }
        if (at != null) redate(uri, mime, at)
        val place = if (image) "Галерея, альбом «Notty» (Pictures/Notty)" else "Файлы › Загрузки › Notty (Download/Notty)"
        return "$place\n$uri\n$mime\n$shown"
    }

    /**
     * Makes a picture smaller: at most [maxSide] px on the long side, saved
     * as WebP. Returns the new file, or [path] itself when that wouldn't
     * save anything (already small and well packed) or can't be read.
     */
    private fun compressImage(path: String, maxSide: Int, quality: Int): String {
        val src = File(path)
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(path, bounds)
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return path
        if (bounds.outMimeType == "image/gif") return path // keep the animation
        var sample = 1
        while (bounds.outWidth / (sample * 2) >= maxSide || bounds.outHeight / (sample * 2) >= maxSide) {
            sample *= 2
        }
        val decoded = Avif.file(path, sample) ?: return path
        var bmp = decoded
        val scale = minOf(1f, maxSide.toFloat() / maxOf(bmp.width, bmp.height))
        if (scale < 1f) {
            bmp = Bitmap.createScaledBitmap(
                bmp, Math.round(bmp.width * scale), Math.round(bmp.height * scale), true
            )
        }
        val rotation = try {
            when (ExifInterface(path).getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)) {
                ExifInterface.ORIENTATION_ROTATE_90 -> 90f
                ExifInterface.ORIENTATION_ROTATE_180 -> 180f
                ExifInterface.ORIENTATION_ROTATE_270 -> 270f
                else -> 0f
            }
        } catch (e: Exception) {
            0f
        }
        if (rotation != 0f) {
            val m = Matrix().apply { postRotate(rotation) }
            bmp = Bitmap.createBitmap(bmp, 0, 0, bmp.width, bmp.height, m, true)
        }
        val base = src.nameWithoutExtension.ifBlank { "photo" }
        val dir = File(cacheDir, "c_${System.nanoTime()}").apply { mkdirs() }
        val out = File(dir, "$base.webp")
        @Suppress("DEPRECATION")
        val format = if (Build.VERSION.SDK_INT >= 30) Bitmap.CompressFormat.WEBP_LOSSY else Bitmap.CompressFormat.WEBP
        out.outputStream().use { bmp.compress(format, quality, it) }
        val resized = sample > 1 || scale < 1f
        // Not worth it: keep the original as it is.
        if (out.length() == 0L || (!resized && out.length() > src.length() * 0.9)) {
            out.delete()
            dir.delete()
            return path
        }
        return out.path
    }

    /** "ok", "none" (no such track) or "error". */
    private fun remux(path: String, out: String, audioOnly: Boolean, fromUs: Long, toUs: Long?): String {
        val ex = android.media.MediaExtractor()
        var mux: android.media.MediaMuxer? = null
        try {
            ex.setDataSource(path)
            val m = android.media.MediaMuxer(out, android.media.MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
            mux = m
            val map = HashMap<Int, Int>()
            var maxSize = 1 shl 16
            for (i in 0 until ex.trackCount) {
                val f = ex.getTrackFormat(i)
                val mime = f.getString(android.media.MediaFormat.KEY_MIME) ?: ""
                val take = mime.startsWith("audio/") || (!audioOnly && mime.startsWith("video/"))
                if (!take) continue
                if (audioOnly && map.isNotEmpty()) continue
                ex.selectTrack(i)
                map[i] = m.addTrack(f)
                if (!audioOnly && mime.startsWith("video/") && f.containsKey("rotation-degrees")) {
                    m.setOrientationHint(f.getInteger("rotation-degrees"))
                }
                if (f.containsKey(android.media.MediaFormat.KEY_MAX_INPUT_SIZE)) {
                    maxSize = maxOf(maxSize, f.getInteger(android.media.MediaFormat.KEY_MAX_INPUT_SIZE))
                }
            }
            if (map.isEmpty()) return "none"
            // A piece starts at the key frame before it, or the picture
            // would be grey until the next one.
            if (fromUs > 0) ex.seekTo(fromUs, android.media.MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
            m.start()
            val buf = java.nio.ByteBuffer.allocate(maxOf(maxSize, 1 shl 20))
            val info = android.media.MediaCodec.BufferInfo()
            var base = -1L
            while (true) {
                info.size = ex.readSampleData(buf, 0)
                if (info.size < 0) break
                val t = ex.sampleTime
                if (toUs != null && t > toUs) break
                if (base < 0) base = t
                info.offset = 0
                info.presentationTimeUs = maxOf(0L, t - base)
                info.flags = ex.sampleFlags
                m.writeSampleData(map[ex.sampleTrackIndex]!!, buf, info)
                ex.advance()
            }
            m.stop()
            return "ok"
        } catch (e: Exception) {
            return "error"
        } finally {
            try { mux?.release() } catch (_: Exception) {}
            ex.release()
        }
    }
}
