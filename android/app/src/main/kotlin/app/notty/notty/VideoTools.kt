package app.notty.notty

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.media.MediaCodec
import android.media.MediaCodecList
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMetadataRetriever
import android.media.MediaMuxer
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.Effect
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.OverlaySettings
import androidx.media3.common.audio.SpeedProvider
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.BitmapOverlay
import androidx.media3.effect.Crop
import androidx.media3.effect.FrameDropEffect
import androidx.media3.effect.OverlayEffect
import androidx.media3.effect.Presentation
import androidx.media3.effect.ScaleAndRotateTransformation
import androidx.media3.effect.SingleColorLut
import androidx.media3.effect.SpeedChangeEffect
import androidx.media3.effect.StaticOverlaySettings
import androidx.media3.exoplayer.mediacodec.MediaCodecSelector
import androidx.media3.inspector.FrameExtractor
import androidx.media3.transformer.Composition
import androidx.media3.transformer.DefaultEncoderFactory
import androidx.media3.transformer.EditedMediaItem
import androidx.media3.transformer.EditedMediaItemSequence
import androidx.media3.transformer.Effects
import androidx.media3.transformer.ExportException
import androidx.media3.transformer.ExportResult
import androidx.media3.transformer.ProgressHolder
import androidx.media3.transformer.Transformer
import androidx.media3.transformer.VideoEncoderSettings
import java.io.File
import java.nio.ByteBuffer
import java.util.concurrent.CompletableFuture
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.TimeUnit

/** What the video editor needs of the phone: what a file is, small frames
 *  for the strip, a clip turned backwards, and the edit made into a file. */
@OptIn(UnstableApi::class)
class VideoTools(private val context: Context) {
    private var transformer: Transformer? = null
    private var onStop: (() -> Unit)? = null
    @Volatile private var stopped = false

    /** Files the phone's own way gives no frame of. */
    private val hard: MutableSet<String> = ConcurrentHashMap.newKeySet()

