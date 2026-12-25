package com.wicramachine.slicer_mobile

import android.content.Context
import android.net.Uri
import android.provider.OpenableColumns
import java.io.File
import java.io.InputStream
import java.util.zip.ZipInputStream

/** Copies what other apps give (downloads, messages) where the engine can read it. */
class ModelFiles(private val context: Context) {
    private val folder = File(context.cacheDir, "opened")
    private var count = 0

    init {
        folder.deleteRecursively()
    }

    /** One file, or every model of a zip archive. */
    fun copy(uri: Uri): List<Map<String, String>> {
        val input = context.contentResolver.openInputStream(uri) ?: return emptyList()
        return input.buffered().use { stream ->
            stream.mark(4)
            val zipped = stream.read() == 'P'.code && stream.read() == 'K'.code
            stream.reset()
            var name = nameOf(uri)
            val extension = name.substringAfterLast('.', "").lowercase()
            when {
                extension == "zip" -> unzip(stream)
                extension in MODELS -> listOf(write(name, stream))
                else -> {
                    // Some apps hide the name: a 3MF is a zip archive, an STL is not.
                    name = name.ifEmpty { "modele" } + if (zipped) ".3mf" else ".stl"
                    listOf(write(name, stream))
                }
            }
        }
    }

    private fun unzip(stream: InputStream): List<Map<String, String>> {
        val files = mutableListOf<Map<String, String>>()
        ZipInputStream(stream).use { zip ->
            while (true) {
                val entry = zip.nextEntry ?: break
                val name = entry.name.substringAfterLast('/')
                val hidden = name.startsWith(".") || entry.name.startsWith("__MACOSX")
                if (!entry.isDirectory && !hidden && name.substringAfterLast('.', "").lowercase() in MODELS) files += write(name, zip)
            }
        }
        return files
    }

    private fun write(name: String, stream: InputStream): Map<String, String> {
        val safe = name.replace(Regex("[/\\\\\\u0000]"), "_")
        val target = File(File(folder, "${count++}").apply { mkdirs() }, safe)
        target.outputStream().use { stream.copyTo(it, 1 shl 16) }
        return mapOf("path" to target.path, "name" to safe)
    }

    private fun nameOf(uri: Uri): String {
        if (uri.scheme == "content") {
            context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
                if (it.moveToFirst() && !it.isNull(0)) return it.getString(0)
            }
        }
        return uri.lastPathSegment?.substringAfterLast('/') ?: ""
    }

    private companion object {
        val MODELS = setOf("stl", "3mf", "obj", "amf", "svg", "step", "stp")
    }
}
