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
        val n = (w + 2) / 3
        val out = Bitmap.createBitmap(w, p.height, Bitmap.Config.ARGB_8888)
        val row = IntArray(n)
        val made = IntArray(w)
        val grey = FloatArray(n)
        val at = IntArray(w)
        val part = FloatArray(w)
        for (x in 0 until w) {
            val f = (x - 0.815f) / 3
            at[x] = Math.floor(f.toDouble()).toInt()
            part[x] = f - at[x]
        }
        for (y in 0 until p.height) {
            p.getPixels(row, 0, n, 0, y, n, 1)
            for (i in 0 until n) {
                val c = row[i]
                grey[i] = 0.299f * (c shr 16 and 255) + 0.587f * (c shr 8 and 255) + 0.114f * (c and 255)
            }
            // The last point may be of fewer than three.
            if (w % 3 != 0 && n > 1) grey[n - 1] = (row[n - 1] shr 16 and 255).toFloat()
            for (x in 0 until w) {
                val own = (row[x / 3] shr (16 - 8 * (x % 3)) and 255).toFloat()
                val v = if (exact) own else {
                    // Colours were kept coarsely: halfway to a smooth line.
                    val t = part[x]
                    val a = grey[(at[x] - 1).coerceIn(0, n - 1)]
                    val b = grey[at[x].coerceIn(0, n - 1)]
                    val c = grey[(at[x] + 1).coerceIn(0, n - 1)]
                    val d = grey[(at[x] + 2).coerceIn(0, n - 1)]
                    val s = 0.5f * (2 * b + (c - a) * t + (2 * a - 5 * b + 4 * c - d) * t * t +
                        (3 * b - a - 3 * c + d) * t * t * t)
                    (own + s) / 2
                }
                val g = Math.round(v).coerceIn(0, 255)
                made[x] = (255 shl 24) or (g shl 16) or (g shl 8) or g
            }
            out.setPixels(made, 0, w, 0, y, w, 1)
        }
        p.recycle()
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
