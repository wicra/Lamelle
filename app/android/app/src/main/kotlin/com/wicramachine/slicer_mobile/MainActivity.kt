package com.wicramachine.slicer_mobile

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.webkit.MimeTypeMap
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

/** What `AndroidDevice` (lib/platform.dart) asks from the phone. */
class MainActivity : FlutterActivity() {
    private lateinit var channel: MethodChannel
    private val files by lazy { ModelFiles(applicationContext) }
    private val worker = Executors.newSingleThreadExecutor()
    private var texture: PlateTexture? = null
    private var pending: MethodChannel.Result? = null
    private var toSave: File? = null
    private var visible = false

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
                toSave = File(call.argument<String>("path")!!)
                val intent = Intent(Intent.ACTION_CREATE_DOCUMENT)
                    .addCategory(Intent.CATEGORY_OPENABLE)
                    .setType("application/octet-stream")
                    .putExtra(Intent.EXTRA_TITLE, call.argument<String>("name"))
                ask(SAVE, intent, result)
            }
            "share" -> share(File(call.argument<String>("path")!!), call.argument<String>("name")!!, result)
            "texture.create" -> {
                texture?.release()
                val created = PlateTexture(
                    engine.renderer,
                    call.argument<Number>("engine")!!.toLong(),
                    call.argument<Int>("width")!!,
                    call.argument<Int>("height")!!,
                )
                texture = created
                result.success(created.id)
            }
            "texture.resize" -> {
                texture?.resize(call.argument<Int>("width")!!, call.argument<Int>("height")!!)
                result.success(null)
            }
            "texture.release" -> {
                texture?.release()
                texture = null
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
        pending?.success(null)
        pending = result
        @Suppress("DEPRECATION")
        startActivityForResult(intent, code)
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        val result = pending
        if ((requestCode != PICK && requestCode != SAVE) || result == null) {
            @Suppress("DEPRECATION")
            return super.onActivityResult(requestCode, resultCode, data)
        }
        pending = null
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
                contentResolver.openOutputStream(data.data!!, "wt")!!.use { out -> toSave!!.inputStream().use { it.copyTo(out, 1 shl 16) } }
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
        worker.execute {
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
        worker.execute {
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
        texture?.release()
        texture = null
        worker.shutdown()
        super.onDestroy()
        if (isFinishing) {
            // The engine belongs to the process, and the next start makes another one. The plate was saved when the app was hidden.
            WorkService.finish(applicationContext, null)
            android.os.Process.killProcess(android.os.Process.myPid())
        }
    }

    private companion object {
        const val PICK = 71
        const val SAVE = 72
    }
}
