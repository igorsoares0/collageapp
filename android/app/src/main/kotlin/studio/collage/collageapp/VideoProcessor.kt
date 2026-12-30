package studio.collage.collageapp

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import androidx.annotation.OptIn
import androidx.media3.common.Effect
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.Size
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.BitmapOverlay
import androidx.media3.effect.FrameDropEffect
import androidx.media3.effect.MatrixTransformation
import androidx.media3.effect.OverlayEffect
import androidx.media3.transformer.Composition
import androidx.media3.transformer.DefaultEncoderFactory
import androidx.media3.transformer.EditedMediaItem
import androidx.media3.transformer.EditedMediaItemSequence
import androidx.media3.transformer.Effects
import androidx.media3.transformer.ExportException
import androidx.media3.transformer.ExportResult
import androidx.media3.transformer.ProgressHolder
import androidx.media3.transformer.Transformer
import androidx.media3.transformer.VideoEncoderSettings
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.concurrent.Executors
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * Reads videos (facts, single frames) and encodes slides that hold one, with
 * Media3 Transformer. The Dart side is lib/src/api/video_service.dart; a null
 * reply means it didn't work, never an exception.
 *
 * Frame grabs run on ONE worker thread. Transformer lives on the main thread,
 * as it requires a looper, and does its own work elsewhere.
 */
@OptIn(UnstableApi::class)
class VideoProcessor(context: Context) : MethodChannel.MethodCallHandler {
    companion object {
        const val CHANNEL = "studio.collage.collageapp/video"
        private const val TAG = "VideoProcessor"
        private const val FRAME_RATE = 30f
        private const val BITRATE = 10_000_000
        private const val JPEG_QUALITY = 92
    }

    /** One running export. Touched only on the main thread. */
    private class Job(val output: File, val result: MethodChannel.Result) {
        /** Null while the overlay is still being decoded. */
        var transformer: Transformer? = null
        var cancelled = false
    }

    private val appContext = context.applicationContext
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val outputDir = File(appContext.cacheDir, "video_exports")
    private val jobs = HashMap<String, Job>()

