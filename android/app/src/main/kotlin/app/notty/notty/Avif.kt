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
        if (says(8, "avif")) return true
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
