package app.notty.notty

import android.content.ContentValues
import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import java.io.BufferedInputStream
import java.io.BufferedOutputStream
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.Executors

/** What the sound editor needs of the phone: unpack, play samples, pack. */
class SoundTools(private val context: Context) {
    /** Set to give up unpacking or packing. */
    @Volatile var stop = false

    /** The sound of a file as 16-bit samples: rate and channels; null when
     *  it has none, or the phone cannot read it. */
    fun decode(path: String, out: String): Map<String, Any>? {
        stop = false
        val ex = MediaExtractor()
        var codec: MediaCodec? = null
        try {
            ex.setDataSource(path)
            val track = (0 until ex.trackCount).firstOrNull {
                ex.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true
            } ?: return null
            ex.selectTrack(track)
            val format = ex.getTrackFormat(track)
            var rate = format.getInteger(MediaFormat.KEY_SAMPLE_RATE)
            var channels = format.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
            if (Build.VERSION.SDK_INT >= 24) {
                format.setInteger(MediaFormat.KEY_PCM_ENCODING, AudioFormat.ENCODING_PCM_16BIT)
            }
            val c = MediaCodec.createDecoderByType(format.getString(MediaFormat.KEY_MIME)!!)
            codec = c
            c.configure(format, null, null, 0)
            c.start()
            val info = MediaCodec.BufferInfo()
            var fed = false
            var float = false
            BufferedOutputStream(FileOutputStream(out), 1 shl 18).use { o ->
                while (true) {
                    if (stop) return null
                    if (!fed) {
                        val i = c.dequeueInputBuffer(5000)
                        if (i >= 0) {
                            val n = ex.readSampleData(c.getInputBuffer(i)!!, 0)
                            if (n < 0) {
                                c.queueInputBuffer(i, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                                fed = true
                            } else {
                                c.queueInputBuffer(i, 0, n, ex.sampleTime, 0)
                                ex.advance()
                            }
                        }
                    }
                    val i = c.dequeueOutputBuffer(info, 5000)
                    if (i == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                        val f = c.outputFormat
                        rate = f.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                        channels = f.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                        float = Build.VERSION.SDK_INT >= 24 &&
                            f.containsKey(MediaFormat.KEY_PCM_ENCODING) &&
                            f.getInteger(MediaFormat.KEY_PCM_ENCODING) == AudioFormat.ENCODING_PCM_FLOAT
                    } else if (i >= 0) {
                        if (info.size > 0) {
                            val b = c.getOutputBuffer(i)!!
                            b.position(info.offset)
                            b.limit(info.offset + info.size)
                            o.write(if (float) toShorts(b) else ByteArray(info.size).also { b.get(it) })
                        }
                        c.releaseOutputBuffer(i, false)
                        if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) break
                    }
                }
            }
            return mapOf("rate" to rate, "channels" to channels)
        } catch (e: Exception) {
            // A full disk is told apart from a file that cannot be read.
            if (File(out).parentFile?.usableSpace ?: 1L < (1L shl 20)) return mapOf("full" to true)
            return null
        } finally {
            try { codec?.release() } catch (_: Exception) {}
            ex.release()
        }
    }

    private fun toShorts(b: ByteBuffer): ByteArray {
        val f = b.order(ByteOrder.nativeOrder()).asFloatBuffer()
        val o = ByteBuffer.allocate(f.remaining() * 2).order(ByteOrder.nativeOrder())
        while (f.hasRemaining()) {
            o.putShort((f.get() * 32767f).coerceIn(-32768f, 32767f).toInt().toShort())
        }
        return o.array()
    }

