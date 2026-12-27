package app.notty.notty

import android.content.Context
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.os.Build
import java.io.ByteArrayOutputStream
import java.util.zip.ZipFile

/** What an app's file says of itself, beside what is on the phone. */
object ApkFiles {
    fun info(context: Context, path: String): Map<String, Any?>? {
        val pm = context.packageManager
        val sign = if (Build.VERSION.SDK_INT >= 28) PackageManager.GET_SIGNING_CERTIFICATES
            else @Suppress("DEPRECATION") PackageManager.GET_SIGNATURES
        // Some files give no signature together with the rest.
        val file = pm.getPackageArchiveInfo(path, PackageManager.GET_PERMISSIONS or sign)
            ?: pm.getPackageArchiveInfo(path, PackageManager.GET_PERMISSIONS) ?: return null
        val app = file.applicationInfo ?: return null
        // Without these its name and picture are looked for in the wrong place.
        app.sourceDir = path
        app.publicSourceDir = path
        val here = try {
            pm.getPackageInfo(file.packageName, sign)
        } catch (e: PackageManager.NameNotFoundException) {
            null
        }
        val mine = signs(file)
        val theirs = here?.let { signs(it) } ?: emptySet()
        return mapOf(
            "id" to file.packageName,
            "label" to app.loadLabel(pm).toString(),
            "version" to (file.versionName ?: ""),
            "code" to code(file),
            "minSdk" to if (Build.VERSION.SDK_INT >= 24) app.minSdkVersion else 0,
            "sdk" to Build.VERSION.SDK_INT,
            "installed" to here?.let { it.versionName ?: "?" },
            "installedCode" to here?.let { code(it) },
            // What cannot be told is not called a fake.
            "sameSign" to (mine.isEmpty() || theirs.isEmpty() || mine.any { it in theirs }),
            "fits" to fits(path),
            "icon" to icon(context, app),
            "asks" to asks(pm, file),
        )
    }

    private fun code(p: PackageInfo): Long =
        if (Build.VERSION.SDK_INT >= 28) p.longVersionCode else @Suppress("DEPRECATION") p.versionCode.toLong()

    private fun signs(p: PackageInfo): Set<String> {
        val all = if (Build.VERSION.SDK_INT >= 28) {
            p.signingInfo?.let { if (it.hasMultipleSigners()) it.apkContentsSigners else it.signingCertificateHistory }
        } else {
            @Suppress("DEPRECATION") p.signatures
        }
        return all?.map { it.toCharsString() }?.toSet() ?: emptySet()
    }

    /** Has code for this processor, or needs none of its own. */
    private fun fits(path: String): Boolean = try {
        val made = ZipFile(path).use { z ->
            z.entries().asSequence().map { it.name }
                .filter { it.startsWith("lib/") && it.endsWith(".so") }
                .map { it.split('/')[1] }.toSet()
        }
        made.isEmpty() || Build.SUPPORTED_ABIS.any { it in made }
    } catch (e: Exception) {
        true
    }

    private fun icon(context: Context, app: android.content.pm.ApplicationInfo): ByteArray? = try {
        val d = app.loadIcon(context.packageManager)
        val b = Bitmap.createBitmap(144, 144, Bitmap.Config.ARGB_8888)
        d.setBounds(0, 0, 144, 144)
        d.draw(Canvas(b))
        ByteArrayOutputStream().also { b.compress(Bitmap.CompressFormat.PNG, 100, it) }.toByteArray()
    } catch (e: Throwable) {
        null
    }

    /** Only what a person is asked about, in the phone's own words. */
    private fun asks(pm: PackageManager, p: PackageInfo): List<String> =
        (p.requestedPermissions ?: emptyArray()).mapNotNull { name ->
            try {
                val i = pm.getPermissionInfo(name, 0)
                @Suppress("DEPRECATION")
                val kind = i.protectionLevel and android.content.pm.PermissionInfo.PROTECTION_MASK_BASE
                if (kind == android.content.pm.PermissionInfo.PROTECTION_DANGEROUS)
                    i.loadLabel(pm).toString().replaceFirstChar { it.uppercase() }
                else null
            } catch (e: PackageManager.NameNotFoundException) {
                null
            }
        }.distinct()
}
