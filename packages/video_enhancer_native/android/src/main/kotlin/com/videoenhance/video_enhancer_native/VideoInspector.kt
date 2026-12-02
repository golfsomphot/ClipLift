package com.videoenhance.video_enhancer_native

import android.graphics.Bitmap
import android.media.MediaCodecList
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMetadataRetriever
import java.io.File
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sqrt

/** Typed engine error; [code] matches Dart `EngineErrorCode.wire`. */
class EngineError(val code: String, message: String = "") : Exception(message)

object VideoInspector {
    /** Metadata map consumed by Dart `VideoMetadata.fromMap`. */
    fun inspect(path: String): Map<String, Any?> {
        val file = File(path)
        if (!file.exists()) throw EngineError("INVALID_MEDIA", "missing file")
        val extractor = MediaExtractor()
        val retriever = MediaMetadataRetriever()
        try {
            try {
                extractor.setDataSource(path)
                retriever.setDataSource(path)
            } catch (e: Exception) {
                throw EngineError("INVALID_MEDIA", "cannot open")
            }
            var video: MediaFormat? = null
            var audio: MediaFormat? = null
            for (i in 0 until extractor.trackCount) {
                val f = extractor.getTrackFormat(i)
                val mime = f.getString(MediaFormat.KEY_MIME) ?: continue
                if (video == null && mime.startsWith("video/")) video = f
                if (audio == null && mime.startsWith("audio/")) audio = f
            }
            if (video == null) throw EngineError("INVALID_MEDIA", "no video track")
            val mime = video.getString(MediaFormat.KEY_MIME) ?: ""
            val decodable = MediaCodecList(MediaCodecList.REGULAR_CODECS).findDecoderForFormat(
                MediaFormat.createVideoFormat(
                    mime, video.getInteger(MediaFormat.KEY_WIDTH), video.getInteger(MediaFormat.KEY_HEIGHT),
                ).also { f ->
                    if (video.containsKey(MediaFormat.KEY_PROFILE)) f.setInteger(MediaFormat.KEY_PROFILE, video.getInteger(MediaFormat.KEY_PROFILE))
                },
            ) != null
            if (!decodable) throw EngineError("UNSUPPORTED_CODEC", mime)

            val width = video.getInteger(MediaFormat.KEY_WIDTH)
            val height = video.getInteger(MediaFormat.KEY_HEIGHT)
            val rotation = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)?.toIntOrNull() ?: 0
            val durationMs = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull()
                ?: (if (video.containsKey(MediaFormat.KEY_DURATION)) video.getLong(MediaFormat.KEY_DURATION) / 1000 else 0L)
            var fps: Double? = if (video.containsKey(MediaFormat.KEY_FRAME_RATE)) {
                try { video.getInteger(MediaFormat.KEY_FRAME_RATE).toDouble() } catch (e: Exception) { video.getFloat(MediaFormat.KEY_FRAME_RATE).toDouble() }
            } else null
            val frameCount = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_FRAME_COUNT)?.toLongOrNull()
            val countFps = if (frameCount != null && durationMs > 0) frameCount * 1000.0 / durationMs else null
            if (fps == null || fps <= 0) fps = countFps
            val vfr = if (fps != null && countFps != null && fps > 0) abs(countFps - fps) / fps > 0.1 else null

            val transfer = if (video.containsKey(MediaFormat.KEY_COLOR_TRANSFER)) video.getInteger(MediaFormat.KEY_COLOR_TRANSFER) else null
            val standard = if (video.containsKey(MediaFormat.KEY_COLOR_STANDARD)) video.getInteger(MediaFormat.KEY_COLOR_STANDARD) else null
            val isHdr = transfer == MediaFormat.COLOR_TRANSFER_ST2084 || transfer == MediaFormat.COLOR_TRANSFER_HLG

            return mapOf(
                "localPath" to path,
                "width" to width,
                "height" to height,
                "displayRotation" to ((rotation % 360) + 360) % 360,
                "durationMs" to durationMs,
                "nominalFps" to fps,
                "variableFrameRate" to vfr,
                "codec" to codecName(mime),
                "audioPresent" to (audio != null),
                "audioCodec" to audio?.getString(MediaFormat.KEY_MIME),
                "colorPrimaries" to standard?.let { standardName(it) },
                "transfer" to transfer?.let { transferName(it) },
                "isHdr" to isHdr,
                "byteSize" to file.length(),
                "videoBitrate" to retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_BITRATE)?.toLongOrNull(),
            )
        } finally {
            extractor.release()
            retriever.release()
        }
    }

    fun codecName(mime: String): String = when (mime) {
        MediaFormat.MIMETYPE_VIDEO_AVC -> "h264"
        MediaFormat.MIMETYPE_VIDEO_HEVC -> "hevc"
        MediaFormat.MIMETYPE_VIDEO_VP9 -> "vp9"
        MediaFormat.MIMETYPE_VIDEO_AV1 -> "av1"
        else -> mime.removePrefix("video/")
    }

    private fun transferName(t: Int) = when (t) {
        MediaFormat.COLOR_TRANSFER_ST2084 -> "PQ"
        MediaFormat.COLOR_TRANSFER_HLG -> "HLG"
        MediaFormat.COLOR_TRANSFER_SDR_VIDEO -> "SDR"
        MediaFormat.COLOR_TRANSFER_LINEAR -> "linear"
        else -> t.toString()
    }

    private fun standardName(s: Int) = when (s) {
        MediaFormat.COLOR_STANDARD_BT709 -> "BT709"
        MediaFormat.COLOR_STANDARD_BT2020 -> "BT2020"
        MediaFormat.COLOR_STANDARD_BT601_NTSC, MediaFormat.COLOR_STANDARD_BT601_PAL -> "BT601"
        else -> s.toString()
    }
}

