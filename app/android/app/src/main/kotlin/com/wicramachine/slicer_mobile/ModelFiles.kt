package com.wicramachine.slicer_mobile

import android.content.Context
import android.net.Uri
import android.provider.OpenableColumns
import java.io.File

/** Copies what other apps give (downloads, messages) where the engine can read it. What it is, the app finds out. */
class ModelFiles(private val context: Context) {
    private val folder = File(context.cacheDir, "opened")
    private var count = 0

    init {
        folder.deleteRecursively()
    }

    fun copy(uri: Uri): Map<String, String>? {
        val input = context.contentResolver.openInputStream(uri) ?: return null
        val name = nameOf(uri).replace(Regex("[/\\\\\\u0000]"), "_").ifEmpty { "modele" }
        val target = File(File(folder, "${count++}").apply { mkdirs() }, name)
        input.use { from -> target.outputStream().use { from.copyTo(it, 1 shl 16) } }
        return mapOf("path" to target.path, "name" to name)
    }

    private fun nameOf(uri: Uri): String {
        if (uri.scheme == "content") {
            context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
                if (it.moveToFirst() && !it.isNull(0)) return it.getString(0)
            }
        }
        return uri.lastPathSegment?.substringAfterLast('/') ?: ""
    }
}
