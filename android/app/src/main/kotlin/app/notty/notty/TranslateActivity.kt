package app.notty.notty

import android.app.Activity
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.os.Bundle
import android.view.Gravity
import android.view.View
import android.view.ViewGroup.LayoutParams.MATCH_PARENT
import android.view.ViewGroup.LayoutParams.WRAP_CONTENT
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.PopupMenu
import android.widget.ScrollView
import android.widget.TextView
import io.flutter.FlutterInjector
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import org.json.JSONArray
import org.json.JSONObject

/**
 * «Перевести в Notty» among what can be done with a chosen text, in Notty
 * and in any other app. The phone translates by itself; nothing is kept and
 * nothing of the notebook is opened, so no password is asked. What the
 * languages are and how a text is prepared: as in translate_text.dart.
 */
class TranslateActivity : Activity() {
    private lateinit var page: LightPage
    private lateinit var head: TextView
    private lateinit var out: TextView
    private lateinit var buttons: LinearLayout
    private var text = ""
    private var from = "en"
    private var to = "ru"
    private var result = ""
    private var turn = 0

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        text = intent?.getCharSequenceExtra(Intent.EXTRA_PROCESS_TEXT)?.toString()?.trim() ?: ""
        if (text.isEmpty()) return finish()
        // A text of a note is kept from screenshots as the notes are.
        if (callingPackage == packageName) window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        FlutterInjector.instance().flutterLoader().startInitialization(applicationContext)
        page = LightPage(applicationContext)
        setContentView(panel())
        from = Languages.guess(text) ?: "en"
        to = getPreferences(Context.MODE_PRIVATE).getString("to", null) ?: "ru"
        if (to == from) to = if (from == "ru") "en" else "ru"
        translate(true)
    }

    override fun onDestroy() {
        if (this::page.isInitialized) page.end()
        super.onDestroy()
    }

    private fun dp(x: Int) = (x * resources.displayMetrics.density).toInt()

    private fun words(size: Float, color: Int) = TextView(this).apply {
        textSize = size
        setTextColor(color)
    }

    private fun panel(): View {
        head = words(15f, YELLOW).apply {
            contentDescription = "На какой язык"
            setPadding(0, dp(4), 0, dp(10))
            setOnClickListener { pickLanguage() }
        }
        val was = words(14f, DIM).apply {
            text = this@TranslateActivity.text
            maxLines = 3
            ellipsize = android.text.TextUtils.TruncateAt.END
        }
        out = words(17f, Color.WHITE).apply {
            setTextIsSelectable(true)
            setPadding(0, dp(10), 0, dp(6))
        }
        buttons = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        val box = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(20), dp(14), dp(20), dp(12))
            background = GradientDrawable().apply {
                setColor(PANEL)
                val r = dp(20).toFloat()
                cornerRadii = floatArrayOf(r, r, r, r, 0f, 0f, 0f, 0f)
            }
            isClickable = true
            addView(head)
            addView(was)
            val scroll = object : ScrollView(context) {
                override fun onMeasure(w: Int, h: Int) = super.onMeasure(
                    w,
                    View.MeasureSpec.makeMeasureSpec(
                        resources.displayMetrics.heightPixels * 2 / 5,
                        View.MeasureSpec.AT_MOST,
                    ),
                )
            }
            scroll.addView(out)
            addView(scroll, LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT))
            addView(buttons)
        }
        return FrameLayout(this).apply {
            setBackgroundColor(0x99000000.toInt())
            // Above the buttons of the phone.
            fitsSystemWindows = true
            setOnClickListener { finish() }
            addView(box, FrameLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT, Gravity.BOTTOM))
        }
    }

    private fun pickLanguage() {
        PopupMenu(this, head).apply {
            for ((k, v) in Languages.names) if (k != from) {
                menu.add("на $v").setOnMenuItemClickListener {
                    to = k
                    getPreferences(Context.MODE_PRIVATE).edit().putString("to", k).apply()
                    translate(true)
                    true
                }
            }
            show()
        }
    }

    private fun row(vararg l: Pair<String, () -> Unit>) {
        val r = LinearLayout(this).apply { gravity = Gravity.END }
        for ((name, act) in l) {
            r.addView(
                words(14f, YELLOW).apply {
                    text = name
                    gravity = Gravity.CENTER
                    minHeight = dp(46)
                    setPadding(dp(12), 0, dp(12), 0)
                    setOnClickListener { act() }
                },
            )
        }
        buttons.addView(r, LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT))
    }

    private fun translate(again: Boolean) {
        val mine = ++turn
        result = ""
        head.text = "${Languages.names[from]!!.replaceFirstChar { it.uppercase() }} → ${Languages.names[to]} ▾"
        buttons.removeAllViews()
        val ways = Languages.ways(from, to)
        // Where the app itself keeps them: the folder of path_provider.
        val dir = File(applicationContext.getDir("flutter", Context.MODE_PRIVATE), "parts/light")
        if (!Languages.ready(dir, ways)) {
            out.text = "Этих языков на телефоне ещё нет. Скачать их можно в Notty, один раз."
            row("ОТКРЫТЬ В NOTTY" to ::openApp)
            return
        }
        out.text = "Перевожу…"
        val lines = text.replace("\r\n", "\n").split("\n")
        val full = lines.indices.filter { lines[it].isNotBlank() }
        val ask = JSONArray(full.map { Languages.calm(lines[it].trim()) })
        page.handle(
            MethodCall(
                "lightAsk",
                mapOf("dir" to dir.path, "ways" to JSONArray(ways).toString(), "texts" to ask.toString()),
            ),
            object : MethodChannel.Result {
                override fun success(r: Any?) {
                    if (mine != turn || isDestroyed) return
                    val l = JSONObject("$r").optJSONArray("ok")
                    if (l == null || l.length() != full.size) return failed()
                    val done = lines.toMutableList()
                    for ((k, i) in full.withIndex()) {
                        val s = l.getString(k).trim()
                        done[i] = if (DASH.containsMatchIn(lines[i].trim())) s else s.replaceFirst(DASH, "")
                    }
                    ready(done.joinToString("\n").trim())
                }

                override fun error(code: String, message: String?, details: Any?) {
                    if (mine != turn || isDestroyed) return
                    // The phone took the page's memory away: once more.
                    if (again) translate(false) else failed()
                }

                override fun notImplemented() = failed()
            },
        )
    }

    private fun failed() {
        out.text = "Не перевелось: не хватило памяти телефона"
        row("ОТКРЫТЬ В NOTTY" to ::openApp, "ЕЩЁ РАЗ" to { translate(true) })
    }

    private fun ready(r: String) {
        result = r
        out.text = r
        if (!intent.getBooleanExtra(Intent.EXTRA_PROCESS_TEXT_READONLY, false)) {
            row("ВСТАВИТЬ НИЖЕ" to { give("$text\n$result") }, "ЗАМЕНИТЬ" to { give(result) })
        }
        row("ОТКРЫТЬ В NOTTY" to ::openApp, "КОПИРОВАТЬ" to ::copy)
    }

    private fun give(s: String) {
        setResult(RESULT_OK, Intent().putExtra(Intent.EXTRA_PROCESS_TEXT, s))
        finish()
    }

    private fun copy() {
        (getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager)
            .setPrimaryClip(ClipData.newPlainText("", result))
        finish()
    }

    private fun openApp() {
        MainActivity.arrived(mapOf("text" to text, "subject" to "", "files" to emptyList<Any>(), "view" to true))
        packageManager.getLaunchIntentForPackage(packageName)?.let {
            startActivity(it.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        }
        finish()
    }

    private companion object {
        val YELLOW = Color.parseColor("#FFD740")
        val PANEL = Color.parseColor("#37424B")
        val DIM = Color.parseColor("#A7B0B7")
        val DASH = Regex("^[-–—]\\s+")
    }
}

