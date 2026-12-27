package app.notty.notty

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.view.Gravity
import android.view.ViewGroup
import android.widget.FrameLayout
import android.widget.ProgressBar
import kotlin.concurrent.thread

/**
 * «Открыть с помощью → Notty»: copies the file while the other app lets it
 * be read, then brings the app itself forward. Not the app's own screen: it
 * would start a second time among the screens of the other app.
 */
class OpenActivity : Activity() {
    private companion object {
        /** The file being copied: the screen may be made anew meanwhile. */
        var busy: Uri? = null
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val uri = intent?.data
        if (uri == null || uri.scheme != "content") return finish()
        setContentView(
            FrameLayout(this).apply {
                addView(
                    ProgressBar(context),
                    FrameLayout.LayoutParams(
                        ViewGroup.LayoutParams.WRAP_CONTENT,
                        ViewGroup.LayoutParams.WRAP_CONTENT,
                        Gravity.CENTER,
                    ),
                )
            },
        )
        if (busy == uri) return
        busy = uri
        val type = intent.type
        thread {
            val file = try {
                MainActivity.copyIn(applicationContext, uri, type)
            } catch (e: Exception) {
                null
            }
            runOnUiThread {
                busy = null
                if (file != null) {
                    MainActivity.arrived(mapOf("text" to "", "subject" to "", "files" to listOf(file), "view" to true))
                    packageManager.getLaunchIntentForPackage(packageName)?.let {
                        startActivity(it.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    }
                } else {
                    android.widget.Toast.makeText(this, "Файл не отдаётся", android.widget.Toast.LENGTH_LONG).show()
                }
                finish()
            }
        }
    }
}
