package studio.collage.collageapp

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.ColorSpace
import android.graphics.Matrix
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.opengl.EGL14
import android.opengl.GLES20
import android.os.Build
import android.os.Handler
import android.os.Looper
import androidx.annotation.OptIn
import androidx.media3.common.Effect
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.VideoFrameProcessingException
import androidx.media3.common.util.GlProgram
import androidx.media3.common.util.GlUtil
import androidx.media3.common.util.Size
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSourceBitmapLoader
import androidx.media3.effect.BaseGlShaderProgram
import androidx.media3.effect.BitmapOverlay
import androidx.media3.effect.DefaultVideoFrameProcessor
import androidx.media3.effect.FrameDropEffect
import androidx.media3.effect.GlEffect
import androidx.media3.effect.MatrixTransformation
import androidx.media3.effect.OverlayEffect
import androidx.media3.transformer.Composition
import androidx.media3.transformer.DefaultAssetLoaderFactory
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
 * Reads videos (facts, single frames) and encodes, with Media3 Transformer, the
 * slides that hold one and the whole carousel as a video that scrolls. The Dart
 * side is lib/src/api/video_service.dart; a null reply means it didn't work,
 * never an exception.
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
        /** Null while the export is still being prepared. */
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
            "exportScroll" -> exportScroll(call, result)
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

    private fun exportSlide(call: MethodCall, result: MethodChannel.Result) = export(
        call,
        result,
        prepare = { decodeOverlay(call.argument("overlay")!!) },
    ) { id, job, overlay ->
        val slide = call.arguments<Map<String, Any?>>()!!
        encode(
            id,
            job,
            listOf(slideItem(slide, BitmapOverlay.createStaticBitmapOverlay(overlay))),
            audio = !(slide["removeAudio"] as Boolean),
        )
    }

    /**
     * The carousel as one video: the segments Dart worked out, one after the
     * other. An `image` is a picture wider than the frame, panned across it; a
     * `video` is a slide just as [exportSlide] makes it.
     */
    private fun exportScroll(call: MethodCall, result: MethodChannel.Result) = export(
        call,
        result,
        prepare = ::maxTextureSize,
    ) { id, job, maxTexture ->
        val width = call.argument<Number>("width")!!.toInt()
        val height = call.argument<Number>("height")!!.toInt()
        val segments = call.argument<List<Map<String, Any?>>>("segments")!!
        encode(
            id,
            job,
            segments.map { segment ->
                when (val kind = segment["kind"]) {
                    "image" -> panItem(segment, width, height)
                    "video" -> slideItem(segment, LazyOverlay(segment["overlay"] as ByteArray))
                    else -> throw IllegalArgumentException("unknown segment: $kind")
                }
            },
            // With audio in the sequence, Media3 fills whatever has none (the
            // pictures, a muted video) with silence.
            audio = segments.any { it["kind"] == "video" && it["removeAudio"] == false },
        ) {
            setAssetLoaderFactory(DefaultAssetLoaderFactory(appContext, imageLoader(maxTexture)))
            // Media3 would convert the pictures from sRGB to the video's gamma,
            // but not the overlays: the same slide would change colour as its
            // video starts and ends. Here both go in as they are, like the
            // video itself, which this makes no difference to.
            setVideoFrameProcessorFactory(
                DefaultVideoFrameProcessor.Factory.Builder()
                    .setSdrWorkingColorSpace(
                        DefaultVideoFrameProcessor.WORKING_COLOR_SPACE_ORIGINAL
                    )
                    .build()
            )
        }
    }

    /** Runs [prepare] on the worker, then [start] on the main thread. */
    private fun <T : Any> export(
        call: MethodCall,
        result: MethodChannel.Result,
        prepare: () -> T?,
        start: (id: String, job: Job, prepared: T) -> Unit,
    ) {
        val id = call.argument<String>("id")!!
        val job = Job(File(outputDir, "$id.mp4"), result)
        jobs[id] = job
        worker.execute {
            val prepared = guarded {
                outputDir.mkdirs()
                prepare()
            }
            main.post {
                when {
                    job.cancelled -> finish(id, ok = false)
                    prepared == null -> finish(id, ok = false)
                    else -> guarded { start(id, job, prepared) } ?: finish(id, ok = false)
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

    /** Decoded only when its turn comes: a carousel can have many. */
    private inner class LazyOverlay(private val png: ByteArray) : BitmapOverlay() {
        private var bitmap: Bitmap? = null

        override fun getBitmap(presentationTimeUs: Long): Bitmap =
            bitmap ?: (decodeOverlay(png) ?: throw VideoFrameProcessingException("bad overlay"))
                .also { bitmap = it }

        override fun release() {
            super.release()
            bitmap = null
        }
    }

    /** A slide's video, placed, under everything static in it ([overlay]). */
    private fun slideItem(slide: Map<String, Any?>, overlay: BitmapOverlay): EditedMediaItem {
        fun number(name: String) = slide[name] as Number
        return EditedMediaItem.Builder(
            MediaItem.Builder()
                .setUri(Uri.fromFile(File(slide["path"] as String)))
                .setClippingConfiguration(
                    MediaItem.ClippingConfiguration.Builder()
                        .setStartPositionMs(number("trimStartMs").toLong())
                        .setEndPositionMs(number("trimEndMs").toLong())
                        .build()
                )
                .build()
        )
            .setRemoveAudio(slide["removeAudio"] as Boolean)
            .setEffects(
                Effects(
                    emptyList(),
                    listOfNotNull<Effect>(
                        (slide["colorMatrix"] as DoubleArray?)?.let(::ColorMatrixEffect),
                        SlotPlacement(
                            boxWidth = number("boxWidth").toFloat(),
                            boxHeight = number("boxHeight").toFloat(),
                            boxToSlide = (slide["matrix"] as DoubleArray)
                                .map { it.toFloat() }.toFloatArray(),
                            slideWidth = number("width").toInt(),
                            slideHeight = number("height").toInt(),
                        ),
                        // After the placement, so it juggles slide-sized frames
                        // rather than the camera's.
                        FrameDropEffect.createDefaultFrameDropEffect(FRAME_RATE),
                        OverlayEffect(listOf(overlay)),
                    ),
                )
            )
            .build()
    }

    /** A picture the camera goes across, or rests on. */
    private fun panItem(segment: Map<String, Any?>, width: Int, height: Int): EditedMediaItem {
        fun number(name: String) = segment[name] as Number
        val durationMs = number("durationMs").toLong()
        return EditedMediaItem.Builder(
            MediaItem.Builder()
                .setUri(Uri.fromFile(File(segment["png"] as String)))
                .setImageDurationMs(durationMs)
                .build()
        )
            .setFrameRate(FRAME_RATE.toInt())
            .setEffects(
                Effects(
                    emptyList(),
                    listOf<Effect>(
                        CameraPan(
                            imageWidth = number("imageWidth").toFloat(),
                            fromX = number("fromX").toFloat(),
                            toX = number("toX").toFloat(),
                            durationUs = durationMs * 1000,
                            eased = when (val curve = segment["curve"]) {
                                "linear" -> false
                                "easeInOutCubic" -> true
                                else -> throw IllegalArgumentException("unknown curve: $curve")
                            },
                            width = width,
                            height = height,
                        )
                    ),
                )
            )
            .build()
    }

    /**
     * Media3's own loader, except that a picture this GPU can't hold comes in
     * smaller ([CameraPan] doesn't mind) instead of failing.
     */
    private fun imageLoader(maxTexture: Int) = DataSourceBitmapLoader.Builder(appContext)
        .setMaximumOutputDimension(min(maxTexture, GlUtil.MAX_BITMAP_DECODING_SIZE))
        .setBitmapFactoryOptions(
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                BitmapFactory.Options().apply {
                    inPreferredColorSpace = ColorSpace.get(ColorSpace.Named.SRGB)
                }
            } else {
                null
            }
        )
        .build()

    /** Only a GL context can tell, so this makes one for the question. */
    private fun maxTextureSize(): Int {
        val display = GlUtil.getDefaultEglDisplay()
        val context = GlUtil.createEglContext(display)
        try {
            val surface = GlUtil.createFocusedPlaceholderEglSurface(context, display)
            try {
                val size = IntArray(1)
                GLES20.glGetIntegerv(GLES20.GL_MAX_TEXTURE_SIZE, size, 0)
                GlUtil.checkGlError()
                return size[0]
            } finally {
                // Lets go of the surface before it is destroyed.
                EGL14.eglMakeCurrent(
                    display,
                    EGL14.EGL_NO_SURFACE,
                    EGL14.EGL_NO_SURFACE,
                    EGL14.EGL_NO_CONTEXT,
                )
                GlUtil.destroyEglSurface(display, surface)
            }
        } finally {
            GlUtil.destroyEglContext(display, context)
        }
    }

    /** Encodes [items], one after the other, into [job]'s file. */
    private fun encode(
        id: String,
        job: Job,
        items: List<EditedMediaItem>,
        audio: Boolean,
        configure: Transformer.Builder.() -> Unit = {},
    ) {
        val composition = Composition.Builder(
            // The sequence declares its tracks: one with audio in it would get
            // a silent track even from an item whose audio was removed.
            if (audio) {
                EditedMediaItemSequence.withAudioAndVideoFrom(items)
            } else {
                EditedMediaItemSequence.withVideoFrom(items)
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
            .apply(configure)
            .addListener(object : Transformer.Listener {
                override fun onCompleted(composition: Composition, exportResult: ExportResult) =
                    finish(id, ok = true)

                override fun onError(
                    composition: Composition,
                    exportResult: ExportResult,
                    exportException: ExportException,
                ) {
                    android.util.Log.w(TAG, "export failed", exportException)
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
        // Still being prepared: [export] sees the flag and stops.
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

/**
 * The camera over a picture as tall as the frame and [imageWidth] wide: its left
 * edge goes from [fromX] to [toX], in the picture's pixels, over [durationUs].
 * The picture may have been decoded smaller than that; nothing here changes.
 */
@OptIn(UnstableApi::class)
private class CameraPan(
    private val imageWidth: Float,
    private val fromX: Float,
    private val toX: Float,
    private val durationUs: Long,
    private val eased: Boolean,
    private val width: Int,
    private val height: Int,
) : MatrixTransformation {
    private val matrix = Matrix()

    /**
     * The time of this item's first frame. Media3 counts from the start of the
     * whole sequence, and the videos before this can be a hair longer or shorter
     * than asked for, so it is noted rather than computed.
     */
    private var startUs: Long? = null

    override fun configure(inputWidth: Int, inputHeight: Int) = Size(width, height)

    override fun getMatrix(presentationTimeUs: Long): Matrix {
        val start = startUs ?: presentationTimeUs.also { startUs = it }
        val time = ((presentationTimeUs - start) / durationUs.toFloat()).coerceIn(0f, 1f)
        val x = fromX + (toX - fromX) * if (eased) easeInOutCubic(time) else time
        // Between normalised coordinates, as in [SlotPlacement]. Heights match.
        matrix.setScale(imageWidth / width, 1f)
        matrix.postTranslate((imageWidth - 2 * x) / width - 1, 0f)
        return matrix
    }

    private fun easeInOutCubic(t: Float): Float {
        if (t < .5f) return 4 * t * t * t
        val left = 2 - 2 * t
        return 1 - left * left * left / 2
    }
}

/**
 * The slot's filter and adjustments: the 4×5 matrix Flutter paints the photo
 * with (rows R, G, B, A; fifth column in 0..255 units), on the video.
 *
 * It must do Flutter's arithmetic on what Flutter has: gamma-encoded values.
 * Those are what an effect gets here. In Media3's default SDR working colour
 * space a decoded SDR frame arrives as it is in the file, and a tone-mapped HDR
 * one arrives gamma-encoded too. (Its own colour effects are avoided because
 * their formulas aren't Flutter's.)
 */
@OptIn(UnstableApi::class)
private class ColorMatrixEffect(private val matrix: DoubleArray) : GlEffect {
    override fun toGlShaderProgram(context: Context, useHdr: Boolean) =
        ColorMatrixProgram(matrix, useHdr)
}

@OptIn(UnstableApi::class)
private class ColorMatrixProgram(matrix: DoubleArray, useHdr: Boolean) :
    BaseGlShaderProgram(useHdr, /* texturePoolCapacity= */ 1) {
    private companion object {
        const val VERTEX = """
            attribute vec4 aFramePosition;
            varying vec2 vTexSamplingCoord;
            void main() {
              gl_Position = aFramePosition;
              vTexSamplingCoord = aFramePosition.xy * 0.5 + 0.5;
            }
        """

        // Video is opaque: the alpha row has nothing to do.
        const val FRAGMENT = """
            #ifdef GL_FRAGMENT_PRECISION_HIGH
            precision highp float;
            #else
            precision mediump float;
            #endif
            uniform sampler2D uTexSampler;
            uniform mat3 uColor;
            uniform vec3 uOffset;
            varying vec2 vTexSamplingCoord;
            void main() {
              vec4 color = texture2D(uTexSampler, vTexSamplingCoord);
              gl_FragColor =
                  vec4(clamp(uColor * color.rgb + uOffset, 0.0, 1.0), color.a);
            }
        """
    }

    private val program = try {
        GlProgram(VERTEX.trimIndent(), FRAGMENT.trimIndent())
    } catch (e: GlUtil.GlException) {
        throw VideoFrameProcessingException(e)
    }

    init {
        fun at(row: Int, column: Int) = matrix[row * 5 + column].toFloat()
        program.setBufferAttribute(
            "aFramePosition",
            GlUtil.getNormalizedCoordinateBounds(),
            GlUtil.HOMOGENEOUS_COORDINATE_VECTOR_SIZE,
        )
        // GL reads matrices column by column.
        program.setFloatsUniform("uColor", FloatArray(9) { at(row = it % 3, column = it / 3) })
        // Alpha is 1, so its column is one more offset.
        program.setFloatsUniform("uOffset", FloatArray(3) { at(it, 3) + at(it, 4) / 255 })
    }

    override fun configure(inputWidth: Int, inputHeight: Int) = Size(inputWidth, inputHeight)

    override fun drawFrame(inputTexId: Int, presentationTimeUs: Long) {
        try {
            program.use()
            program.setSamplerTexIdUniform("uTexSampler", inputTexId, /* texUnitIndex= */ 0)
            program.bindAttributesAndUniforms()
            GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, /* first= */ 0, /* count= */ 4)
        } catch (e: GlUtil.GlException) {
            throw VideoFrameProcessingException(e, presentationTimeUs)
        }
    }

    override fun release() {
        super.release()
        try {
            program.delete()
        } catch (e: GlUtil.GlException) {
            throw VideoFrameProcessingException(e)
        }
    }
}
