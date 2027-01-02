package app.notty.notty

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import org.aomedia.avif.android.AvifDecoder

/**
 * AVIF by a decoder of our own: that of the phone shows ten bits a colour
 * as eight, green and striped.
 */
object Avif {
    fun isOne(b: ByteArray): Boolean {
        fun says(o: Int, s: String) = b.size >= o + 4 && s.indices.all { b[o + it] == s[it].code.toByte() }
        if (!says(4, "ftyp")) return false
        if (says(8, "avif") || says(8, "avis")) return true
        if (!says(8, "mif1") && !says(8, "miaf")) return false
        val end = minOf(b.size, ((b[2].toInt() and 255) shl 8) or (b[3].toInt() and 255))
        return (16 until end step 4).any { says(it, "avif") }
    }

    fun isOne(f: File): Boolean = try {
        val head = ByteArray(256)
        val n = f.inputStream().use { it.read(head) }
        n > 16 && isOne(head.copyOf(n))
    } catch (e: java.io.IOException) {
        false
    }

    /** Null when it cannot be read. */
    fun read(b: ByteArray): Bitmap? {
        val data = ByteBuffer.allocateDirect(b.size).put(b)
        data.rewind()
        val about = AvifDecoder.Info()
        if (!AvifDecoder.getInfo(data, b.size, about)) return null
        if (about.width <= 0 || about.height <= 0 || about.width.toLong() * about.height > 120_000_000L) return null
        val out = Bitmap.createBitmap(about.width, about.height, Bitmap.Config.ARGB_8888)
        data.rewind()
        if (AvifDecoder.decode(data, b.size, out)) return if (squeezed(out)) spread(out, fullColour(b)) else out
        out.recycle()
        return null
    }

    /** Whether the file itself is spoiled the way [squeezed] tells. */
    fun spoiled(b: ByteArray): Boolean {
        val data = ByteBuffer.allocateDirect(b.size).put(b)
        data.rewind()
        val about = AvifDecoder.Info()
        if (!AvifDecoder.getInfo(data, b.size, about) || about.width < 1 || about.height < 1 ||
            about.width.toLong() * about.height > 120_000_000L
        ) return false
        val p = Bitmap.createBitmap(about.width, about.height, Bitmap.Config.ARGB_8888)
        data.rewind()
        return try {
            AvifDecoder.decode(data, b.size, p) && squeezed(p)
        } finally {
            p.recycle()
        }
    }

    /**
     * Some sites pack a grey page as if it were of three colours: points
     * side by side become the red, the green and the blue of one, the page
     * is a third as wide and the rest is black. Near by it is full of
     * colours, and over a patch they come to grey: no real picture is so.
     */
    private fun squeezed(p: Bitmap): Boolean {
        val w = p.width
        val n = w / 3
        val side = 24
        if (n < side * 2 || p.height < side) return false
        val row = IntArray(w)
        var near = 0L
        var far = 0L
        var seen = 0L
        var light = 0L
        var lit = 0
        var rest = 0
        val bands = minOf(12, p.height / side)
        for (k in 0 until bands) {
            val top = ((p.height - side).toLong() * k / maxOf(1, bands - 1)).toInt()
            val red = IntArray(n / side)
            val blue = IntArray(n / side)
            for (y in top until top + side) {
                p.getPixels(row, 0, w, 0, y, w, 1)
                for (x in n + 3 until w) {
                    val c = row[x]
                    if ((c shr 16 and 255) > 24 || (c shr 8 and 255) > 24 || (c and 255) > 24) lit++
                }
                rest += w - n - 3
                for (x in 0 until n / side * side) {
                    val c = row[x]
                    val g = c shr 8 and 255
                    val r = (c shr 16 and 255) - g
                    val b = (c and 255) - g
                    red[x / side] += r
                    blue[x / side] += b
                    near += Math.abs(r) + Math.abs(b)
                    light += g
                    seen++
                }
            }
            // A thin line may stand there, nothing more.
            if (lit > rest / 60) return false
            for (i in red.indices) far += Math.abs(red[i]) + Math.abs(blue[i])
        }
        return seen > 0 && light > seen * 12 && near > seen * 0.8 && far < near * 0.5
    }

    /** Colour kept for each point and not for four at once (4:4:4). */
    private fun fullColour(b: ByteArray): Boolean {
        for (o in 12 until minOf(b.size, 1 shl 16) - 8) {
            if (b[o] == 'a'.code.toByte() && b[o + 1] == 'v'.code.toByte() &&
                b[o + 2] == '1'.code.toByte() && b[o + 3] == 'C'.code.toByte()
            ) return b[o + 6].toInt() and 0x0C == 0
        }
        return false
    }