    init {
        // The Dart side deletes each export when its screen closes; what is
        // still here comes from a run that was killed.
        worker.execute { outputDir.deleteRecursively() }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "probe" -> onWorker(result) { probe(call.argument("path")!!) }
            "poster" -> onWorker(result) {
                poster(
                    path = call.argument("path")!!,
                    timeUs = call.argument<Number>("timeMs")!!.toLong() * 1000,
                    maxWidth = call.argument<Number>("maxWidth")!!.toInt(),
                    exact = call.argument("exact")!!,
                )
            }
            "exportSlide" -> exportSlide(call, result)
            "progress" -> result.success(progress(call.argument("id")!!))
            "cancel" -> {
                cancel(call.argument("id")!!)
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    /** The engine is going away: nobody is left to receive an export. */
    fun shutdown() {
        jobs.keys.toList().forEach(::cancel)
        worker.shutdown()
    }

    private fun onWorker(result: MethodChannel.Result, work: () -> Any?) {
        worker.execute {
            val reply = guarded(work)
            main.post { result.success(reply) }
        }
    }

    private fun <T> guarded(work: () -> T?): T? = try {
        work()
    } catch (e: Exception) {
        android.util.Log.w(TAG, "video work failed", e)
        null
    } catch (e: OutOfMemoryError) {
        android.util.Log.w(TAG, "video work failed", e)
        null
    }

    // --- Reading ------------------------------------------------------------

    private fun <T> withRetriever(path: String, use: (MediaMetadataRetriever) -> T): T {
        val retriever = MediaMetadataRetriever()
        try {
            retriever.setDataSource(path)
            return use(retriever)
        } finally {
            retriever.release()
        }
    }

    private fun probe(path: String): Map<String, Any>? = withRetriever(path) { video ->
        fun number(key: Int) = video.extractMetadata(key)?.toIntOrNull() ?: 0
        val duration = number(MediaMetadataRetriever.METADATA_KEY_DURATION)
        val width = number(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)
        val height = number(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)
        if (duration <= 0 || width <= 0 || height <= 0) return@withRetriever null
        val sideways = number(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION) % 180 != 0
        mapOf(
            "durationMs" to duration,
            "width" to if (sideways) height else width,
            "height" to if (sideways) width else height,
            "hasAudio" to
                (video.extractMetadata(MediaMetadataRetriever.METADATA_KEY_HAS_AUDIO) == "yes"),
        )
    }

    /** The retriever applies the file's rotation, so the frame comes upright. */
    private fun poster(path: String, timeUs: Long, maxWidth: Int, exact: Boolean): ByteArray? {
        val frame = withRetriever(path) { video ->
            // Asking for one exact frame can come back empty near the end.
            val precise = if (exact) {
                grab(video, timeUs, MediaMetadataRetriever.OPTION_CLOSEST, maxWidth)
            } else {
                null
            }
            precise ?: grab(video, timeUs, MediaMetadataRetriever.OPTION_CLOSEST_SYNC, maxWidth)
        } ?: return null
        val scaled = if (frame.width <= maxWidth) {
            frame
        } else {
            val height = (frame.height * maxWidth / frame.width.toFloat()).roundToInt()
            Bitmap.createScaledBitmap(frame, maxWidth, max(1, height), true)
        }
        val jpeg = ByteArrayOutputStream()
        if (!scaled.compress(Bitmap.CompressFormat.JPEG, JPEG_QUALITY, jpeg)) return null
        return jpeg.toByteArray()
    }

    private fun grab(
        video: MediaMetadataRetriever,
        timeUs: Long,
        option: Int,
        maxWidth: Int,
    ): Bitmap? {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            fun side(key: Int) = video.extractMetadata(key)?.toIntOrNull() ?: 0
            val width = side(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)
            val height = side(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)
            // Scales inside the box given, keeping the aspect. Square, so it
            // doesn't matter that these sides ignore the rotation; the caller
            // does the last bit.
            val longest = max(width, height)
            val box = if (min(width, height) <= 0) {
                0
            } else {
                min(longest, (maxWidth * longest.toLong() / min(width, height)).toInt())
            }
            if (box in 1 until longest) {
                video.getScaledFrameAtTime(timeUs, option, box, box)?.let { return it }
            }
        }
        return video.getFrameAtTime(timeUs, option)
    }

    // --- Encoding -----------------------------------------------------------

    private fun exportSlide(call: MethodCall, result: MethodChannel.Result) {
        val id = call.argument<String>("id")!!
        val job = Job(File(outputDir, "$id.mp4"), result)
        jobs[id] = job
        worker.execute {
            val overlay = guarded {
                outputDir.mkdirs()
                decodeOverlay(call.argument("overlay")!!)
            }
            main.post {
                when {
                    job.cancelled -> finish(id, ok = false)
                    overlay == null -> finish(id, ok = false)
                    else -> guarded { start(id, job, call, overlay) }
                        ?: finish(id, ok = false)
                }
            }
        }
    }

    /**
     * NOT premultiplied, unlike any other bitmap: the pixels go to the GPU as
     * they are, and Media3's overlay shader multiplies by alpha itself. With
     * the default, every soft edge would come out too dark.
     */
    private fun decodeOverlay(png: ByteArray): Bitmap? = BitmapFactory.decodeByteArray(
        png,
        0,
        png.size,
        BitmapFactory.Options().apply {
            inPremultiplied = false
            inScaled = false
        },
    )

    private fun start(id: String, job: Job, call: MethodCall, overlay: Bitmap) {
        fun float(name: String) = call.argument<Number>(name)!!.toFloat()
        fun millis(name: String) = call.argument<Number>(name)!!.toLong()
        val removeAudio = call.argument<Boolean>("removeAudio")!!

        val item = EditedMediaItem.Builder(
            MediaItem.Builder()
                .setUri(Uri.fromFile(File(call.argument<String>("path")!!)))
                .setClippingConfiguration(
                    MediaItem.ClippingConfiguration.Builder()
                        .setStartPositionMs(millis("trimStartMs"))
                        .setEndPositionMs(millis("trimEndMs"))
                        .build()
                )
                .build()
        )
            .setRemoveAudio(removeAudio)
            .setEffects(
                Effects(
                    emptyList(),
                    listOf<Effect>(
                        SlotPlacement(
                            boxWidth = float("boxWidth"),
                            boxHeight = float("boxHeight"),
                            boxToSlide = call.argument<DoubleArray>("matrix")!!
                                .map { it.toFloat() }.toFloatArray(),
                            slideWidth = call.argument<Number>("width")!!.toInt(),
                            slideHeight = call.argument<Number>("height")!!.toInt(),
                        ),
                        // After the placement, so it juggles slide-sized frames
                        // rather than the camera's.
                        FrameDropEffect.createDefaultFrameDropEffect(FRAME_RATE),
                        OverlayEffect(listOf(BitmapOverlay.createStaticBitmapOverlay(overlay))),
                    ),
                )
            )
            .build()

        val items = listOf(item)
        val composition = Composition.Builder(
            // The sequence declares its tracks: one with audio in it would get
            // a silent track even from an item whose audio was removed.
            if (removeAudio) {
                EditedMediaItemSequence.withVideoFrom(items)
            } else {
                EditedMediaItemSequence.withAudioAndVideoFrom(items)
            }
        )
            // Recent phones film in HDR; untouched, it would look washed out
            // everywhere the slide is going. SDR input is left alone.
            .setHdrMode(Composition.HDR_MODE_TONE_MAP_HDR_TO_SDR_USING_OPEN_GL)
            .build()

        val transformer = Transformer.Builder(appContext)
            .setVideoMimeType(MimeTypes.VIDEO_H264)
            .setAudioMimeType(MimeTypes.AUDIO_AAC)
            .setEncoderFactory(
                DefaultEncoderFactory.Builder(appContext)
                    .setRequestedVideoEncoderSettings(
                        VideoEncoderSettings.Builder().setBitrate(BITRATE).build()
                    )
                    .build()
            )
            // Really tall, instead of wide plus a "turn me" flag that not every
            // app downstream honours.
            .setPortraitEncodingEnabled(true)
            // A cut between two frames would otherwise open on sound alone.
            .setEnsureFileStartsOnVideoFrameEnabled(true)
            .addListener(object : Transformer.Listener {
                override fun onCompleted(composition: Composition, exportResult: ExportResult) =
                    finish(id, ok = true)

                override fun onError(
                    composition: Composition,
                    exportResult: ExportResult,
                    exportException: ExportException,
                ) {
                    android.util.Log.w(TAG, "slide export failed", exportException)
                    finish(id, ok = false)
                }
            })
            .build()
        transformer.start(composition, job.output.path)
        job.transformer = transformer
    }

    /** Answers the pending export, once; anything but success leaves no file. */
    private fun finish(id: String, ok: Boolean) {
        val job = jobs.remove(id) ?: return
        if (!ok) job.output.delete()
        job.result.success(if (ok) job.output.path else null)
    }

    private fun cancel(id: String) {
        val job = jobs[id] ?: return
        job.cancelled = true
        // Still decoding the overlay: exportSlide sees the flag and stops.
        val transformer = job.transformer ?: return
        transformer.cancel()
        finish(id, ok = false)
    }

    private fun progress(id: String): Int? {
        val transformer = jobs[id]?.transformer ?: return null
        val holder = ProgressHolder()
        return if (transformer.getProgress(holder) == Transformer.PROGRESS_STATE_AVAILABLE) {
            holder.progress
        } else {
            null
        }
    }
}

/**
 * Turns the video's frame into the slide's: the frame cover-fits the slot's box
 * (centred, like Flutter's BoxFit.cover), and [boxToSlide] — affine, 3×3,
 * row-major — carries the box to the slide's pixels. Whatever it doesn't reach
 * stays black; the overlay hides that, and any overflow past the box too.
 *
 * Media3 wants the matrix between NORMALISED coordinates, -1..1 with Y up, of
 * the input and the output frame.
 */
@OptIn(UnstableApi::class)
private class SlotPlacement(
    private val boxWidth: Float,
    private val boxHeight: Float,
    private val boxToSlide: FloatArray,
    private val slideWidth: Int,
    private val slideHeight: Int,
) : MatrixTransformation {
    private val matrix = Matrix()

    override fun configure(inputWidth: Int, inputHeight: Int): Size {
        val width = inputWidth.toFloat()
        val height = inputHeight.toFloat()

        // Overshoot by a pixel all around: the slot's edge pixels are half
        // video, half slide, and the video must be there to fill its half.
        val pixelsPerUnit = min(
            hypot(boxToSlide[0], boxToSlide[3]),
            hypot(boxToSlide[1], boxToSlide[4]),
        )
        val bleed = 1 + 2 / (min(boxWidth, boxHeight) * pixelsPerUnit)
        val cover = max(boxWidth / width, boxHeight / height) * bleed

        matrix.reset()
        // Normalised → the frame's pixels.
        matrix.postScale(width / 2, -height / 2)
        matrix.postTranslate(width / 2, height / 2)
        // → the slot's box.
        matrix.postScale(cover, cover)
        matrix.postTranslate((boxWidth - width * cover) / 2, (boxHeight - height * cover) / 2)
        // → the slide's pixels.
        matrix.postConcat(Matrix().apply { setValues(boxToSlide) })
        // → normalised again.
        matrix.postTranslate(-slideWidth / 2f, -slideHeight / 2f)
        matrix.postScale(2f / slideWidth, -2f / slideHeight)
        return Size(slideWidth, slideHeight)
    }

    override fun getMatrix(presentationTimeUs: Long): Matrix = matrix
}
