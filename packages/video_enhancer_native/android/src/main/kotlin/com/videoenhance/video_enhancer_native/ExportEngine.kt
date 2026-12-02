package com.videoenhance.video_enhancer_native

import android.content.Context
import android.media.MediaCodecList
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.util.Log
import androidx.media3.common.Effect
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.FrameDropEffect
import androidx.media3.effect.Presentation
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
import java.io.File
import java.util.concurrent.Executors
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

data class ExportRequest(
    val jobId: String,
    val sourcePath: String,
    val partialPath: String,
    val finalPath: String,
    val width: Int,
    val height: Int,
    val aspectMode: String,
    val targetFps: Int?,
    val videoBitrate: Int,
    val audioBitrate: Int,
    val filter: FilterParams,
    val sourceIsHdr: Boolean,
) {
    companion object {
        fun fromMap(m: Map<*, *>): ExportRequest {
            fun s(k: String) = (m[k] as? String)?.takeIf { it.isNotEmpty() } ?: throw EngineError("EXPORT_FAILED", "missing $k")
            fun i(k: String) = (m[k] as? Number)?.toInt()
            val w = i("width") ?: 0
            val h = i("height") ?: 0
            if (w < 2 || h < 2 || w % 2 != 0 || h % 2 != 0) throw EngineError("EXPORT_FAILED", "invalid output size")
            if ((m["outputCodec"] as? String ?: "h264") != "h264" ||
                (m["colorMode"] as? String ?: "sdr") != "sdr") {
                throw EngineError("HDR_UNSUPPORTED", "10-bit HDR export is not ready")
            }
            return ExportRequest(
                jobId = s("jobId"), sourcePath = s("sourcePath"), partialPath = s("partialPath"), finalPath = s("finalPath"),
                width = w, height = h, aspectMode = m["aspectMode"] as? String ?: "original", targetFps = i("targetFps"),
                videoBitrate = max(500_000, i("videoBitrate") ?: 12_000_000), audioBitrate = max(64_000, i("audioBitrate") ?: 192_000),
                filter = FilterParams.fromMap(m["filter"] as? Map<*, *>), sourceIsHdr = m["sourceIsHdr"] as? Boolean ?: false,
            )
        }
    }
}

/**
 * Single-active-job exporter on Media3 Transformer. All Transformer calls
 * happen on the main looper (required by Transformer); encoding itself runs on
 * Media3's internal threads with hardware codecs.
 */
@UnstableApi
class ExportEngine(private val context: Context) {
    var eventSink: ((Map<String, Any?>) -> Unit)? = null

    private val main = Handler(Looper.getMainLooper())
    private val io = Executors.newSingleThreadExecutor()
    private var active: Job? = null
    private val snapshots = HashMap<String, Map<String, Any?>>()

    private inner class Job(val request: ExportRequest, val durationMs: Long) {
        var transformer: Transformer? = null
        var sequence = 0
        var terminal = false
        val progressHolder = ProgressHolder()
        var lastProgress = -1.0
    }

