package app.notty.notty

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.webkit.MimeTypeMap
import androidx.core.content.FileProvider
import java.io.File

/** Lets another app read a file of ours that is handed to it. */
class OpenProvider : FileProvider()

/** Opens a file in another app, an APK in Android's installer. Our own, for
 *  open_filex goes deaf once the screen was closed while the app stayed in
 *  memory (the engine outlives the activity here, for the sound). */
object OpenFile {
    private const val APK = "application/vnd.android.package-archive"

    /** Null when it is open, else why not. */
    fun run(activity: Activity, path: String): String? {
        val f = File(path)
        if (!f.exists()) return "файла уже нет"
        val ext = f.extension.lowercase()
        val type = if (ext == "apk") APK
            else MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext) ?: "*/*"
        return try {
            val uri = FileProvider.getUriForFile(activity, "${activity.packageName}.open", f)
            activity.startActivity(Intent(Intent.ACTION_VIEW)
                .setDataAndType(uri, type)
                .addCategory(Intent.CATEGORY_DEFAULT)
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                .addFlags(if (type == APK) Intent.FLAG_ACTIVITY_NEW_TASK else Intent.FLAG_ACTIVITY_SINGLE_TOP))
            null
        } catch (e: ActivityNotFoundException) {
            "нет приложения для таких файлов"
        } catch (e: Exception) {
            e.message ?: e.javaClass.simpleName
        }
    }
}
