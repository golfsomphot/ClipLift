package com.videoenhance.video_enhancer_native

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.RectF
import android.media.MediaMetadataRetriever
import android.opengl.EGL14
import android.opengl.EGLConfig
import android.opengl.GLES20
import android.opengl.GLUtils
import androidx.media3.common.util.GlProgram
import androidx.media3.common.util.GlUtil
import androidx.media3.common.util.UnstableApi
import java.io.File
import java.io.FileOutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder

/**
 * Renders preview stills: decode exact frame → geometry (same layout rules as
 * export) → [EnhanceShader] in an offscreen EGL context → JPEG.
 */
@UnstableApi
object PreviewRenderer {
    @Synchronized
    fun renderFrame(args: Map<*, *>): Map<String, Any> {
        val source = args["sourcePath"] as? String ?: throw EngineError("INVALID_MEDIA", "missing source")
        val outputPath = args["outputPath"] as? String ?: throw EngineError("INVALID_MEDIA", "missing output")
        val width = (args["width"] as? Number)?.toInt() ?: 0
        val height = (args["height"] as? Number)?.toInt() ?: 0
        if (width <= 0 || height <= 0) throw EngineError("INVALID_MEDIA", "bad size")
        val positionMs = (args["positionMs"] as? Number)?.toLong() ?: 0L
        val aspect = args["aspectMode"] as? String ?: "original"
        val params = FilterParams.fromMap(args["filter"] as? Map<*, *>)

        val frame = decodeFrame(source, positionMs)
        val laidOut = layout(frame, width, height, aspect)
        if (laidOut !== frame) frame.recycle()
        val result = if (params.isIdentity) laidOut else renderGl(laidOut, params).also { laidOut.recycle() }
        val file = File(outputPath)
        file.parentFile?.mkdirs()
        FileOutputStream(file).use { result.compress(Bitmap.CompressFormat.JPEG, 92, it) }
        result.recycle()
        return mapOf("path" to outputPath, "width" to width, "height" to height, "positionMs" to positionMs)
    }