/** The same rules as in translate_text.dart and light_translator.dart. */
object Languages {
    val names = linkedMapOf("ru" to "русский", "en" to "английский", "ja" to "японский", "zh" to "китайский")

    fun guess(s: String): String? {
        var ru = 0
        var en = 0
        var kana = 0
        var han = 0
        for (c in s) {
            val x = c.code
            when {
                x in 0x400..0x4ff -> ru++
                (x or 0x20) in 0x61..0x7a -> en++
                x in 0x3040..0x30ff || x in 0xff66..0xff9d -> kana++
                x in 0x3400..0x9fff -> han++
            }
        }
        val east = (kana + han) * 3
        if (ru + en + east == 0) return null
        if (east >= ru && east >= en) return if (kana > 0 && kana * 12 >= han) "ja" else "zh"
        return if (ru >= en) "ru" else "en"
    }

    fun ways(from: String, to: String) =
        if (from == "en" || to == "en") listOf("$from-$to") else listOf("$from-en", "en-$to")

    fun ready(dir: File, ways: List<String>) = ways.all { w ->
        val own = if (w == "en-ja" || w == "en-zh") listOf("srcvocab", "trgvocab") else listOf("vocab")
        (own + "lex" + "model").all { File(dir, "$w.$it").isFile }
    }

    /** A shout is taken for names: given as a sentence. */
    fun calm(s: String): String {
        if (s.count { it.isLetter() } < 6 || s != s.uppercase() || s == s.lowercase()) return s
        val low = Regex("(^|[.!?…]\\s+)(\\p{L})").replace(s.lowercase()) {
            it.groupValues[1] + it.groupValues[2].uppercase()
        }
        return Regex("\\bi(?=\\b|')").replace(low, "I")
    }
}
