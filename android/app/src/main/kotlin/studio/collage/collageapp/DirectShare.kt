package studio.collage.collageapp

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import androidx.core.content.FileProvider
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Lends the finished exports to the app they are shared to. A class of its own
 * because the manifest merger tells providers apart by class, and plugins
 * declare theirs too.
 */
class ExportFileProvider : FileProvider(R.xml.file_paths)

/**
 * Sends the carousel straight to Instagram or TikTok, skipping the system
 * sheet. Every package named here also has to be in the manifest's <queries>:
 * without it Android 11+ says the app isn't installed.
 */
class DirectShare(private val activity: Activity) : MethodChannel.MethodCallHandler {
    companion object {
        const val CHANNEL = "studio.collage.collageapp/share"
        private const val TAG = "DirectShare"

        /** Each target's packages, the preferred one first. */
        private val PACKAGES = mapOf(
            "instagram" to listOf("com.instagram.android"),
            // The second is the edition of some Asian countries.
            "tiktok" to listOf("com.zhiliaoapp.musically", "com.ss.android.ugc.trill"),
        )
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "installed" -> result.success(PACKAGES.mapValues { installedPackage(it.key) != null })
            "shareTo" -> result.success(
                shareTo(
                    target = call.argument("target")!!,
                    type = call.argument("type")!!,
                    paths = call.argument<List<Map<String, String>>>("items")!!
                        .map { it.getValue("path") },
                ),
            )
            else -> result.notImplemented()
        }
    }

    private fun installedPackage(target: String): String? =
        PACKAGES[target].orEmpty().firstOrNull { name ->
            try {
                activity.packageManager.getApplicationInfo(name, 0).enabled
            } catch (e: PackageManager.NameNotFoundException) {
                false
            }
        }

    private fun shareTo(target: String, type: String, paths: List<String>): String {
        val app = installedPackage(target) ?: return "notInstalled"
        return try {
            val uris = paths.map { path ->
                val file = File(path)
                require(file.isFile) { "missing export" }
                FileProvider.getUriForFile(
                    activity,
                    "${activity.packageName}.export_files",
                    file,
                )
            }
            activity.startActivity(intentFor(app, type, uris))
            "ok"
        } catch (e: ActivityNotFoundException) {
            "notInstalled"
        } catch (e: Exception) {
            android.util.Log.w(TAG, "could not share to $target", e)
            "failed"
        }
    }

    private fun intentFor(app: String, type: String, uris: List<Uri>): Intent {
        val intent = if (uris.size == 1) {
            Intent(Intent.ACTION_SEND).putExtra(Intent.EXTRA_STREAM, uris.single())
        } else {
            Intent(Intent.ACTION_SEND_MULTIPLE)
                .putParcelableArrayListExtra(Intent.EXTRA_STREAM, ArrayList(uris))
        }
        intent.setPackage(app)
        intent.type = type
        // The read grant covers the intent's data and clip, not its extras:
        // the files have to be listed here as well to be readable at all.
        intent.clipData = ClipData.newRawUri(null, uris.first()).apply {
            uris.drop(1).forEach { addItem(ClipData.Item(it)) }
        }
        return intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    }
}