    /** Size as seen, length, frames a second, bits a second; null when there
     *  is no picture in it. */
    fun info(path: String): Map<String, Any>? {
        val ex = MediaExtractor()
        val r = MediaMetadataRetriever()
        try {
            ex.setDataSource(path)
            val formats = (0 until ex.trackCount).map { ex.getTrackFormat(it) }
            fun mime(f: MediaFormat) = f.getString(MediaFormat.KEY_MIME) ?: ""
            val v = formats.firstOrNull { mime(it).startsWith("video/") } ?: return null
            r.setDataSource(path)
            fun meta(key: Int) = r.extractMetadata(key)?.toDoubleOrNull()
            val turn = meta(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)?.toInt() ?: 0
            val w = meta(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toInt()
                ?: v.getInteger(MediaFormat.KEY_WIDTH)
            val h = meta(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toInt()
                ?: v.getInteger(MediaFormat.KEY_HEIGHT)
            val whole = ((meta(MediaMetadataRetriever.METADATA_KEY_DURATION) ?: 0.0) * 1000).toLong()
            val us = if (v.containsKey(MediaFormat.KEY_DURATION)) v.getLong(MediaFormat.KEY_DURATION) else whole
            var fps = 0.0
            if (Build.VERSION.SDK_INT >= 28 && us > 0) {
                fps = (meta(MediaMetadataRetriever.METADATA_KEY_VIDEO_FRAME_COUNT) ?: 0.0) * 1e6 / us
            }
            if (fps <= 0 && v.containsKey(MediaFormat.KEY_FRAME_RATE)) {
                fps = v.getInteger(MediaFormat.KEY_FRAME_RATE).toDouble()
            }
            return mapOf(
                "w" to if (turn % 180 == 0) w else h,
                "h" to if (turn % 180 == 0) h else w,
                "us" to us,
                "fps" to if (fps > 0) fps else 30.0,
                "bits" to (meta(MediaMetadataRetriever.METADATA_KEY_BITRATE)?.toInt() ?: 0),
                "sound" to formats.any { mime(it).startsWith("audio/") },
            )
        } catch (e: Exception) {
            return null
        } finally {
            ex.release()
            r.release()
        }
    }

    /** The frame at [us]. The phone's own way first; it gives nothing for
     *  some videos it plays well (H.265 of ten bits), and then the player's
     *  decoder takes the picture. Not on the main thread. */
    fun frame(r: MediaMetadataRetriever, path: String, us: Long, exact: Boolean): Bitmap? {
        val ways = if (exact) listOf(MediaMetadataRetriever.OPTION_CLOSEST, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
            else listOf(MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
        if (!hard.contains(path)) {
            for (w in ways) {
                try {
                    r.getFrameAtTime(us, w)?.let { return it }
                } catch (e: Throwable) {
                }
            }
        }
        val b = played(path, us / 1000)
        Log.i("notty", "frame of the player: ${if (b == null) "none" else "${b.width}x${b.height}"}")
        // Its other frames are taken so at once.
        if (b != null) hard.add(path)
        return b
    }

    /** The same by the player alone: with the decoder that plays the video,
     *  then with that of Android itself, which knows no ten bits and is the
     *  one the extractor and the phone's own way would take first. */
    fun played(path: String, ms: Long): Bitmap? =
        played(path, ms, MediaCodecSelector.DEFAULT)
            ?: played(path, ms, MediaCodecSelector.PREFER_SOFTWARE)

    private fun played(path: String, ms: Long, by: MediaCodecSelector): Bitmap? {
        val got = CompletableFuture<Bitmap?>()
        val main = Handler(Looper.getMainLooper())
        var from: FrameExtractor? = null
        main.post {
            try {
                val e = FrameExtractor.Builder(context, MediaItem.fromUri(Uri.fromFile(File(path))))
                    .setMediaCodecSelector(by).build()
                from = e
                val f = e.getFrame(ms)
                f.addListener({
                    try {
                        got.complete(f.get().bitmap)
                    } catch (x: Throwable) {
                        Log.w("notty", "no frame", x)
                        got.complete(null)
                    }
                }, { it.run() })
            } catch (x: Throwable) {
                Log.w("notty", "no frame", x)
                got.complete(null)
            }
        }
        return try {
            got.get(20, TimeUnit.SECONDS)
        } catch (e: Exception) {
            null
        } finally {
            main.post {
                try {
                    from?.close()
                } catch (e: Exception) {
                }
            }
        }
    }

    /** Small frames at [ms], [height] high, as JPEGs named by their time. */
    fun strip(path: String, ms: List<Int>, height: Int, dir: String): Boolean {
        val r = MediaMetadataRetriever()
        try {
            r.setDataSource(path)
            for (t in ms) {
                val big = frame(r, path, t * 1000L, false) ?: continue
                val w = maxOf(1, big.width * height / big.height)
                val small = Bitmap.createScaledBitmap(big, w, height, true)
                val part = File(dir, "$t.part")
                part.outputStream().use { small.compress(Bitmap.CompressFormat.JPEG, 80, it) }
                part.renameTo(File(dir, "$t.jpg"))
            }
            return true
        } catch (e: Exception) {
            return false
        } finally {
            r.release()
        }
    }

    /** How far the making is, 0..100. On the main thread, as is [make]. */
    fun progress(): Int {
        val h = ProgressHolder()
        val t = transformer ?: return 0
        return if (t.getProgress(h) == Transformer.PROGRESS_STATE_AVAILABLE) h.progress else 0
    }

    fun stop() {
        stopped = true
        transformer?.cancel()
        transformer = null
        onStop?.invoke()
        onStop = null
    }

    /** Starts [c]; [done] hears 'ok', 'stopped' or what went wrong. */
    private fun run(
        c: Composition, out: String, encoder: VideoEncoderSettings, hevc: Boolean, done: (String) -> Unit,
    ) {
        var told = false
        fun tell(s: String) {
            if (told) return
            told = true
            transformer = null
            onStop = null
            done(s)
        }
        val t = Transformer.Builder(context)
            .setVideoMimeType(if (hevc) MimeTypes.VIDEO_H265 else MimeTypes.VIDEO_H264)
            .setAudioMimeType(MimeTypes.AUDIO_AAC)
            .setEncoderFactory(
                DefaultEncoderFactory.Builder(context)
                    .setRequestedVideoEncoderSettings(encoder)
                    .setEnableFallback(true).build(),
            )
            .addListener(object : Transformer.Listener {
                override fun onCompleted(composition: Composition, result: ExportResult) = tell("ok")
                override fun onError(composition: Composition, result: ExportResult, e: ExportException) {
                    android.util.Log.e("VideoTools", "export", e)
                    tell("${e.errorCodeName}: ${e.cause?.message ?: e.message}")
                }
            })
            .build()
        transformer = t
        onStop = { tell("stopped") }
        try {
            t.start(c, out)
        } catch (e: Exception) {
            tell("${e.message}")
        }
    }

    private class Speeds(private val all: List<kotlin.Pair<Long, Float>>) : SpeedProvider {
        // Each: how long in the file, and the speed.
        override fun getSpeed(timeUs: Long): Float {
            var end = 0L
            for ((d, s) in all) {
                end += d
                if (timeUs < end) return s
            }
            return all.last().second
        }

        override fun getNextSpeedChangeTimeUs(timeUs: Long): Long {
            var end = 0L
            for ((d, _) in all.dropLast(1)) {
                end += d
                if (timeUs < end) return end
            }
            return C.TIME_UNSET
        }
    }

    /** A picture over the frame for a time. */
    private class Shown(m: Map<String, Any>, w: Int, h: Int) : BitmapOverlay() {
        private val path = m["path"] as String
        private val from = (m["from"] as Number).toLong()
        private val to = (m["to"] as Number).toLong()
        private val up = (m["up"] as Number).toLong()
        private val down = (m["down"] as Number).toLong()
        private val slides = m["slides"] == true
        private val stretch = m["whole"] == true
        private val x = (m["x"] as Number).toFloat() / w * 2 - 1
        private val y = 1 - (m["y"] as Number).toFloat() / h * 2
        private val frameW = w
        private val frameH = h
        private val nothing: Bitmap = Bitmap.createBitmap(1, 1, Bitmap.Config.ARGB_8888)
        private var picture: Bitmap? = null

        override fun getBitmap(presentationTimeUs: Long): Bitmap {
            if (presentationTimeUs < from || presentationTimeUs >= to) {
                // Big ones are held only while they are seen.
                picture = null
                return nothing
            }
            return picture ?: (
                BitmapFactory.decodeFile(
                    path,
                    // The library multiplies by the alpha itself.
                    BitmapFactory.Options().apply { inPremultiplied = false },
                ) ?: nothing
            ).also { picture = it }
        }

        override fun getOverlaySettings(presentationTimeUs: Long): OverlaySettings {
            val t = presentationTimeUs
            var a = if (t < from || t >= to) 0f else 1f
            if (a > 0 && up > 0) a = minOf(a, (t - from).toFloat() / up)
            if (a > 0 && down > 0) a = minOf(a, (to - t).toFloat() / down)
            val away = if (slides && t in from until to) 2f * (t - from) / (to - from) else 0f
            val p = picture
            val s = StaticOverlaySettings.Builder()
            // The place in the frame cannot be past its edges: the rest is
            // made by holding the picture not by its middle.
            val cx = x - away
            val bx = cx.coerceIn(-1f, 1f)
            val by = y.coerceIn(-1f, 1f)
            s.setBackgroundFrameAnchor(bx, by)
            if (p != null) {
                val wide = if (stretch) 1f else p.width.toFloat() / frameW
                val high = if (stretch) 1f else p.height.toFloat() / frameH
                val ax = (bx - cx) / wide
                val ay = (by - y) / high
                if (ax < -1f || ax > 1f || ay < -1f || ay > 1f) a = 0f
                s.setOverlayFrameAnchor(ax.coerceIn(-1f, 1f), ay.coerceIn(-1f, 1f))
            }
            if (stretch && p != null) s.setScale(frameW.toFloat() / p.width, frameH.toFloat() / p.height)
            return s.setAlphaScale(a.coerceIn(0f, 1f)).build()
        }
    }

    @Suppress("UNCHECKED_CAST")
    fun make(spec: Map<String, Any>, out: String, done: (String) -> Unit) {
        stopped = false
        try {
            val w = spec["w"] as Int
            val h = spec["h"] as Int
            val fps = (spec["fps"] as Number).toFloat()
            val clips = (spec["clips"] as List<Map<String, Any>>).map { clip(it, w, h, fps) }
            val covers = (spec["covers"] as List<Map<String, Any>>).map { Shown(it, w, h) }
            val over = covers.chunked(8).map { OverlayEffect(it) as Effect }
            val lines = mutableListOf(EditedMediaItemSequence.withVideoFrom(clips))
            (spec["sound"] as String?)?.let {
                val item = EditedMediaItem.Builder(MediaItem.fromUri(Uri.fromFile(File(it))))
                    .setRemoveVideo(true).build()
                lines.add(EditedMediaItemSequence.withAudioFrom(listOf(item)))
            }
            val c = Composition.Builder(lines)
                .setEffects(Effects(emptyList(), over))
                .setHdrMode(Composition.HDR_MODE_TONE_MAP_HDR_TO_SDR_USING_OPEN_GL)
                .build()
            val enc = VideoEncoderSettings.Builder().setBitrate(spec["bits"] as Int).build()
            run(c, out, enc, spec["hevc"] == true && canHevc(w, h, fps), done)
        } catch (e: Exception) {
            done("${e.message}")
        }
    }

    /** Else the library would quietly make the frame smaller. */
    private fun canHevc(w: Int, h: Int, fps: Float): Boolean = try {
        val f = MediaFormat.createVideoFormat(MimeTypes.VIDEO_H265, w, h)
        MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos.any { c ->
            c.isEncoder && c.supportedTypes.any { it.equals(MimeTypes.VIDEO_H265, true) } &&
                c.getCapabilitiesForType(MimeTypes.VIDEO_H265).let { k ->
                    k.isFormatSupported(f) && k.videoCapabilities?.areSizeAndRateSupported(w, h, fps.toDouble()) == true
                }
        }
    } catch (e: Exception) {
        false
    }

    @Suppress("UNCHECKED_CAST")
    private fun clip(m: Map<String, Any>, w: Int, h: Int, fps: Float): EditedMediaItem {
        val uri = Uri.fromFile(File(m["path"] as String))
        val from = (m["from"] as Number).toLong()
        val to = (m["to"] as Number).toLong()
        val photo = m["photo"] == true
        val item = MediaItem.Builder().setUri(uri)
        val fx = mutableListOf<Effect>()
        if (photo) {
            item.setImageDurationMs((to - from) / 1000)
        } else {
            item.setClippingConfiguration(
                MediaItem.ClippingConfiguration.Builder().setStartPositionUs(from).setEndPositionUs(to).build(),
            )
        }
        val b = EditedMediaItem.Builder(item.build()).setRemoveAudio(true)
        if (photo) {
            b.setDurationUs(to - from).setFrameRate(fps.toInt())
        } else {
            val speeds = (m["speeds"] as List<List<Number>>).map { it[0].toLong() to it[1].toFloat() }
            // Not setSpeed: that one waits for the sound of the clip, taken out here.
            if (speeds.any { it.second != 1f }) fx.add(SpeedChangeEffect(Speeds(speeds)))
            val fast = (m["fps"] as Number).toFloat() * speeds.maxOf { it.second }
            if (fast > fps * 1.2f) fx.add(FrameDropEffect.createDefaultFrameDropEffect(fps))
        }
        val turns = m["turns"] as Int
        if (turns != 0) {
            // Clockwise here, the other way there.
            fx.add(ScaleAndRotateTransformation.Builder().setRotationDegrees(-90f * turns).build())
        }
        if (m["flip"] == true) {
            fx.add(ScaleAndRotateTransformation.Builder().setScale(-1f, 1f).build())
        }
        val c = (m["crop"] as List<Number>).map { it.toFloat() }
        if (c != listOf(0f, 0f, 1f, 1f)) {
            fx.add(Crop(c[0] * 2 - 1, c[2] * 2 - 1, 1 - c[3] * 2, 1 - c[1] * 2))
        }
        (m["look"] as String?)?.let {
            val o = BitmapFactory.Options().apply {
                inPreferredConfig = Bitmap.Config.ARGB_8888
                inScaled = false
            }
            fx.add(SingleColorLut.createFromBitmap(BitmapFactory.decodeFile(it, o)))
        }
        val how = if (m["fill"] == true) Presentation.LAYOUT_SCALE_TO_FIT_WITH_CROP
            else Presentation.LAYOUT_SCALE_TO_FIT
        fx.add(Presentation.createForWidthAndHeight(w, h, how))
        return b.setEffects(Effects(emptyList(), fx)).build()
    }

    /** The whole video (or [from]..[to] of it, microseconds, when [to] is
     *  given), its shorter side made [side], its sound as it was. */
    fun small(
        path: String, side: Int, bits: Int, sound: Boolean, from: Long, to: Long, out: String,
        done: (String) -> Unit,
    ) {
        stopped = false
        try {
            val item = MediaItem.Builder().setUri(Uri.fromFile(File(path)))
            if (to > 0) {
                item.setClippingConfiguration(
                    MediaItem.ClippingConfiguration.Builder().setStartPositionUs(from).setEndPositionUs(to).build(),
                )
            }
            val e = EditedMediaItem.Builder(item.build())
                .setEffects(Effects(emptyList(), listOf<Effect>(Presentation.createForShortSide(side))))
                .setRemoveAudio(!sound).build()
            val line = if (sound) EditedMediaItemSequence.withAudioAndVideoFrom(listOf(e))
                else EditedMediaItemSequence.withVideoFrom(listOf(e))
            val c = Composition.Builder(line)
                .setHdrMode(Composition.HDR_MODE_TONE_MAP_HDR_TO_SDR_USING_OPEN_GL).build()
            run(c, out, VideoEncoderSettings.Builder().setBitrate(bits).build(), false, done)
        } catch (e: Exception) {
            done("${e.message}")
        }
    }

    /** The stretch [from]..[to] (microseconds) of a video, last frame first.
     *  Phones cannot play backwards: every frame is made to stand on its own,
     *  then they are put down in the other order. */
    fun reverse(path: String, from: Long, to: Long, side: Int, bits: Int, out: String, done: (String) -> Unit) {
        stopped = false
        try {
            val item = MediaItem.Builder().setUri(Uri.fromFile(File(path))).setClippingConfiguration(
                MediaItem.ClippingConfiguration.Builder().setStartPositionUs(from).setEndPositionUs(to).build(),
            ).build()
            val fx = if (side > 0) listOf<Effect>(Presentation.createForShortSide(side)) else emptyList()
            val e = EditedMediaItem.Builder(item).setRemoveAudio(true)
                .setEffects(Effects(emptyList(), fx)).build()
            val c = Composition.Builder(EditedMediaItemSequence.withVideoFrom(listOf(e)))
                .setHdrMode(Composition.HDR_MODE_TONE_MAP_HDR_TO_SDR_USING_OPEN_GL).build()
            val part = "$out.part"
            val enc = VideoEncoderSettings.Builder().setBitrate(bits).setiFrameIntervalSeconds(0f).build()
            run(c, part, enc, false) { r ->
                if (r != "ok") {
                    File(part).delete()
                    done(r)
                } else {
                    Thread {
                        val s = turnOver(part, out, to - from)
                        File(part).delete()
                        android.os.Handler(context.mainLooper).post { done(s) }
                    }.start()
                }
            }
        } catch (e: Exception) {
            done("${e.message}")
        }
    }

    private fun turnOver(path: String, out: String, length: Long): String {
        val ex = MediaExtractor()
        var mux: MediaMuxer? = null
        try {
            ex.setDataSource(path)
            val i = (0 until ex.trackCount).first {
                ex.getTrackFormat(it).getString(MediaFormat.KEY_MIME)!!.startsWith("video/")
            }
            ex.selectTrack(i)
            val times = mutableListOf<Long>()
            while (ex.sampleTime >= 0) {
                if (ex.sampleFlags and MediaExtractor.SAMPLE_FLAG_SYNC == 0) return "not all key frames"
                times.add(ex.sampleTime)
                if (!ex.advance()) break
            }
            if (times.isEmpty()) return "no frames"
            times.sort()
            val f = ex.getTrackFormat(i)
            val m = MediaMuxer(out, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
            mux = m
            if (f.containsKey(MediaFormat.KEY_ROTATION)) m.setOrientationHint(f.getInteger(MediaFormat.KEY_ROTATION))
            val track = m.addTrack(f)
            m.start()
            var buf = ByteBuffer.allocate(1 shl 20)
            val info = MediaCodec.BufferInfo()
            val last = times.last()
            for (t in times.asReversed()) {
                if (stopped) return "stopped"
                ex.seekTo(t, MediaExtractor.SEEK_TO_CLOSEST_SYNC)
                if (Build.VERSION.SDK_INT >= 28 && ex.sampleSize > buf.capacity()) {
                    buf = ByteBuffer.allocate(ex.sampleSize.toInt() * 2)
                }
                val n = try {
                    ex.readSampleData(buf, 0)
                } catch (e: IllegalArgumentException) {
                    // Older phones do not tell the size beforehand.
                    buf = ByteBuffer.allocate(1 shl 24)
                    ex.readSampleData(buf, 0)
                }
                info.set(0, n, last - t, MediaCodec.BUFFER_FLAG_KEY_FRAME)
                m.writeSampleData(track, buf, info)
            }
            // The last one is held up to the very end.
            info.set(0, 0, maxOf(length, last - times.first() + 1), MediaCodec.BUFFER_FLAG_END_OF_STREAM)
            m.writeSampleData(track, buf, info)
            m.stop()
            return "ok"
        } catch (e: Exception) {
            return "${e.message}"
        } finally {
            try { mux?.release() } catch (_: Exception) {}
            ex.release()
        }
    }
}
