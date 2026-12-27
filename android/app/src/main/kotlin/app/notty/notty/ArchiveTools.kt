package app.notty.notty

import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors
import me.zhanghai.android.libarchive.Archive
import me.zhanghai.android.libarchive.ArchiveEntry
import me.zhanghai.android.libarchive.ArchiveException

/** Archives of any kind: what lies in them, and files taken out. */
class ArchiveTools {
    private class Sealed(val code: String) : Exception(code)

    private val main = Handler(Looper.getMainLooper())
    private val pool = Executors.newFixedThreadPool(2)

    /** Whether the call was one of these. */
    fun handle(call: MethodCall, result: MethodChannel.Result): Boolean {
        val work: () -> Any = when (call.method) {
            "boxList" -> { -> list(call.argument<String>("path")!!, call.argument<String>("password") ?: "") }
            "boxTake" -> { ->
                take(
                    call.argument<String>("path")!!,
                    call.argument<String>("password") ?: "",
                    File(call.argument<String>("dir")!!),
                    call.argument<List<Int>>("which")!!.toSet(),
                )
                true
            }
            else -> return false
        }
        pool.execute {
            try {
                val r = work()
                main.post { result.success(r) }
            } catch (e: Throwable) {
                val said = e.message ?: ""
                val code = when {
                    e is Sealed -> e.code
                    said.contains("assphrase") -> "locked"
                    said.contains("ncrypt") -> "sealed"
                    said.contains("ENOSPC") || said.contains("No space") -> "space"
                    else -> "broken"
                }
                main.post { result.error(code, said, null) }
            }
        }
        return true
    }

    private fun <T> open(path: String, password: String, use: (Long) -> T): T {
        val a = Archive.readNew()
        try {
            Archive.readSupportFilterAll(a)
            Archive.readSupportFormatAll(a)
            if (password.isNotEmpty()) Archive.readAddPassphrase(a, password.toByteArray())
            Archive.readOpenFileName(a, path.toByteArray(), 1L shl 16)
            return use(a)
        } finally {
            try {
                Archive.free(a)
            } catch (e: ArchiveException) {
                // Closed already.
            }
        }
    }

    private fun list(path: String, password: String): List<Map<String, Any?>> = open(path, password) { a ->
        val out = mutableListOf<Map<String, Any?>>()
        while (true) {
            val e = Archive.readNextHeader(a)
            if (e == 0L) break
            out.add(
                mapOf(
                    "name" to ArchiveEntry.pathnameUtf8(e),
                    "raw" to ArchiveEntry.pathname(e),
                    "size" to if (ArchiveEntry.sizeIsSet(e)) ArchiveEntry.size(e) else 0L,
                    "dir" to (ArchiveEntry.filetype(e) == ArchiveEntry.AE_IFDIR),
                    "locked" to ArchiveEntry.isEncrypted(e),
                ),
            )
        }
        out
    }

    /** The files with these numbers, called by them in [dir]. */
    private fun take(path: String, password: String, dir: File, which: Set<Int>) = open(path, password) { a ->
        dir.mkdirs()
        var left = which.size
        var i = 0
        while (left > 0) {
            val e = Archive.readNextHeader(a)
            if (e == 0L) break
            if (i in which) {
                left--
                if (ArchiveEntry.isEncrypted(e) && password.isEmpty()) {
                    // Only zip is opened by its password here.
                    val head = File(path).inputStream().use { s -> ByteArray(2).also { s.read(it) } }
                    throw Sealed(if (head[0] == 'P'.code.toByte() && head[1] == 'K'.code.toByte()) "locked" else "sealed")
                }
                val mode = ParcelFileDescriptor.MODE_WRITE_ONLY or
                    ParcelFileDescriptor.MODE_CREATE or ParcelFileDescriptor.MODE_TRUNCATE
                ParcelFileDescriptor.open(File(dir, "$i"), mode).use { Archive.readDataIntoFd(a, it.fd) }
            }
            i++
        }
    }
}