    /** The points of a [squeezed] page back side by side. */
    private fun spread(p: Bitmap, exact: Boolean): Bitmap {
        val w = p.width
        val h = p.height
        val out = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
        val parts = if (exact || h < 400) 1 else Runtime.getRuntime().availableProcessors().coerceIn(1, 4)
        // Each begins at an even row: colours were kept for two rows at once.
        val step = (h + parts - 1) / parts + 1 and 1.inv()
        val made = arrayOfNulls<IntArray>(parts)
        val jobs = (0 until parts).map { k ->
            Thread {
                val from = k * step
                val to = minOf(h, from + step)
                if (from < to) {
                    val top = maxOf(0, from - 24)
                    val end = minOf(h, to + 24)
                    made[k] = spreadRows(p, top, end - top, from - top, to - from, exact)
                }
            }.also { it.start() }
        }
        jobs.forEach { it.join() }
        for (k in 0 until parts) {
            val from = k * step
            if (from >= h) break
            val l = made[k] ?: throw IllegalStateException("not made")
            out.setPixels(l, 0, w, 0, from, w, l.size / w)
        }
        p.recycle()
        return out
    }

    /**
     * Rows [skip]..[skip]+[take] of the [h] ones from [top]. Colours were kept
     * once for four points: of all greys that give the same brightness and the
     * same colours those are looked for that have the fewest jumps.
     */
    private fun spreadRows(p: Bitmap, top: Int, h: Int, skip: Int, take: Int, exact: Boolean): IntArray {
        val w = p.width
        val n = (w + 2) / 3
        val m = n * 3
        val px = IntArray(n * h)
        p.getPixels(px, 0, n, 0, top, n, h)
        val g = FloatArray(m * h)
        for (i in px.indices) {
            val c = px[i]
            g[i * 3] = (c shr 16 and 255).toFloat()
            g[i * 3 + 1] = (c shr 8 and 255).toFloat()
            g[i * 3 + 2] = (c and 255).toFloat()
        }
        if (w % 3 != 0) {
            // The last point may be of fewer than three: the rest is of none.
            for (y in 0 until h) {
                val e = y * m + m
                for (k in w % 3 until 3) g[e - 3 + k] = g[e - 3 + w % 3 - 1]
            }
        }
        if (!exact) {
            val bright = FloatArray(n * h)
            val half = (n + 1) / 2
            val blue = FloatArray(half * ((h + 1) / 2))
            val red = FloatArray(blue.size)
            fun light(o: Int) = 0.299f * g[o] + 0.587f * g[o + 1] + 0.114f * g[o + 2]
            fun colours(b: FloatArray, r: FloatArray) {
                b.fill(0f)
                r.fill(0f)
                for (y in 0 until h) {
                    val high = if (y or 1 < h) 2 else 1
                    for (x in 0 until n) {
                        val o = (y * n + x) * 3
                        val l = light(o)
                        val at = (y / 2) * half + x / 2
                        val many = high * if (x or 1 < n) 2 else 1
                        b[at] += (g[o + 2] - l) / 1.772f / many
                        r[at] += (g[o] - l) / 1.402f / many
                    }
                }
            }
            for (i in bright.indices) bright[i] = light(i * 3)
            colours(blue, red)
            val b = FloatArray(blue.size)
            val r = FloatArray(blue.size)
            val above = FloatArray(m)
            val turns = 24
            for (k in 0 until turns) {
                val force = 10f * (1 - (k + 1) / turns.toFloat()) + 0.7f
                above.fill(0f)
                for (y in 0 until h) {
                    var left = 0f
                    val o = y * m
                    for (x in 0 until m) {
                        val v = g[o + x]
                        val dx = if (x + 1 < m) g[o + x + 1] - v else 0f
                        val dy = if (y + 1 < h) g[o + m + x] - v else 0f
                        val s = force / Math.sqrt((dx * dx + dy * dy + 36f).toDouble()).toFloat()
                        val nx = dx * s
                        val ny = dy * s
                        // The one above and the one before are not asked again.
                        g[o + x] = v + nx - left + ny - above[x]
                        left = nx
                        above[x] = ny
                    }
                }
                colours(b, r)
                for (i in b.indices) {
                    b[i] = blue[i] - b[i]
                    r[i] = red[i] - r[i]
                }
                for (y in 0 until h) {
                    for (x in 0 until n) {
                        val i = y * n + x
                        val at = (y / 2) * half + x / 2
                        val l = bright[i] - light(i * 3)
                        g[i * 3] = (g[i * 3] + l + 1.402f * r[at]).coerceIn(0f, 255f)
                        g[i * 3 + 1] = (g[i * 3 + 1] + l - 0.344136f * b[at] - 0.714136f * r[at]).coerceIn(0f, 255f)
                        g[i * 3 + 2] = (g[i * 3 + 2] + l + 1.772f * b[at]).coerceIn(0f, 255f)
                    }
                }
            }
        }
        val out = IntArray(w * take)
        for (y in 0 until take) {
            val o = (y + skip) * m
            for (x in 0 until w) {
                val v = Math.round(g[o + x]).coerceIn(0, 255)
                out[y * w + x] = (255 shl 24) or (v shl 16) or (v shl 8) or v
            }
        }
        return out
    }