    /** Must be called on the main thread. */
    fun start(request: ExportRequest): String {
        if (active != null) throw EngineError("EXPORT_BUSY", "another export is running")
        if (request.partialPath == request.sourcePath || request.finalPath == request.sourcePath) {
            throw EngineError("EXPORT_FAILED", "output equals source")
        }
        val meta = VideoInspector.inspect(request.sourcePath)
        val durationMs = (meta["durationMs"] as Number).toLong()
        val srcFps = (meta["nominalFps"] as? Number)?.toDouble() ?: 30.0
        val job = Job(request, durationMs)
        active = job
        File(request.partialPath).parentFile?.mkdirs()
        File(request.partialPath).delete()
        emit(job, "preparing")

        val videoEffects = mutableListOf<Effect>()
        val target = request.targetFps
        if (target != null && target < srcFps - 0.5) {
            // Timestamp-based frame dropping; never duplicates frames.
            videoEffects += FrameDropEffect.createDefaultFrameDropEffect(target.toFloat())
        }
        val layout = if (request.aspectMode == "fit916") Presentation.LAYOUT_SCALE_TO_FIT else Presentation.LAYOUT_SCALE_TO_FIT_WITH_CROP
        videoEffects += Presentation.createForWidthAndHeight(request.width, request.height, layout)
        if (!request.filter.isIdentity) videoEffects += EnhanceGlEffect(request.filter)

        val edited = EditedMediaItem.Builder(MediaItem.fromUri(Uri.fromFile(File(request.sourcePath))))
            .setEffects(Effects(listOf(), videoEffects))
            .build()
        val composition = Composition.Builder(EditedMediaItemSequence(edited))
            .setHdrMode(
                if (request.sourceIsHdr || meta["isHdr"] == true) Composition.HDR_MODE_TONE_MAP_HDR_TO_SDR_USING_OPEN_GL
                else Composition.HDR_MODE_KEEP_HDR,
            )
            .build()

        val encoderFactory = DefaultEncoderFactory.Builder(context)
            .setRequestedVideoEncoderSettings(VideoEncoderSettings.Builder().setBitrate(request.videoBitrate).build())
            .setEnableFallback(false) // never silently downgrade (spec §9)
            .build()

        val transformer = Transformer.Builder(context)
            .setVideoMimeType(MimeTypes.VIDEO_H264)
            .setEncoderFactory(encoderFactory)
            .addListener(object : Transformer.Listener {
                override fun onCompleted(composition: Composition, exportResult: ExportResult) {
                    onTransformerCompleted(job)
                }

                override fun onError(composition: Composition, exportResult: ExportResult, exportException: ExportException) {
                    Log.w(TAG, "export error ${exportException.errorCodeName}")
                    finishWithError(job, mapError(exportException))
                }
            })
            .build()
        job.transformer = transformer
        transformer.start(composition, request.partialPath)
        emit(job, "encoding", progress = 0.0)
        pollProgress(job)
        return request.jobId
    }

    private fun pollProgress(job: Job) {
        main.postDelayed({
            if (job.terminal || active !== job) return@postDelayed
            val t = job.transformer ?: return@postDelayed
            if (t.getProgress(job.progressHolder) == Transformer.PROGRESS_STATE_AVAILABLE) {
                val p = job.progressHolder.progress / 100.0
                if (p > job.lastProgress) {
                    job.lastProgress = p
                    emit(job, "encoding", progress = p, processedMs = (p * job.durationMs).toLong())
                }
            }
            pollProgress(job)
        }, 200)
    }

    private fun onTransformerCompleted(job: Job) {
        if (job.terminal) return
        emit(job, "finalizing", processedMs = job.durationMs)
        emit(job, "verifying", processedMs = job.durationMs)
        val req = job.request
        io.execute {
            val result = try {
                val out = VideoInspector.inspect(req.partialPath)
                val w = (out["width"] as Number).toInt()
                val h = (out["height"] as Number).toInt()
                val rot = (out["displayRotation"] as Number).toInt()
                val dw = if (rot % 180 == 0) w else h
                val dh = if (rot % 180 == 0) h else w
                if (dw != req.width || dh != req.height) throw EngineError("EXPORT_FAILED", "geometry ${dw}x$dh")
                val outMs = (out["durationMs"] as Number).toLong()
                val fps = (out["nominalFps"] as? Number)?.toDouble() ?: 30.0
                val tolerance = max(100.0, 1000.0 / max(fps, 1.0)) + 50
                if (abs(outMs - job.durationMs) > tolerance) throw EngineError("EXPORT_FAILED", "duration $outMs vs ${job.durationMs}")
                val final = File(req.finalPath)
                final.delete()
                if (!File(req.partialPath).renameTo(final)) throw EngineError("EXPORT_FAILED", "commit failed")
                Result.success(VideoInspector.inspect(req.finalPath))
            } catch (e: EngineError) {
                Result.failure(e)
            } catch (e: Exception) {
                Result.failure(EngineError("EXPORT_FAILED", e.javaClass.simpleName))
            }
            main.post {
                result.fold(
                    onSuccess = { meta ->
                        emit(job, "completed", progress = 1.0, processedMs = job.durationMs,
                            extra = mapOf("outputPath" to req.finalPath, "output" to meta))
                        release(job)
                    },
                    onFailure = { e -> finishWithError(job, (e as? EngineError)?.code ?: "EXPORT_FAILED") },
                )
            }
        }
    }

