package app.notty.notty

import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import android.os.Build
import java.io.File
import java.nio.ByteBuffer

/**
 * A long video in parts that each play alone, and such parts as one video
 * again. Picture and sound are copied as they are, never made anew: a part
 * can only begin where a whole picture (a key frame) stands.
 */
class VideoParts {
    @Volatile
    private var stopped = false

    /** Bytes gone through by the work that runs. */
    @Volatile
    var done = 0L
        private set

    fun stop() {
        stopped = true
    }

    private class Halt : Exception("stopped")

    private fun mime(f: MediaFormat) = f.getString(MediaFormat.KEY_MIME) ?: ""

    private fun size(f: MediaFormat) =
        if (f.containsKey(MediaFormat.KEY_MAX_INPUT_SIZE)) f.getInteger(MediaFormat.KEY_MAX_INPUT_SIZE) else 0

    /** Chooses sound and picture of [ex]: the numbers of those tracks. */
    private fun tracks(ex: MediaExtractor): List<Int> {
        val l = (0 until ex.trackCount).filter {
            val m = mime(ex.getTrackFormat(it))
            m.startsWith("video/") || m.startsWith("audio/")
        }
        // Of pictures the first alone: another would be a cover.
        val v = l.filter { mime(ex.getTrackFormat(it)).startsWith("video/") }
        return (l - v.drop(1).toSet()).onEach { ex.selectTrack(it) }
    }

    private inner class Reader(formats: List<MediaFormat>) {
        private var buf = ByteBuffer.allocate(maxOf(1 shl 20, formats.maxOfOrNull { size(it) } ?: 0))
        val info = MediaCodec.BufferInfo()

        fun read(ex: MediaExtractor): ByteBuffer? {
            if (stopped) throw Halt()
            if (Build.VERSION.SDK_INT >= 28 && ex.sampleSize > buf.capacity()) {
                buf = ByteBuffer.allocate(ex.sampleSize.toInt() * 2)
            }
            val n = try {
                ex.readSampleData(buf, 0)
            } catch (e: IllegalArgumentException) {
                buf = ByteBuffer.allocate(1 shl 24)
                ex.readSampleData(buf, 0)
            }
            if (n < 0) return null
            info.set(0, n, 0, if (ex.sampleFlags and MediaExtractor.SAMPLE_FLAG_SYNC != 0) MediaCodec.BUFFER_FLAG_KEY_FRAME else 0)
            return buf
        }
    }

    /**
     * Where to cut [path] so that no part is bigger than [limit] bytes: each
     * is [from, to) in microseconds and its bytes. One with no key frame in
     * reach comes out bigger.
     */
    fun plan(path: String, limit: Long): Map<String, Any> {
        stopped = false
        done = 0
        val ex = MediaExtractor()
        try {
            ex.setDataSource(path)
            val own = tracks(ex)
            val formats = own.map { ex.getTrackFormat(it) }
            if (formats.none { mime(it).startsWith("video/") }) return mapOf("error" to "none")
            val video = own.first { mime(ex.getTrackFormat(it)).startsWith("video/") }
            val r = Reader(formats)
            // Between two key frames: its beginning and its bytes.
            val runs = mutableListOf(longArrayOf(0, 0))
            var end = 0L
            var first = true
            while (true) {
                r.read(ex) ?: break
                val t = ex.sampleTime
                val n = r.info.size.toLong()
                if (ex.sampleTrackIndex == video && r.info.flags != 0) {
                    if (!first) runs.add(longArrayOf(t, 0))
                    first = false
                }
                // What an mp4 says of each piece takes some bytes too.
                runs.last()[1] += n + 24
                end = maxOf(end, t)
                done += n
                if (!ex.advance()) break
            }
            val out = mutableListOf<Map<String, Long>>()
            var from = 0L
            var bytes = 0L
            for ((i, run) in runs.withIndex()) {
                if (i > 0 && bytes > 0 && bytes + run[1] > limit) {
                    out.add(mapOf("from" to from, "to" to run[0], "bytes" to bytes))
                    from = run[0]
                    bytes = 0
                }
                bytes += run[1]
            }
            out.add(mapOf("from" to from, "to" to end + 1, "bytes" to bytes))
            return mapOf("parts" to out)
        } catch (e: Halt) {
            return mapOf("error" to "stopped")
        } catch (e: Exception) {
            return mapOf("error" to "${e.message}")
        } finally {
            ex.release()
        }
    }