    /** As the phone reads a picture from [path], AVIF by our own. */
    fun file(path: String, sample: Int): Bitmap? {
        val f = File(path)
        if (isOne(f)) read(f.readBytes())?.let { return it }
        return BitmapFactory.decodeFile(path, BitmapFactory.Options().apply { inSampleSize = sample })
    }

    /** One that moves, as an .apng: Flutter shows it with all its frames. */
    fun moving(b: ByteArray): ByteArray? {
        fun says(o: Int, s: String) = b.size >= o + 4 && s.indices.all { b[o + it] == s[it].code.toByte() }
        if (!says(4, "ftyp")) return null
        val end = minOf(b.size, ((b[2].toInt() and 255) shl 8) or (b[3].toInt() and 255))
        if (!says(8, "avis") && !(16 until end step 4).any { says(it, "avis") }) return null
        val data = ByteBuffer.allocateDirect(b.size).put(b)
        data.rewind()
        val d = AvifDecoder.create(data) ?: return null
        try {
            val many = d.frameCount
            // More than that would take a minute: the first frame, still.
            if (many < 2 || d.width.toLong() * d.height * many > 200_000_000L) return null
            val long = d.frameDurations
            val frame = Bitmap.createBitmap(d.width, d.height, Bitmap.Config.ARGB_8888)
            val out = java.io.ByteArrayOutputStream()
            val made = java.io.DataOutputStream(out)
            val sum = java.util.zip.CRC32()
            fun chunk(kind: String, body: ByteArray) {
                val k = kind.toByteArray(Charsets.US_ASCII)
                sum.reset()
                sum.update(k)
                sum.update(body)
                made.writeInt(body.size)
                made.write(k)
                made.write(body)
                made.writeInt(sum.value.toInt())
            }
            var turn = 0
            made.write(byteArrayOf(0x89.toByte(), 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A))
            for (i in 0 until many) {
                if (d.nextFrame(frame) != 0) return null
                // All frames must be packed one way.
                frame.setHasAlpha(true)
                val png = java.io.ByteArrayOutputStream()
                    .also { frame.compress(Bitmap.CompressFormat.PNG, 100, it) }.toByteArray()
                val p = ByteBuffer.wrap(png)
                if (i == 0) {
                    chunk("IHDR", png.copyOfRange(16, 29))
                    chunk("acTL", ByteBuffer.allocate(8).putInt(many).putInt(0).array())
                }
                val ms = ((long.getOrNull(i) ?: 0.1) * 1000).toInt().coerceIn(10, 60_000)
                chunk(
                    "fcTL",
                    ByteBuffer.allocate(26).putInt(turn++).putInt(d.width).putInt(d.height)
                        .putInt(0).putInt(0).putShort(ms.toShort()).putShort(1000).put(0).put(0).array()
                )
                var o = 8
                while (o + 12 <= png.size) {
                    val n = p.getInt(o)
                    if (p.getInt(o + 4) == 0x49444154) { // IDAT
                        val body = png.copyOfRange(o + 8, o + 8 + n)
                        if (i == 0) chunk("IDAT", body)
                        else chunk("fdAT", ByteBuffer.allocate(4 + n).putInt(turn++).put(body).array())
                    }
                    o += 12 + n
                }
            }
            chunk("IEND", ByteArray(0))
            frame.recycle()
            return out.toByteArray()
        } finally {
            d.release()
        }
    }

    /** A BMP: nothing is lost or packed on the way to Flutter. */
    fun bmp(b: ByteArray): ByteArray? {
        val p = read(b) ?: return null
        try {
            if (p.hasAlpha() && seenThrough(p)) {
                return java.io.ByteArrayOutputStream()
                    .also { p.compress(Bitmap.CompressFormat.PNG, 100, it) }.toByteArray()
            }
            val size = 54 + p.width * p.height * 4
            val out = ByteBuffer.allocate(size).order(ByteOrder.LITTLE_ENDIAN)
            out.put('B'.code.toByte()).put('M'.code.toByte()).putInt(size).putInt(0).putInt(54)
            // Rows from the top down.
            out.putInt(40).putInt(p.width).putInt(-p.height).putShort(1).putShort(32)
            repeat(6) { out.putInt(0) }
            val row = IntArray(p.width)
            val ints = out.slice().order(ByteOrder.LITTLE_ENDIAN).asIntBuffer()
            for (y in 0 until p.height) {
                p.getPixels(row, 0, p.width, 0, y, p.width, 1)
                ints.put(row)
            }
            return out.array()
        } finally {
            p.recycle()
        }
    }

    private fun seenThrough(p: Bitmap): Boolean {
        val row = IntArray(p.width)
        for (y in 0 until p.height) {
            p.getPixels(row, 0, p.width, 0, y, p.width, 1)
            if (row.any { it ushr 24 != 255 }) return true
        }
        return false
    }
}
