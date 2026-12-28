package app.notty.notty

import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.security.SecureRandom
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

/**
 * The files of the vault, encrypted and read back in threads of their own.
 * The format is that of lib/core/crypto.dart: "NTA1", then pieces of 1 MiB,
 * each as length(4) | nonce(12) | ciphertext | mac(16), bound to its number
 * and to whether it is the last one.
 */
class FileCrypt {
    private companion object {
        const val CHUNK = 1 shl 20
        const val NONCE = 12
        const val MAC = 16
        const val EXTRA = 4 + NONCE + MAC
        val MAGIC = byteArrayOf(0x4E, 0x54, 0x41, 0x31)
    }

    private class Damaged(message: String) : Exception(message)
    private class Stopped : Exception()

    /** How far a long work is; [stop] ends it. */
    private class Job {
        @Volatile var done = 0L
        @Volatile var stop = false
    }

    private val main = Handler(Looper.getMainLooper())

    /** A long video must not hold up the pictures on the screen. */
    private val long = Executors.newFixedThreadPool(2)
    private val short = Executors.newFixedThreadPool(3)
    private val jobs = ConcurrentHashMap<Int, Job>()
    private val random = SecureRandom()

    /** Whether the call was one of these. */
    fun handle(call: MethodCall, result: MethodChannel.Result): Boolean {
        when (call.method) {
            "cryptSeal" -> run(long, call, result) { key, job ->
                seal(File(call.argument<String>("path")!!), File(call.argument<String>("out")!!), key, job)
            }
            "cryptOpen" -> run(long, call, result) { key, job ->
                open(File(call.argument<String>("path")!!), File(call.argument<String>("out")!!), key, job)
                true
            }
            "cryptBytes" -> run(short, call, result) { key, _ -> bytes(File(call.argument<String>("path")!!), key) }
            "cryptChunk" -> run(short, call, result) { key, _ ->
                RandomAccessFile(call.argument<String>("path")!!, "r").use {
                    chunkAt(it, call.argument<Int>("index")!!, key)
                }
            }
            "cryptMany" -> run(short, call, result) { key, _ ->
                SmallBlobs.open(call.argument<List<String>>("paths")!!, key)
            }
            "cryptSame" -> run(long, call, result) { key, _ ->
                same(File(call.argument<String>("plain")!!), File(call.argument<String>("path")!!), key)
            }
            "cryptDone" -> result.success(jobs[call.argument<Int>("job")!!]?.done ?: 0L)
            "cryptStop" -> {
                jobs[call.argument<Int>("job")!!]?.stop = true
                result.success(true)
            }
            else -> return false
        }
        return true
    }

    private fun run(
        on: java.util.concurrent.ExecutorService,
        call: MethodCall,
        result: MethodChannel.Result,
        work: (SecretKeySpec, Job) -> Any,
    ) {
        val id = call.argument<Int>("job") ?: 0
        val job = Job()
        if (id != 0) jobs[id] = job
        val key = SecretKeySpec(call.argument<ByteArray>("key")!!, "AES")
        on.execute {
            val answer: () -> Unit = try {
                val r = work(key, job);
                { result.success(r) }
            } catch (e: Damaged) {
                { result.error("damaged", e.message, null) }
            } catch (e: Stopped) {
                { result.error("stopped", null, null) }
            } catch (e: Throwable) {
                // Not enough memory as well: the app does it its own way.
                { result.error("failed", e.toString(), null) }
            }
            if (id != 0) jobs.remove(id)
            main.post(answer)
        }
    }

    private fun aad(index: Int, last: Boolean): ByteArray =
        ByteBuffer.allocate(5).putInt(index).put(if (last) 1 else 0).array()

    private fun seal(source: File, target: File, key: SecretKeySpec, job: Job): Long {
        val part = File(target.path + ".part")
        try {
            var total = 0L
            RandomAccessFile(source, "r").use { input ->
                val length = input.length()
                FileOutputStream(part).use { out ->
                    out.write(MAGIC)
                    val plain = ByteArray(minOf(length, CHUNK.toLong()).toInt())
                    val sealed = ByteArray(plain.size + EXTRA)
                    val cipher = Cipher.getInstance("AES/GCM/NoPadding")
                    val nonce = ByteArray(NONCE)
                    var index = 0
                    while (true) {
                        if (job.stop) throw Stopped()
                        val n = minOf(CHUNK.toLong(), length - total).toInt()
                        input.readFully(plain, 0, n)
                        total += n
                        val last = total >= length
                        random.nextBytes(nonce)
                        cipher.init(Cipher.ENCRYPT_MODE, key, GCMParameterSpec(MAC * 8, nonce))
                        cipher.updateAAD(aad(index, last))
                        val head = ByteBuffer.wrap(sealed)
                        head.putInt(NONCE + n + MAC).put(nonce)
                        val made = cipher.doFinal(plain, 0, n, sealed, 4 + NONCE)
                        out.write(sealed, 0, 4 + NONCE + made)
                        index++
                        job.done = total
                        if (last) break
                    }
                    // On the disk itself: the file it was made of may be
                    // deleted next.
                    out.fd.sync()
                }
            }
            if (!part.renameTo(target)) throw java.io.IOException("rename")
            return total
        } catch (e: Throwable) {
            part.delete()
            throw e
        }
    }

