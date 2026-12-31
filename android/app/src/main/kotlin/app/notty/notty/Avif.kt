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
        if (AvifDecoder.decode(data, b.size, out)) return out
        out.recycle()
        return null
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
