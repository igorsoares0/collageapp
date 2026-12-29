package studio.collage.collageapp

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.media.ExifInterface
import android.os.Handler
import android.os.Looper
import com.google.android.gms.common.moduleinstall.ModuleInstall
import com.google.android.gms.common.moduleinstall.ModuleInstallRequest
import com.google.android.gms.tasks.Tasks
import com.google.mlkit.common.MlKitException
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.segmentation.subject.SubjectSegmentation
import com.google.mlkit.vision.segmentation.subject.SubjectSegmenter
import com.google.mlkit.vision.segmentation.subject.SubjectSegmenterOptions
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.util.concurrent.ExecutionException
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

/**
 * Cuts the subject out of a photo with ML Kit Subject Segmentation, on device.
 * The Dart side is lib/src/api/background_remover.dart; every reply is a map
 * with an "outcome" (its CutoutOutcome names) and, for "ok", the "png" bytes.
 *
 * All the work — decode, segmentation wait, PNG encode — runs on ONE worker
 * thread, so requests queue up instead of holding several full-size bitmaps at
 * once, and "release" can never close the segmenter under a running request.
 */
class BackgroundRemover(context: Context) : MethodChannel.MethodCallHandler {
    companion object {
        const val CHANNEL = "studio.collage.collageapp/background_remover"
        private const val MODULE_CHECK_TIMEOUT_S = 15L
        private const val SEGMENT_TIMEOUT_S = 60L

        /** Alpha (0-255) a pixel must exceed to count as part of a subject. */
        private const val SUBJECT_ALPHA = 25
    }

    private val appContext = context.applicationContext
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    /** Touched only on [worker]. */
    private var segmenter: SubjectSegmenter? = null

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "removeBackground" -> {
                val bytes = call.argument<ByteArray>("bytes")
                if (bytes == null) {
                    result.error("bad_args", "bytes is required", null)
                    return
                }
                worker.execute {
                    val reply = try {
                        cutOut(bytes)
                    } catch (e: Exception) {
                        failure(e)
                    } catch (e: OutOfMemoryError) {
                        failure(e)
                    }
                    main.post { result.success(reply) }
                }
            }
            "release" -> {
                worker.execute { closeSegmenter() }
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    /** The engine is going away: finish what is queued, then let go. */
    fun shutdown() {
        worker.execute { closeSegmenter() }
        worker.shutdown()
    }

    private fun closeSegmenter() {
        segmenter?.close()
        segmenter = null
    }

    private fun cutOut(bytes: ByteArray): Map<String, Any> {
        val client = segmenter ?: SubjectSegmentation.getClient(
            SubjectSegmenterOptions.Builder().enableForegroundBitmap().build()
        ).also { segmenter = it }

        // The model lives in Google Play services, not in the APK. Asking first
        // matters: a request made before the download finishes yields no
        // result, which would read as "no subject in this photo".
        val modules = ModuleInstall.getClient(appContext)
        val available = Tasks.await(
            modules.areModulesAvailable(client),
            MODULE_CHECK_TIMEOUT_S,
            TimeUnit.SECONDS,
        ).areModulesAvailable()
        if (!available) {
            requestModel(client)
            return reply("modelUnavailable")
        }

        val photo = decodeUpright(bytes) ?: return failure(null)
        val cutout = try {
            Tasks.await(
                client.process(InputImage.fromBitmap(photo, 0)),
                SEGMENT_TIMEOUT_S,
                TimeUnit.SECONDS,
            ).foregroundBitmap
        } catch (e: ExecutionException) {
            if ((e.cause as? MlKitException)?.errorCode == MlKitException.UNAVAILABLE) {
                requestModel(client)
                return reply("modelUnavailable")
            }
            throw e
        }
        if (cutout == null || !hasSubject(cutout)) return reply("noSubject")
        // The cutout replaces the photo inside the same slot framing, which
        // only holds while both have the same dimensions.
        if (cutout.width != photo.width || cutout.height != photo.height) {
            return failure(
                IllegalStateException(
                    "cutout ${cutout.width}x${cutout.height} for a " +
                        "${photo.width}x${photo.height} photo"
                )
            )
        }

        val png = ByteArrayOutputStream()
        if (!cutout.compress(Bitmap.CompressFormat.PNG, 100, png)) return failure(null)
        return mapOf("outcome" to "ok", "png" to png.toByteArray())
    }

    /** Fire and forget: the user retries, by then the model is usually there. */
    private fun requestModel(client: SubjectSegmenter) {
        ModuleInstall.getClient(appContext)
            .installModules(ModuleInstallRequest.newBuilder().addApi(client).build())
    }

    private fun reply(outcome: String): Map<String, Any> = mapOf("outcome" to outcome)

    private fun failure(cause: Throwable?): Map<String, Any> {
        android.util.Log.w("BackgroundRemover", "background removal failed", cause)
        return reply("failed")
    }

    private fun hasSubject(bitmap: Bitmap): Boolean {
        val row = IntArray(bitmap.width)
        for (y in 0 until bitmap.height) {
            bitmap.getPixels(row, 0, bitmap.width, 0, y, bitmap.width, 1)
            if (row.any { (it ushr 24) > SUBJECT_ALPHA }) return true
        }
        return false
    }

    /**
     * Decodes the photo with its EXIF orientation applied. Flutter draws the
     * original upright from that tag, but the PNG we return carries no EXIF, so
     * the rotation has to be in the pixels.
     */
    private fun decodeUpright(bytes: ByteArray): Bitmap? {
        val bitmap = BitmapFactory.decodeByteArray(bytes, 0, bytes.size) ?: return null
        val orientation = try {
            ExifInterface(ByteArrayInputStream(bytes)).getAttributeInt(
                ExifInterface.TAG_ORIENTATION,
                ExifInterface.ORIENTATION_NORMAL,
            )
        } catch (e: Exception) {
            // No readable EXIF (a PNG on older Android): already upright.
            ExifInterface.ORIENTATION_NORMAL
        }
        val matrix = Matrix()
        when (orientation) {
            ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> matrix.setScale(-1f, 1f)
            ExifInterface.ORIENTATION_ROTATE_180 -> matrix.setRotate(180f)
            ExifInterface.ORIENTATION_FLIP_VERTICAL -> matrix.setScale(1f, -1f)
            ExifInterface.ORIENTATION_TRANSPOSE -> {
                matrix.setRotate(90f)
                matrix.postScale(-1f, 1f)
            }
            ExifInterface.ORIENTATION_ROTATE_90 -> matrix.setRotate(90f)
            ExifInterface.ORIENTATION_TRANSVERSE -> {
                matrix.setRotate(-90f)
                matrix.postScale(-1f, 1f)
            }
            ExifInterface.ORIENTATION_ROTATE_270 -> matrix.setRotate(-90f)
            else -> return bitmap
        }
        return Bitmap.createBitmap(bitmap, 0, 0, bitmap.width, bitmap.height, matrix, true)
    }
}
