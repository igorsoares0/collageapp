package studio.collage.collageapp

import android.content.ContentValues
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.io.OutputStream

/**
 * Saves exported slides (PNGs and MP4s) to the photo gallery with an EXPLICIT
 * DATE_TAKEN so a burst of carousel panels keeps a deterministic order — gal
 * (used elsewhere) leaves the timestamp to the OS, which stamps every image in the same second
 * and lets the gallery break ties however it likes. Here the Dart side hands a
 * distinct millisecond per panel, so the chronology is exact.
 */
class MainActivity : FlutterActivity() {
    private val channelName = "studio.collage.collageapp/gallery"
    private var backgroundRemover: BackgroundRemover? = null
    private var videoProcessor: VideoProcessor? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val remover = BackgroundRemover(this).also { backgroundRemover = it }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, BackgroundRemover.CHANNEL)
            .setMethodCallHandler(remover)
        val videos = VideoProcessor(this).also { videoProcessor = it }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, VideoProcessor.CHANNEL)
            .setMethodCallHandler(videos)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, DirectShare.CHANNEL)
            .setMethodCallHandler(DirectShare(this))
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "saveImage" -> {
                        val bytes = call.argument<ByteArray>("bytes")
                        val name = call.argument<String>("name")
                        val dateTaken = call.argument<Number>("dateTakenMillis")?.toLong()
                        if (bytes == null || name == null) {
                            result.error("bad_args", "bytes and name are required", null)
                            return@setMethodCallHandler
                        }
                        saveOffMainThread(result) { saveImage(bytes, name, dateTaken) }
                    }
                    "saveVideo" -> {
                        val path = call.argument<String>("path")
                        val name = call.argument<String>("name")
                        val dateTaken = call.argument<Number>("dateTakenMillis")?.toLong()
                        if (path == null || name == null) {
                            result.error("bad_args", "path and name are required", null)
                            return@setMethodCallHandler
                        }
                        saveOffMainThread(result) { saveVideo(File(path), name, dateTaken) }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, BackgroundRemover.CHANNEL)
            .setMethodCallHandler(null)
        backgroundRemover?.shutdown()
        backgroundRemover = null
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, VideoProcessor.CHANNEL)
            .setMethodCallHandler(null)
        videoProcessor?.shutdown()
        videoProcessor = null
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, DirectShare.CHANNEL)
            .setMethodCallHandler(null)
        super.cleanUpFlutterEngine(flutterEngine)
    }

    /**
     * MediaStore writes touch the disk — keep them off the UI thread, then hop
     * back to deliver the result (a MethodChannel result must be invoked on the
     * main thread).
     */
    private fun saveOffMainThread(result: MethodChannel.Result, save: () -> Unit) {
        Thread {
            try {
                save()
                runOnUiThread { result.success(null) }
            } catch (e: Exception) {
                runOnUiThread { result.error("save_failed", e.message, null) }
            }
        }.start()
    }

    private fun saveImage(bytes: ByteArray, name: String, dateTakenMillis: Long?) {
        val collection = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        } else {
            MediaStore.Images.Media.EXTERNAL_CONTENT_URI
        }
        insertMedia(collection, "$name.png", "image/png", dateTakenMillis) { it.write(bytes) }
    }

    private fun saveVideo(file: File, name: String, dateTakenMillis: Long?) {
        val collection = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            MediaStore.Video.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        } else {
            MediaStore.Video.Media.EXTERNAL_CONTENT_URI
        }
        // Once written, the gallery re-reads the file and an MP4's own creation
        // time wins over the DATE_TAKEN below. That time is when the slide was
        // encoded — before every photo of this save — and would sort the video
        // out of the carousel. A PNG carries no date, so it has no such problem.
        Mp4CreationTime.write(file, dateTakenMillis ?: System.currentTimeMillis())
        insertMedia(collection, "$name.mp4", "video/mp4", dateTakenMillis) { out ->
            file.inputStream().use { it.copyTo(out) }
        }
    }

    /**
     * Photos and videos go to the same folder and through the same columns
     * (MediaStore.Images and .Video share them), so one carousel stays together
     * and in order.
     */
    private fun insertMedia(
        collection: Uri,
        fileName: String,
        mimeType: String,
        dateTakenMillis: Long?,
        write: (OutputStream) -> Unit,
    ) {
        val resolver = applicationContext.contentResolver
        val millis = dateTakenMillis ?: System.currentTimeMillis()
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, fileName)
            put(MediaStore.MediaColumns.MIME_TYPE, mimeType)
            // DATE_TAKEN is milliseconds; DATE_ADDED/MODIFIED are seconds. Set
            // all three so every gallery sorts by the value we chose.
            put(MediaStore.MediaColumns.DATE_TAKEN, millis)
            put(MediaStore.MediaColumns.DATE_ADDED, millis / 1000)
            put(MediaStore.MediaColumns.DATE_MODIFIED, millis / 1000)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                put(MediaStore.MediaColumns.RELATIVE_PATH, Environment.DIRECTORY_PICTURES)
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            }
        }

        val uri = resolver.insert(collection, values)
            ?: throw IOException("MediaStore insert returned null")
        try {
            resolver.openOutputStream(uri).use { out ->
                if (out == null) throw IOException("openOutputStream returned null")
                write(out)
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                values.clear()
                values.put(MediaStore.MediaColumns.IS_PENDING, 0)
                resolver.update(uri, values, null, null)
            }
        } catch (e: Exception) {
            // Roll back the half-written (still pending) row so a failed save
            // doesn't leave a broken thumbnail in the gallery.
            resolver.delete(uri, null, null)
            throw e
        }
    }
}
