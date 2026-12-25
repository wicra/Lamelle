package com.wicramachine.slicer_mobile

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.util.Log
import android.webkit.MimeTypeMap
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/**
 * What outlives the activity. Android makes a new activity when the wallpaper, the theme or the font of the phone changes:
 * the app must not start again, all the more as the slicing engine belongs to the process.
 */
private object Kept {
    var flutter: FlutterEngine? = null
    var texture: PlateTexture? = null
    var files: ModelFiles? = null
    var toSave: File? = null

    /** Who waits for the choice of a file, made in another app. */
    var pending: MethodChannel.Result? = null
    val worker: ExecutorService = Executors.newSingleThreadExecutor()
}

/** What `AndroidDevice` (lib/platform.dart) asks from the phone. */
class MainActivity : FlutterActivity() {
    private lateinit var channel: MethodChannel
    private val files get() = Kept.files ?: ModelFiles(applicationContext).also { Kept.files = it }
    private var visible = false

    override fun provideFlutterEngine(context: Context): FlutterEngine =
        Kept.flutter?.also { Log.i("slicer", "screen made again") } ?: FlutterEngine(context.applicationContext).also { Kept.flutter = it }

    override fun shouldDestroyEngineWithHost() = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // The intent comes back with a recreated activity: it was already handled.
        if (savedInstanceState == null) open(intent)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "slicer/device")
        channel.setMethodCallHandler { call, result ->
            try {
                handle(flutterEngine, call, result)
            } catch (e: Exception) {
                result.error("failed", e.message ?: e.toString(), null)
            }
        }
    }

    private fun handle(engine: FlutterEngine, call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "folders" -> result.success(mapOf("data" to filesDir.path, "cache" to cacheDir.path))
            "pick" -> {
                val intent = Intent(Intent.ACTION_OPEN_DOCUMENT)
                    .addCategory(Intent.CATEGORY_OPENABLE)
                    .setType("*/*")
                    .putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
                ask(PICK, intent, result)
            }
            "save" -> {
                Kept.toSave = File(call.argument<String>("path")!!)
                val intent = Intent(Intent.ACTION_CREATE_DOCUMENT)
                    .addCategory(Intent.CATEGORY_OPENABLE)
                    .setType("application/octet-stream")
                    .putExtra(Intent.EXTRA_TITLE, call.argument<String>("name"))
                ask(SAVE, intent, result)
            }
            "share" -> share(File(call.argument<String>("path")!!), call.argument<String>("name")!!, result)
            "texture.create" -> {
                Kept.texture?.release()
                val created = PlateTexture(
                    engine.renderer,
                    call.argument<Number>("engine")!!.toLong(),
                    call.argument<Int>("width")!!,
                    call.argument<Int>("height")!!,
                )
                Kept.texture = created
                result.success(created.id)
            }
            "texture.resize" -> {
                Kept.texture?.resize(call.argument<Int>("width")!!, call.argument<Int>("height")!!)
                result.success(null)
            }
            "texture.release" -> {
                Kept.texture?.release()
                Kept.texture = null
                result.success(null)
            }
            "working" -> {
                val percent = call.argument<Int>("percent")
                val title = call.argument<String>("title")!!
                if (percent != null) {
                    allowNotifications()
                    WorkService.update(applicationContext, title, percent)
                } else {
                    WorkService.finish(applicationContext, title.takeIf { it.isNotEmpty() && !visible })
                }
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    // ---- Files

    private fun ask(code: Int, intent: Intent, result: MethodChannel.Result) {
        Kept.pending?.success(null)
        Kept.pending = result
        @Suppress("DEPRECATION")
        startActivityForResult(intent, code)
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        val result = Kept.pending
        if ((requestCode != PICK && requestCode != SAVE) || result == null) {
            @Suppress("DEPRECATION")
            return super.onActivityResult(requestCode, resultCode, data)
        }
        Kept.pending = null
        if (resultCode != Activity.RESULT_OK || data == null) {
            result.success(if (requestCode == PICK) emptyList<Any>() else false)
            return
        }
        inBackground(result) {
            if (requestCode == PICK) {
                val clip = data.clipData
                val chosen = if (clip != null) (0 until clip.itemCount).map { clip.getItemAt(it).uri } else listOfNotNull(data.data)
                chosen.flatMap(files::copy)
            } else {
                contentResolver.openOutputStream(data.data!!, "wt")!!.use { out -> Kept.toSave!!.inputStream().use { it.copyTo(out, 1 shl 16) } }
                true
            }
        }
    }

    private fun share(source: File, name: String, result: MethodChannel.Result) = inBackground(result) {
        // Under its own name, which the receiving app shows.
        val folder = File(cacheDir, "shared").apply {
            deleteRecursively()
            mkdirs()
        }
        val copy = source.copyTo(File(folder, name.replace(Regex("[/\\\\]"), "_")))
        val uri = FileProvider.getUriForFile(this, "$packageName.files", copy)
        val type = MimeTypeMap.getSingleton().getMimeTypeFromExtension(copy.extension.lowercase()) ?: "application/octet-stream"
        val send = Intent(Intent.ACTION_SEND).setType(type).putExtra(Intent.EXTRA_STREAM, uri).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        send.clipData = android.content.ClipData.newRawUri(name, uri)
        runOnUiThread { startActivity(Intent.createChooser(send, name)) }
        null
    }

    private fun inBackground(result: MethodChannel.Result, work: () -> Any?) {
        Kept.worker.execute {
            val outcome = runCatching(work)
            runOnUiThread { outcome.fold(result::success) { result.error("failed", it.message ?: it.toString(), null) } }
        }
    }

    // ---- Files opened from another app

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        open(intent)
    }

    private fun open(intent: Intent?) {
        val given: List<Uri> = when (intent?.action) {
            Intent.ACTION_VIEW -> listOfNotNull(intent.data)
            Intent.ACTION_SEND, Intent.ACTION_SEND_MULTIPLE -> {
                val clip = intent.clipData
                if (clip != null) (0 until clip.itemCount).mapNotNull { clip.getItemAt(it).uri } else emptyList()
            }
            else -> emptyList()
        }
        if (given.isEmpty()) return
        Kept.worker.execute {
            for (uri in given) {
                val copies = runCatching { files.copy(uri) }.getOrDefault(emptyList())
                // Dart keeps the messages until it listens.
                runOnUiThread { copies.forEach { channel.invokeMethod("opened", it) } }
            }
        }
    }

    // ---- Life

    private fun allowNotifications() {
        if (Build.VERSION.SDK_INT < 33 || checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED) return
        val memory = getPreferences(MODE_PRIVATE)
        if (memory.getBoolean("asked", false)) return
        memory.edit().putBoolean("asked", true).apply()
        requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 0)
    }

    override fun onResume() {
        super.onResume()
        visible = true
        WorkService.clear(this)
    }

    override fun onPause() {
        visible = false
        super.onPause()
    }

    override fun onDestroy() {
        super.onDestroy()
        if (isFinishing) {
            // The next start makes another engine, in another process. The plate was saved when the app was hidden.
            WorkService.finish(applicationContext, null)
            android.os.Process.killProcess(android.os.Process.myPid())
        }
    }

    private companion object {
        const val PICK = 71
        const val SAVE = 72
    }
}
