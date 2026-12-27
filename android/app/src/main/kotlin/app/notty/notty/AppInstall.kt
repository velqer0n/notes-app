package app.notty.notty

import android.app.Activity
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageInstaller
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.Settings
import android.util.Log
import java.io.File

/** Installs an app that came in parts: they are given to Android together,
 *  and it asks the user by itself. */
object AppInstall {
    private const val ACTION = "app.notty.notty.INSTALLED"

    /** 'ok', 'allow' (the user is to let Notty install apps first), 'no'
     *  (the user said no), or what Android says is wrong. Not on the main
     *  thread; [done] may come minutes later. */
    fun run(activity: Activity, paths: List<String>, done: (String) -> Unit) {
        val context = activity.applicationContext
        if (Build.VERSION.SDK_INT >= 26 && !context.packageManager.canRequestPackageInstalls()) {
            activity.startActivity(
                Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${context.packageName}")))
            return done("allow")
        }
        val installer = context.packageManager.packageInstaller
        val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL)
        params.setSize(paths.sumOf { File(it).length() })
        val id = installer.createSession(params)
        var heard: BroadcastReceiver? = null
        try {
            installer.openSession(id).use { s ->
                for ((i, path) in paths.withIndex()) {
                    val f = File(path)
                    s.openWrite("part$i.apk", 0, f.length()).use { out ->
                        f.inputStream().use { it.copyTo(out, 1 shl 16) }
                        s.fsync(out)
                    }
                }
                val action = "$ACTION.$id"
                val r = object : BroadcastReceiver() {
                    override fun onReceive(c: Context, i: Intent) {
                        val status = i.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)
                        Log.i("notty", "install in parts: $status")
                        if (status == PackageInstaller.STATUS_PENDING_USER_ACTION) {
                            val ask = if (Build.VERSION.SDK_INT >= 33) i.getParcelableExtra(Intent.EXTRA_INTENT, Intent::class.java)
                                else @Suppress("DEPRECATION") i.getParcelableExtra<Intent>(Intent.EXTRA_INTENT)
                            if (ask != null) activity.startActivity(ask)
                            return
                        }
                        context.unregisterReceiver(this)
                        done(when (status) {
                            PackageInstaller.STATUS_SUCCESS -> "ok"
                            PackageInstaller.STATUS_FAILURE_ABORTED -> "no"
                            else -> i.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE) ?: "ошибка $status"
                        })
                    }
                }
                if (Build.VERSION.SDK_INT >= 33) {
                    context.registerReceiver(r, IntentFilter(action), Context.RECEIVER_NOT_EXPORTED)
                } else {
                    @Suppress("UnspecifiedRegisterReceiverFlag")
                    context.registerReceiver(r, IntentFilter(action))
                }
                heard = r
                // Android writes the answer into it, so it must be open.
                val open = if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0
                val back = PendingIntent.getBroadcast(
                    context, id, Intent(action).setPackage(context.packageName),
                    PendingIntent.FLAG_UPDATE_CURRENT or open)
                s.commit(back.intentSender)
            }
        } catch (e: Throwable) {
            heard?.let { try { context.unregisterReceiver(it) } catch (x: Exception) { } }
            try { installer.abandonSession(id) } catch (x: Exception) { }
            throw e
        }
    }

    /** The data of a game beside it. Newer Androids may refuse. */
    fun data(id: String, paths: List<String>): Boolean = try {
        val dir = File(Environment.getExternalStorageDirectory(), "Android/obb/$id")
        dir.mkdirs()
        for (path in paths) {
            val f = File(path)
            val part = File(dir, "${f.name}.part")
            f.copyTo(part, true)
            val to = File(dir, f.name)
            to.delete()
            if (!part.renameTo(to)) throw java.io.IOException("rename")
        }
        true
    } catch (e: Exception) {
        Log.w("notty", "no place for the data", e)
        false
    }
}