    /** The part [from, to) of [path] into [out] (.mp4); [last]: up to the end. */
    fun make(path: String, out: String, from: Long, to: Long, last: Boolean): String {
        stopped = false
        done = 0
        val ex = MediaExtractor()
        var mux: MediaMuxer? = null
        var ok = false
        try {
            ex.setDataSource(path)
            val own = tracks(ex)
            val video = own.first { mime(ex.getTrackFormat(it)).startsWith("video/") }
            val m = MediaMuxer(out, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
            mux = m
            val into = own.associateWith { m.addTrack(clean(ex.getTrackFormat(it))) }
            turn(m, ex.getTrackFormat(video))
            val r = Reader(own.map { ex.getTrackFormat(it) })
            if (from > 0) ex.seekTo(from, MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
            m.start()
            val lastAt = HashMap<Int, Long>()
            var over = false
            while (true) {
                val buf = r.read(ex) ?: break
                val i = ex.sampleTrackIndex
                val t = ex.sampleTime
                val take = if (i == video) {
                    if (!last && !over && r.info.flags != 0 && t >= to) over = true
                    !over
                } else {
                    t >= from && (last || t < to)
                }
                if (take) {
                    var at = maxOf(0L, t - from)
                    // Sound may not stand still or go back.
                    if (i != video) lastAt[i]?.let { at = maxOf(at, it + 1) }
                    lastAt[i] = at
                    r.info.presentationTimeUs = at
                    m.writeSampleData(into[i]!!, buf, r.info)
                    done += r.info.size
                }
                // Sound may lie a little behind the picture.
                if (over && t > to + 3_000_000) break
                if (!ex.advance()) break
            }
            m.stop()
            // Android may stop at a size of its own without a word.
            if (File(out).length() < done) return "short"
            ok = true
            return "ok"
        } catch (e: Halt) {
            return "stopped"
        } catch (e: Exception) {
            return "${e.message ?: "error"}"
        } finally {
            try { mux?.release() } catch (_: Exception) {}
            ex.release()
            if (!ok) File(out).delete()
        }
    }

    private fun turn(m: MediaMuxer, f: MediaFormat) {
        if (f.containsKey(MediaFormat.KEY_ROTATION)) m.setOrientationHint(f.getInteger(MediaFormat.KEY_ROTATION))
    }

    /** The whole film's length is not that of a part. */
    private fun clean(f: MediaFormat): MediaFormat {
        if (Build.VERSION.SDK_INT >= 29) f.removeKey(MediaFormat.KEY_DURATION)
        return f
    }

    private fun bytes(f: MediaFormat, key: String): List<Byte>? = f.getByteBuffer(key)?.duplicate()?.let {
        it.rewind()
        List(it.remaining()) { _ -> it.get() }
    }

    private fun number(f: MediaFormat, key: String) = if (f.containsKey(key)) f.getInteger(key) else -1

    private fun alike(a: MediaFormat, b: MediaFormat) = mime(a) == mime(b) &&
        listOf(
            MediaFormat.KEY_WIDTH, MediaFormat.KEY_HEIGHT,
            MediaFormat.KEY_SAMPLE_RATE, MediaFormat.KEY_CHANNEL_COUNT,
        ).all { number(a, it) == number(b, it) } &&
        listOf("csd-0", "csd-1", "csd-2").all { bytes(a, it) == bytes(b, it) }

    /** [paths] one after another as one video: "differ" when they are not of one kind. */
    fun join(paths: List<String>, out: String): String {
        stopped = false
        done = 0
        var mux: MediaMuxer? = null
        var ok = false
        try {
            var formats = listOf<MediaFormat>()
            var into = listOf<Int>()
            val lastAt = HashMap<Int, Long>()
            var start = 0L
            var r: Reader? = null
            for (path in paths) {
                val ex = MediaExtractor()
                try {
                    ex.setDataSource(path)
                    val own = tracks(ex)
                    val here = own.map { ex.getTrackFormat(it) }
                    if (here.none { mime(it).startsWith("video/") }) return "none"
                    if (mux == null) {
                        formats = here
                        val m = MediaMuxer(out, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
                        mux = m
                        turn(m, here.first { mime(it).startsWith("video/") })
                        into = here.map { m.addTrack(clean(it)) }
                        m.start()
                    } else if (here.size != formats.size || !here.zip(formats).all { (a, b) -> alike(a, b) }) {
                        return "differ"
                    }
                    val reader = Reader(here)
                    r = reader
                    // The picture says how long a part is: its last moment
                    // and one step more.
                    var top = 0L
                    var frames = 0
                    while (true) {
                        val buf = reader.read(ex) ?: break
                        val k = own.indexOf(ex.sampleTrackIndex)
                        val t = ex.sampleTime
                        var at = start + t
                        if (mime(here[k]).startsWith("video/")) {
                            top = maxOf(top, t)
                            frames++
                        } else {
                            lastAt[k]?.let { at = maxOf(at, it + 1) }
                            lastAt[k] = at
                        }
                        reader.info.presentationTimeUs = at
                        mux!!.writeSampleData(into[k], buf, reader.info)
                        done += reader.info.size
                        if (!ex.advance()) break
                    }
                    start += top + if (frames > 1) top / (frames - 1) else 33_333
                } finally {
                    ex.release()
                }
            }
            if (r == null) return "none"
            mux?.stop()
            if (File(out).length() < done) return "short"
            ok = true
            return "ok"
        } catch (e: Halt) {
            return "stopped"
        } catch (e: Exception) {
            return "${e.message ?: "error"}"
        } finally {
            try { mux?.release() } catch (_: Exception) {}
            if (!ok) File(out).delete()
        }
    }
}
