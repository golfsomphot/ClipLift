package com.videoenhance.video_enhancer_native

import android.app.Activity
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.view.WindowManager
import android.webkit.MimeTypeMap
import androidx.media3.common.util.UnstableApi
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry
import java.io.File
import java.io.IOException
import java.util.concurrent.Executors

@UnstableApi
class VideoEnhancerNativePlugin :
    FlutterPlugin, MethodChannel.MethodCallHandler, EventChannel.StreamHandler, ActivityAware,
    PluginRegistry.ActivityResultListener {

    private lateinit var context: Context
    private lateinit var methods: MethodChannel
    private lateinit var events: EventChannel
    private lateinit var engine: ExportEngine
    private var sink: EventChannel.EventSink? = null
    private var activity: Activity? = null
    private var binding: ActivityPluginBinding? = null
    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newFixedThreadPool(2)
    private var pendingPick: Pair<MethodChannel.Result, String>? = null

    override fun onAttachedToEngine(b: FlutterPlugin.FlutterPluginBinding) {
        context = b.applicationContext
        methods = MethodChannel(b.binaryMessenger, "video_enhancer_native/methods")
        events = EventChannel(b.binaryMessenger, "video_enhancer_native/events")
        methods.setMethodCallHandler(this)
        events.setStreamHandler(this)
        engine = ExportEngine(context)
        engine.eventSink = { e -> main.post { sink?.success(e) } }
    }

    override fun onDetachedFromEngine(b: FlutterPlugin.FlutterPluginBinding) {
        methods.setMethodCallHandler(null)
        events.setStreamHandler(null)
        worker.shutdown()
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) { sink = events }
    override fun onCancel(arguments: Any?) { sink = null }

    // ActivityAware
    override fun onAttachedToActivity(b: ActivityPluginBinding) {
        activity = b.activity
        binding = b
        b.addActivityResultListener(this)
    }
    override fun onDetachedFromActivityForConfigChanges() = onDetachedFromActivity()
    override fun onReattachedToActivityForConfigChanges(b: ActivityPluginBinding) = onAttachedToActivity(b)
    override fun onDetachedFromActivity() {
        binding?.removeActivityResultListener(this)
        binding = null
        activity = null
    }

    private fun background(result: MethodChannel.Result, body: () -> Any?) {
        worker.execute {
            try {
                val v = body()
                main.post { result.success(v) }
            } catch (e: EngineError) {
                main.post { result.error(e.code, e.message, null) }
            } catch (e: Exception) {
                main.post { result.error("UNKNOWN", e.javaClass.simpleName, null) }
            }
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val args = (call.arguments as? Map<*, *>) ?: emptyMap<Any, Any>()
        when (call.method) {
            "pickVideo" -> pickVideo(args["destinationDir"] as? String, result)
            "inspect" -> background(result) { VideoInspector.inspect(args["path"] as? String ?: "") }
            "analyze" -> background(result) {
                FrameAnalyzer.analyze(
                    args["path"] as? String ?: "",
                    (args["maxFrames"] as? Number)?.toInt() ?: 8,
                    (args["maxEdge"] as? Number)?.toInt() ?: 360,
                )
            }
            "renderFrame" -> background(result) { PreviewRenderer.renderFrame(args) }
            "capabilities" -> background(result) {
                @Suppress("UNCHECKED_CAST")
                ExportEngine.capabilities(context, (args["candidates"] as? List<Map<*, *>>) ?: emptyList())
            }
            "startExport" -> {
                // Inspect off the main thread, then start Transformer on main.
                worker.execute {
                    try {
                        val request = ExportRequest.fromMap(args)
                        VideoInspector.inspect(request.sourcePath) // fail fast on bad input
                        main.post {
                            try {
                                result.success(engine.start(request))
                            } catch (e: EngineError) {
                                result.error(e.code, e.message, null)
                            } catch (e: Exception) {
                                result.error("EXPORT_FAILED", e.javaClass.simpleName, null)
                            }
                        }
                    } catch (e: EngineError) {
                        main.post { result.error(e.code, e.message, null) }
                    }
                }
            }
            "getJobStatus" -> result.success(engine.status(args["jobId"] as? String ?: ""))
            "cancelExport" -> {
                engine.cancel(args["jobId"] as? String ?: "")
                result.success(null)
            }
            "saveToGallery" -> background(result) { saveToGallery(args["path"] as? String ?: ""); null }
            "setKeepScreenOn" -> {
                val enabled = args["enabled"] as? Boolean ?: false
                activity?.window?.let {
                    if (enabled) it.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    else it.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                }
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    // region picker

    private fun pickVideo(destinationDir: String?, result: MethodChannel.Result) {
        val act = activity
        if (act == null || destinationDir == null) {
            result.error("UNKNOWN", "no activity", null)
            return
        }
        pendingPick?.first?.success(null)
        pendingPick = result to destinationDir
        // System Photo Picker on Android 13+ (and via SDK extensions on 11+);
        // document picker otherwise.
        val usePhotoPicker = Build.VERSION.SDK_INT >= 33 ||
            (Build.VERSION.SDK_INT >= 30 && android.os.ext.SdkExtensions.getExtensionVersion(Build.VERSION_CODES.R) >= 2)
        val intent = if (usePhotoPicker) {
            Intent(MediaStore.ACTION_PICK_IMAGES).setType("video/*")
        } else {
            Intent(Intent.ACTION_GET_CONTENT).setType("video/*").addCategory(Intent.CATEGORY_OPENABLE)
        }
        act.startActivityForResult(intent, PICK_REQUEST)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != PICK_REQUEST) return false
        val (result, dir) = pendingPick ?: return true
        pendingPick = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            result.success(null) // PICK_CANCELLED → silent
            return true
        }
        background(result) { copyToWorkspace(uri, dir) }
        return true
    }

    private fun copyToWorkspace(uri: Uri, dir: String): String {
        val mime = context.contentResolver.getType(uri) ?: "video/mp4"
        val ext = MimeTypeMap.getSingleton().getExtensionFromMimeType(mime) ?: "mp4"
        val dest = File(dir, "source.$ext")
        dest.parentFile?.mkdirs()
        try {
            context.contentResolver.openInputStream(uri).use { input ->
                if (input == null) throw EngineError("INVALID_MEDIA", "cannot open uri")
                dest.outputStream().use { input.copyTo(it, 1 shl 16) }
            }
        } catch (e: IOException) {
            dest.delete()
            throw EngineError(if (context.cacheDir.usableSpace < 20_000_000) "STORAGE_FULL" else "INVALID_MEDIA", "copy failed")
        }
        return dest.absolutePath
    }

    // endregion

    /** MediaStore insert with IS_PENDING; failed inserts are removed. */
    private fun saveToGallery(path: String) {
        val file = File(path)
        if (!file.exists()) throw EngineError("INVALID_MEDIA", "missing file")
        val resolver = context.contentResolver
        val values = ContentValues().apply {
            put(MediaStore.Video.Media.DISPLAY_NAME, file.name)
            put(MediaStore.Video.Media.MIME_TYPE, "video/mp4")
            put(MediaStore.Video.Media.RELATIVE_PATH, Environment.DIRECTORY_MOVIES + "/ClipLift")
            put(MediaStore.Video.Media.IS_PENDING, 1)
        }
        val collection = MediaStore.Video.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        val item = resolver.insert(collection, values) ?: throw EngineError("EXPORT_FAILED", "insert failed")
        try {
            resolver.openOutputStream(item).use { out ->
                if (out == null) throw IOException("no stream")
                file.inputStream().use { it.copyTo(out, 1 shl 16) }
            }
            values.clear()
            values.put(MediaStore.Video.Media.IS_PENDING, 0)
            resolver.update(item, values, null, null)
        } catch (e: Exception) {
            resolver.delete(item, null, null)
            if (e is SecurityException) throw EngineError("PERMISSION_DENIED", "denied")
            throw EngineError("EXPORT_FAILED", "save failed")
        }
    }

    companion object {
        private const val PICK_REQUEST = 0x5645
    }
}
