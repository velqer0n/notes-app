package app.notty.notty

import android.annotation.SuppressLint
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.webkit.JavascriptInterface
import android.webkit.RenderProcessGoneDetail
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import io.flutter.FlutterInjector
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayInputStream
import java.io.File
import java.io.InputStream
import org.json.JSONObject

/**
 * The hidden page of the light translator. Whatever the page asks for is
 * answered here, from the app and from the folder of the networks: nothing
 * of it reaches the network. When the phone takes its memory away, only the
 * page ends, not the app.
 */
class LightPage(private val context: Context) {
    private val main = Handler(Looper.getMainLooper())
    private var web: WebView? = null
    private var ready = false
    private var next = 0
    private val waiting = HashMap<String, MethodChannel.Result>()
    private val queued = ArrayList<String>()
    @Volatile private var dir: File? = null

    fun handle(call: MethodCall, result: MethodChannel.Result): Boolean {
        when (call.method) {
            "lightAsk" -> {
                dir = File(call.argument<String>("dir")!!)
                val id = "${++next}"
                waiting[id] = result
                try {
                    open()
                    // Both are JSON already, so they are JavaScript too.
                    run("T.ask(${JSONObject.quote(id)},${call.argument<String>("ways")},${call.argument<String>("texts")})")
                } catch (e: Exception) {
                    // No WebView on the phone, or it is being updated.
                    close("${e.message}")
                }
            }
            "lightClose" -> {
                close("closed")
                result.success(null)
            }
            else -> return false
        }
        return true
    }

    private fun run(script: String) {
        if (ready) web?.evaluateJavascript(script, null) else queued.add(script)
    }

    /** The screen it was opened for is gone. */
    fun end() = close("closed")

    private fun close(why: String) {
        val w = web
        web = null
        ready = false
        queued.clear()
        w?.destroy()
        val left = waiting.values.toList()
        waiting.clear()
        for (r in left) r.error("page", why, null)
    }

    @SuppressLint("SetJavaScriptEnabled")
    private fun open() {
        if (web != null) return
        val w = WebView(context)
        web = w
        w.settings.javaScriptEnabled = true
        w.settings.allowFileAccess = false
        w.settings.allowContentAccess = false
        w.addJavascriptInterface(Out(), "Out")
        w.webViewClient = object : WebViewClient() {
            override fun shouldInterceptRequest(
                view: WebView,
                request: WebResourceRequest,
            ): WebResourceResponse = answer(request)

            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest) = true

            override fun onPageFinished(view: WebView, url: String) {
                if (view !== web || ready) return
                ready = true
                for (s in queued) view.evaluateJavascript(s, null)
                queued.clear()
            }

            override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
                if (view === web) close("memory") else view.destroy()
                return true
            }
        }
        w.loadUrl("https://$HOST/page.html")
    }

    private fun answer(request: WebResourceRequest): WebResourceResponse {
        val name = request.url.path?.removePrefix("/") ?: ""
        val body: InputStream? = try {
            when {
                request.url.host != HOST -> null
                name in OWN -> context.assets.open(
                    FlutterInjector.instance().flutterLoader()
                        .getLookupKeyForAsset("assets/translate/$name"),
                )
                FILE.matches(name) -> File(dir!!, name).inputStream()
                else -> null
            }
        } catch (_: Exception) {
            null
        }
        val headers = mapOf("Content-Security-Policy" to RULES, "Cache-Control" to "no-store")
        val kind = when (name.substringAfterLast('.')) {
            "html" -> "text/html"
            "js" -> "text/javascript"
            "wasm" -> "application/wasm"
            else -> "application/octet-stream"
        }
        return if (body == null) {
            WebResourceResponse(kind, "utf-8", 404, "None", headers, ByteArrayInputStream(ByteArray(0)))
        } else {
            WebResourceResponse(kind, "utf-8", 200, "OK", headers, body)
        }
    }

    private inner class Out {
        @JavascriptInterface
        fun say(id: String, json: String) {
            main.post { waiting.remove(id)?.success(json) }
        }
    }

    private companion object {
        const val HOST = "notty.invalid"
        val OWN = setOf("page.html", "page.js", "engine_worker.js", "engine.js", "engine.wasm")
        val FILE = Regex("[a-z]{2}-[a-z]{2}\\.[a-z]+")
        const val RULES = "default-src 'none'; connect-src 'self'; worker-src 'self'; " +
            "script-src 'self' 'unsafe-eval' 'wasm-unsafe-eval'"
    }
}