    private fun finishWithError(job: Job, code: String) {
        if (job.terminal) return
        File(job.request.partialPath).delete()
        emit(job, "failed", extra = mapOf("errorCode" to code))
        release(job)
    }

    private fun release(job: Job) {
        if (active === job) active = null
        job.transformer = null
    }

    /** Idempotent; must be called on the main thread. */
    fun cancel(jobId: String) {
        val job = active ?: return
        if (job.request.jobId != jobId || job.terminal) return
        job.transformer?.cancel()
        File(job.request.partialPath).delete()
        emit(job, "cancelled")
        release(job)
    }

    fun status(jobId: String): Map<String, Any?>? = snapshots[jobId]

    private fun emit(job: Job, stage: String, progress: Double? = null, processedMs: Long = 0, extra: Map<String, Any?> = emptyMap()) {
        if (job.terminal) return
        if (stage == "completed" || stage == "cancelled" || stage == "failed") job.terminal = true
        job.sequence += 1
        val e = HashMap<String, Any?>()
        e["jobId"] = job.request.jobId
        e["sequence"] = job.sequence
        e["stage"] = stage
        e["processedMs"] = processedMs
        if (progress != null) e["progress"] = progress.coerceIn(0.0, 1.0)
        e.putAll(extra)
        snapshots[job.request.jobId] = e
        eventSink?.invoke(e)
    }

    private fun mapError(e: ExportException): String = when (e.errorCode) {
        ExportException.ERROR_CODE_ENCODER_INIT_FAILED,
        ExportException.ERROR_CODE_ENCODING_FAILED,
        ExportException.ERROR_CODE_ENCODING_FORMAT_UNSUPPORTED -> "ENCODER_UNAVAILABLE"
        ExportException.ERROR_CODE_DECODER_INIT_FAILED,
        ExportException.ERROR_CODE_DECODING_FORMAT_UNSUPPORTED,
        ExportException.ERROR_CODE_DECODING_FAILED -> "UNSUPPORTED_CODEC"
        ExportException.ERROR_CODE_IO_FILE_NOT_FOUND,
        ExportException.ERROR_CODE_IO_UNSPECIFIED -> if (lowSpace()) "STORAGE_FULL" else "EXPORT_FAILED"
        else -> "EXPORT_FAILED"
    }

    private fun lowSpace(): Boolean = context.cacheDir.usableSpace < 50L * 1000 * 1000

    companion object {
        private const val TAG = "VideoEnhancer"

        /** Checks the H.264 encoders for each candidate size/fps. */
        fun capabilities(context: Context, candidates: List<Map<*, *>>): Map<String, Any> {
            val encoders = MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos.filter { info ->
                info.isEncoder && info.supportedTypes.any { it.equals(MimeTypes.VIDEO_H264, ignoreCase = true) }
            }.mapNotNull { runCatching { it.getCapabilitiesForType(MimeTypes.VIDEO_H264).videoCapabilities }.getOrNull() }
            val supported = candidates.map { c ->
                val w = (c["width"] as? Number)?.toInt() ?: 0
                val h = (c["height"] as? Number)?.toInt() ?: 0
                val fps = (c["fps"] as? Number)?.toDouble() ?: 30.0
                encoders.any { v ->
                    // Transformer may rotate portrait frames to landscape for the encoder.
                    runCatching { v.areSizeAndRateSupported(w, h, fps) || v.areSizeAndRateSupported(h, w, fps) }.getOrDefault(false)
                }
            }
            return mapOf(
                "supported" to supported,
                "hdrToneMapping" to false, // Await HDR source/output validation on a physical device.
                "freeDiskBytes" to min(context.cacheDir.usableSpace, Long.MAX_VALUE),
            )
        }
    }
}