    /** Exact-time frame in display orientation. */
    fun decodeFrame(path: String, positionMs: Long): Bitmap {
        val r = MediaMetadataRetriever()
        try {
            r.setDataSource(path)
            val rotation = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)?.toIntOrNull() ?: 0
            val w = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toIntOrNull() ?: 0
            val h = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toIntOrNull() ?: 0
            val bmp = r.getFrameAtTime(positionMs * 1000, MediaMetadataRetriever.OPTION_CLOSEST)
                ?: throw EngineError("INVALID_MEDIA", "frame decode failed")
            // Some decoders return storage orientation; rotate when the
            // bitmap still has the storage aspect for a 90/270 source.
            // (180° cannot be detected this way; verify on devices.)
            val swaps = rotation % 180 != 0
            val looksUnrotated = swaps && w != h && (bmp.width > bmp.height) == (w > h)
            if (!looksUnrotated) return bmp
            val m = Matrix().apply { postRotate(rotation.toFloat()) }
            val rotated = Bitmap.createBitmap(bmp, 0, 0, bmp.width, bmp.height, m, true)
            if (rotated !== bmp) bmp.recycle()
            return rotated
        } catch (e: EngineError) {
            throw e
        } catch (e: Exception) {
            throw EngineError("INVALID_MEDIA", "retriever failed")
        } finally {
            r.release()
        }
    }

    /** Same rules as Media3 Presentation: fit (letterbox) or fill/crop. */
    fun layout(src: Bitmap, outW: Int, outH: Int, aspect: String): Bitmap {
        val sx = outW.toFloat() / src.width
        val sy = outH.toFloat() / src.height
        val scale = if (aspect == "fit916") minOf(sx, sy) else maxOf(sx, sy)
        val dw = src.width * scale
        val dh = src.height * scale
        val out = Bitmap.createBitmap(outW, outH, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(out)
        canvas.drawColor(Color.BLACK)
        val left = (outW - dw) / 2f
        val top = (outH - dh) / 2f
        canvas.drawBitmap(src, null, RectF(left, top, left + dw, top + dh), Paint(Paint.FILTER_BITMAP_FLAG))
        return out
    }

    fun renderGl(input: Bitmap, params: FilterParams): Bitmap {
        val w = input.width
        val h = input.height
        val display = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY)
        val version = IntArray(2)
        check(EGL14.eglInitialize(display, version, 0, version, 1)) { "eglInitialize" }
        val attribs = intArrayOf(
            EGL14.EGL_RED_SIZE, 8, EGL14.EGL_GREEN_SIZE, 8, EGL14.EGL_BLUE_SIZE, 8, EGL14.EGL_ALPHA_SIZE, 8,
            EGL14.EGL_RENDERABLE_TYPE, EGL14.EGL_OPENGL_ES2_BIT, EGL14.EGL_SURFACE_TYPE, EGL14.EGL_PBUFFER_BIT,
            EGL14.EGL_NONE,
        )
        val configs = arrayOfNulls<EGLConfig>(1)
        val num = IntArray(1)
        check(EGL14.eglChooseConfig(display, attribs, 0, configs, 0, 1, num, 0) && num[0] > 0) { "eglChooseConfig" }
        val ctx = EGL14.eglCreateContext(
            display, configs[0], EGL14.EGL_NO_CONTEXT, intArrayOf(EGL14.EGL_CONTEXT_CLIENT_VERSION, 2, EGL14.EGL_NONE), 0,
        )
        val surface = EGL14.eglCreatePbufferSurface(
            display, configs[0], intArrayOf(EGL14.EGL_WIDTH, w, EGL14.EGL_HEIGHT, h, EGL14.EGL_NONE), 0,
        )
        try {
            check(EGL14.eglMakeCurrent(display, surface, surface, ctx)) { "eglMakeCurrent" }
            val tex = IntArray(1)
            GLES20.glGenTextures(1, tex, 0)
            GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, tex[0])
            GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_MIN_FILTER, GLES20.GL_LINEAR)
            GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_MAG_FILTER, GLES20.GL_LINEAR)
            GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_WRAP_S, GLES20.GL_CLAMP_TO_EDGE)
            GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_WRAP_T, GLES20.GL_CLAMP_TO_EDGE)
            GLUtils.texImage2D(GLES20.GL_TEXTURE_2D, 0, input, 0)
            GLES20.glViewport(0, 0, w, h)

            val program = GlProgram(EnhanceShader.VERTEX, EnhanceShader.FRAGMENT)
            program.setBufferAttribute(
                "aFramePosition", GlUtil.getNormalizedCoordinateBounds(), GlUtil.HOMOGENEOUS_COORDINATE_VECTOR_SIZE,
            )
            program.use()
            program.setSamplerTexIdUniform("uTexSampler", tex[0], 0)
            program.setFloatsUniform("uTexelSize", floatArrayOf(1f / w, 1f / h))
            program.setFloatUniform("uScale", EnhanceShader.scaleFor(w, h))
            program.setFloatUniform("uSharpen", params.sharpen)
            program.setFloatUniform("uDenoise", params.denoise)
            program.setFloatUniform("uClarity", params.clarity)
            program.setFloatUniform("uContrast", params.contrast)
            program.setFloatUniform("uSaturation", params.saturation)
            program.setFloatUniform("uExposure", params.exposureEv)
            program.bindAttributesAndUniforms()
            GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)

            // Texture row 0 (bitmap top) maps to framebuffer bottom, and
            // glReadPixels starts at the bottom row → rows come out top-first.
            val buf = ByteBuffer.allocateDirect(w * h * 4).order(ByteOrder.nativeOrder())
            GLES20.glReadPixels(0, 0, w, h, GLES20.GL_RGBA, GLES20.GL_UNSIGNED_BYTE, buf)
            program.delete()
            GLES20.glDeleteTextures(1, tex, 0)
            buf.rewind()
            val out = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
            out.copyPixelsFromBuffer(buf)
            return out
        } finally {
            EGL14.eglMakeCurrent(display, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT)
            EGL14.eglDestroySurface(display, surface)
            EGL14.eglDestroyContext(display, ctx)
        }
    }
}