    /** Every piece in turn: its bytes and how many of them. */
    private fun pieces(source: File, key: SecretKeySpec, job: Job?, take: (ByteArray, Int) -> Boolean) {
        RandomAccessFile(source, "r").use { input ->
            val length = input.length()
            checkMagic(input, length)
            var at = 4L
            var index = 0
            var enc = ByteArray(0)
            var plain = ByteArray(0)
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            while (true) {
                if (job?.stop == true) throw Stopped()
                if (length - at < 4) throw Damaged("файл обрезан")
                val len = input.readInt()
                if (len < NONCE + MAC || len > length - at - 4) throw Damaged("файл обрезан")
                if (enc.size < len) {
                    enc = ByteArray(len)
                    plain = ByteArray(len)
                }
                input.readFully(enc, 0, len)
                at += 4 + len
                val last = at >= length
                val n = unseal(cipher, key, enc, len, index, last, plain)
                job?.done = at
                if (!take(plain, n)) return
                index++
                if (last) return
            }
        }
    }

    private fun checkMagic(input: RandomAccessFile, length: Long) {
        val magic = ByteArray(4)
        if (length < 4) throw Damaged("неизвестный формат вложения")
        input.readFully(magic)
        if (!magic.contentEquals(MAGIC)) throw Damaged("неизвестный формат вложения")
    }

    private fun unseal(
        cipher: Cipher, key: SecretKeySpec, enc: ByteArray, len: Int, index: Int, last: Boolean, out: ByteArray,
    ): Int = try {
        cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(MAC * 8, enc, 0, NONCE))
        cipher.updateAAD(aad(index, last))
        cipher.doFinal(enc, NONCE, len - NONCE, out, 0)
    } catch (e: javax.crypto.AEADBadTagException) {
        throw Damaged("вложение повреждено")
    }

    private fun open(source: File, target: File, key: SecretKeySpec, job: Job) {
        try {
            FileOutputStream(target).use { out ->
                pieces(source, key, job) { b, n ->
                    out.write(b, 0, n)
                    true
                }
            }
        } catch (e: Throwable) {
            target.delete()
            throw e
        }
    }

    /** Straight into [out]: no unencrypted copy lies anywhere on the way. */
    fun pour(source: File, key: ByteArray, out: java.io.OutputStream) =
        pieces(source, SecretKeySpec(key, "AES"), null) { b, n ->
            out.write(b, 0, n)
            true
        }

    private fun bytes(source: File, key: SecretKeySpec): ByteArray {
        val out = java.io.ByteArrayOutputStream(source.length().toInt())
        pieces(source, key, null) { b, n ->
            out.write(b, 0, n)
            true
        }
        return out.toByteArray()
    }

    private fun chunkAt(input: RandomAccessFile, index: Int, key: SecretKeySpec): ByteArray {
        val length = input.length()
        val at = 4 + index.toLong() * (CHUNK + EXTRA)
        if (at + EXTRA > length) throw Damaged("файл обрезан")
        if (index == 0) checkMagic(input, length)
        input.seek(at)
        val len = input.readInt()
        if (len < NONCE + MAC || at + 4 + len > length) throw Damaged("файл обрезан")
        val enc = ByteArray(len)
        input.readFully(enc)
        val plain = ByteArray(len)
        val n = unseal(Cipher.getInstance("AES/GCM/NoPadding"), key, enc, len, index, at + 4 + len == length, plain)
        return plain.copyOf(n)
    }

    private fun same(plain: File, sealed: File, key: SecretKeySpec): Boolean {
        RandomAccessFile(plain, "r").use { input ->
            val length = input.length()
            var at = 0L
            var equal = true
            var buf = ByteArray(0)
            pieces(sealed, key, null) { b, n ->
                if (buf.size < n) buf = ByteArray(n)
                if (length - at < n) {
                    equal = false
                } else {
                    input.readFully(buf, 0, n)
                    at += n
                    for (i in 0 until n) if (buf[i] != b[i]) {
                        equal = false
                        break
                    }
                }
                equal
            }
            return equal && at == length
        }
    }
}

/** Notes: `nonce(12) | ciphertext | mac(16)`, each a file of its own. */
internal object SmallBlobs {
    /** Opened in one go: asked one by one, thousands of notes took seconds. */
    fun open(paths: List<String>, key: SecretKeySpec): List<ByteArray?> {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        return paths.map { path ->
            try {
                val b = File(path).readBytes()
                cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, b, 0, 12))
                cipher.doFinal(b, 12, b.size - 12)
            } catch (e: Exception) {
                // Spoiled: the app looks at it itself and says so.
                null
            }
        }
    }
}