    /** 16-bit samples, one or two channels, into an .m4a. */
    fun encode(pcm: String, out: String, rate: Int, bits: Int, channels: Int = 2): Boolean {
        stop = false
        var codec: MediaCodec? = null
        var mux: MediaMuxer? = null
        try {
            val format = MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_AAC, rate, channels)
            format.setInteger(MediaFormat.KEY_BIT_RATE, bits)
            format.setInteger(MediaFormat.KEY_AAC_PROFILE, MediaCodecInfo.CodecProfileLevel.AACObjectLC)
            format.setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, 1 shl 15)
            val c = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_AAC)
            codec = c
            c.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            c.start()
            val m = MediaMuxer(out, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
            mux = m
            var track = -1
            var frames = 0L
            var fed = false
            val info = MediaCodec.BufferInfo()
            val buf = ByteArray(1 shl 14)
            BufferedInputStream(FileInputStream(pcm), 1 shl 18).use { s ->
                while (true) {
                    if (stop) return false
                    if (!fed) {
                        val i = c.dequeueInputBuffer(5000)
                        if (i >= 0) {
                            val b = c.getInputBuffer(i)!!
                            val want = minOf(buf.size, b.capacity()) and 3.inv()
                            var n = 0
                            while (n < want) {
                                val k = s.read(buf, n, want - n)
                                if (k < 0) break
                                n += k
                            }
                            val at = frames * 1_000_000 / rate
                            b.clear()
                            b.put(buf, 0, n)
                            frames += n / (2 * channels)
                            fed = n < want
                            c.queueInputBuffer(
                                i, 0, n, at,
                                if (fed) MediaCodec.BUFFER_FLAG_END_OF_STREAM else 0,
                            )
                        }
                    }
                    val i = c.dequeueOutputBuffer(info, 5000)
                    if (i == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                        track = m.addTrack(c.outputFormat)
                        m.start()
                    } else if (i >= 0) {
                        val config = info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG != 0
                        if (info.size > 0 && !config) m.writeSampleData(track, c.getOutputBuffer(i)!!, info)
                        c.releaseOutputBuffer(i, false)
                        if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) break
                    }
                }
            }
            m.stop()
            return true
        } catch (e: Exception) {
            return false
        } finally {
            try { codec?.release() } catch (_: Exception) {}
            try { mux?.release() } catch (_: Exception) {}
        }
    }

    // Playing samples as they are made.

    private var track: AudioTrack? = null
    private val writer = Executors.newSingleThreadExecutor()

    fun start(rate: Int): Boolean {
        close()
        return try {
            val size = AudioTrack.getMinBufferSize(
                rate, AudioFormat.CHANNEL_OUT_STEREO, AudioFormat.ENCODING_PCM_16BIT,
            )
            val t = AudioTrack(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC).build(),
                AudioFormat.Builder().setSampleRate(rate)
                    .setChannelMask(AudioFormat.CHANNEL_OUT_STEREO)
                    .setEncoding(AudioFormat.ENCODING_PCM_16BIT).build(),
                maxOf(size, rate), AudioTrack.MODE_STREAM, 0,
            )
            t.play()
            track = t
            true
        } catch (e: Exception) {
            false
        }
    }

    /** Waits until there is room; [done] is called off the main thread. */
    fun write(b: ByteArray, done: () -> Unit) {
        val t = track
        writer.execute {
            try { t?.write(b, 0, b.size) } catch (_: Exception) {}
            done()
        }
    }

    /** How many samples have been heard. */
    fun head(): Int = try { track?.playbackHeadPosition ?: 0 } catch (e: Exception) { 0 }

    fun close() {
        val t = track ?: return
        track = null
        try {
            t.pause()
            t.flush()
        } catch (_: Exception) {}
        // After a write that may still go on.
        writer.execute { t.release() }
    }

    /** Puts it among the phone's ringtones. */
    fun ringtone(path: String, name: String): Boolean {
        if (Build.VERSION.SDK_INT < 29) {
            @Suppress("DEPRECATION")
            val dir = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_RINGTONES)
            return try {
                dir.mkdirs()
                val to = File(dir, "$name.m4a")
                File(path).copyTo(to, overwrite = true)
                android.media.MediaScannerConnection.scanFile(context, arrayOf(to.path), null, null)
                true
            } catch (e: Exception) { false }
        }
        val r = context.contentResolver
        val v = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, "$name.m4a")
            put(MediaStore.MediaColumns.TITLE, name)
            put(MediaStore.MediaColumns.MIME_TYPE, "audio/mp4")
            put(MediaStore.MediaColumns.RELATIVE_PATH, Environment.DIRECTORY_RINGTONES)
            put(MediaStore.Audio.Media.IS_RINGTONE, true)
        }
        return try {
            val uri = r.insert(MediaStore.Audio.Media.EXTERNAL_CONTENT_URI, v) ?: return false
            r.openOutputStream(uri)!!.use { o -> File(path).inputStream().use { it.copyTo(o) } }
            true
        } catch (e: Exception) { false }
    }
}