/** Frame statistics for automatic preset selection (decisions in Dart). */
object FrameAnalyzer {
    fun analyze(path: String, maxFrames: Int, maxEdge: Int): Map<String, Any> {
        val meta = VideoInspector.inspect(path)
        val durationMs = (meta["durationMs"] as Number).toLong()
        val w = (meta["width"] as Number).toInt()
        val h = (meta["height"] as Number).toInt()
        val count = maxFrames.coerceIn(1, 8)
        val scale = min(1.0, maxEdge.toDouble() / max(w, h))
        val dw = max(3, (w * scale).toInt())
        val dh = max(3, (h * scale).toInt())
        val frames = mutableListOf<Map<String, Double>>()
        val r = MediaMetadataRetriever()
        try {
            r.setDataSource(path)
            for (i in 0 until count) {
                val tUs = (durationMs * 1000.0 * (i + 0.5) / count).toLong()
                val bmp = try {
                    r.getScaledFrameAtTime(tUs, MediaMetadataRetriever.OPTION_CLOSEST_SYNC, dw, dh)
                } catch (e: Exception) { null } ?: continue
                frames += stats(bmp)
                bmp.recycle()
            }
        } finally {
            r.release()
        }
        return mapOf("frames" to frames, "sourceShortEdge" to min(w, h))
    }

    fun stats(bmp: Bitmap): Map<String, Double> {
        val w = bmp.width
        val h = bmp.height
        val px = IntArray(w * h)
        bmp.getPixels(px, 0, w, 0, 0, w, h)
        val g = IntArray(w * h)
        val hist = IntArray(256)
        var sum = 0L
        for (i in px.indices) {
            val c = px[i]
            val y = ((0.2126 * ((c shr 16) and 0xFF)) + (0.7152 * ((c shr 8) and 0xFF)) + (0.0722 * (c and 0xFF))).toInt().coerceIn(0, 255)
            g[i] = y
            hist[y]++
            sum += y
        }
        return stats(g, hist, sum, w, h)
    }

    fun stats(g: IntArray, hist: IntArray, sum: Long, w: Int, h: Int): Map<String, Double> {
        val n = g.size.toDouble()
        fun percentile(q: Double): Double {
            val target = (q * n).toInt()
            var acc = 0
            for (i in 0 until 256) {
                acc += hist[i]
                if (acc > target) return i / 255.0
            }
            return 1.0
        }
        var high = 0; for (i in 250..255) high += hist[i]
        var low = 0; for (i in 0..5) low += hist[i]
        var lapSum = 0.0
        var lapSq = 0.0
        var noiseAbs = 0.0
        for (y in 1 until h - 1) {
            val r0 = (y - 1) * w; val r1 = y * w; val r2 = (y + 1) * w
            for (x in 1 until w - 1) {
                val c = g[r1 + x]
                val up = g[r0 + x]; val dn = g[r2 + x]; val lf = g[r1 + x - 1]; val rt = g[r1 + x + 1]
                val lap = (up + dn + lf + rt - 4 * c).toDouble()
                lapSum += lap; lapSq += lap * lap
                val corners = g[r0 + x - 1] + g[r0 + x + 1] + g[r2 + x - 1] + g[r2 + x + 1]
                noiseAbs += abs(corners - 2 * (up + dn + lf + rt) + 4 * c).toDouble()
            }
        }
        val interior = ((w - 2) * (h - 2)).toDouble()
        val lapMean = lapSum / interior
        return mapOf(
            "lumaMean" to sum / n / 255.0,
            "lumaP5" to percentile(0.05),
            "lumaP95" to percentile(0.95),
            "clippedHighlights" to high / n,
            "clippedShadows" to low / n,
            "laplacianVariance" to max(0.0, lapSq / interior - lapMean * lapMean),
            "noiseSigma" to sqrt(PI / 2) * noiseAbs / (6 * interior),
        )
    }
}
