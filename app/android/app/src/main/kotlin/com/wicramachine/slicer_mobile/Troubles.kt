package com.wicramachine.slicer_mobile

import android.app.ActivityManager
import android.app.ApplicationExitInfo
import android.content.Context
import android.os.Build
import java.io.InputStream

/** What Android remembers of the last times the app stopped, and which phone this is. Nothing leaves the phone from here. */
object Troubles {
    /** Bytes read of what the threads were doing: the main one comes first. */
    private const val TRACE = 400_000
    private const val STOPS = 4

    fun tell(context: Context): Map<String, Any?> {
        val manager = context.getSystemService(ActivityManager::class.java)
        val memory = ActivityManager.MemoryInfo().also(manager::getMemoryInfo)
        val chip = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) "${Build.SOC_MANUFACTURER} ${Build.SOC_MODEL}" else Build.HARDWARE
        return mapOf(
            "phone" to "${Build.MANUFACTURER} ${Build.MODEL}",
            "system" to "Android ${Build.VERSION.RELEASE} (${Build.VERSION.SDK_INT})",
            "chip" to chip,
            "memory" to (memory.totalMem shr 20).toInt(),
            "stops" to if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) stops(manager) else emptyList<Any>(),
        )
    }

    @android.annotation.TargetApi(Build.VERSION_CODES.R)
    private fun stops(manager: ActivityManager) = manager.getHistoricalProcessExitReasons(null, 0, STOPS).map {
        mapOf(
            "at" to it.timestamp,
            "reason" to it.reason,
            "seen" to (it.importance <= ActivityManager.RunningAppProcessInfo.IMPORTANCE_VISIBLE),
            "memory" to (it.rss / 1024).toInt(),
            "text" to it.description,
            "trace" to runCatching { it.traceInputStream?.use { stream -> trace(stream, it.reason) } }.getOrNull(),
        )
    }

    private fun trace(stream: InputStream, reason: Int): String {
        val bytes = ByteArray(TRACE)
        var size = 0
        while (size < TRACE) {
            val read = stream.read(bytes, size, TRACE - size)
            if (read < 0) break
            size += read
        }
        if (reason != ApplicationExitInfo.REASON_CRASH_NATIVE) return String(bytes, 0, size)
        // A tombstone is not a text, but the names of the functions are in it.
        val names = StringBuilder()
        var start = 0
        for (i in 0..size) {
            if (i < size && bytes[i] in 32..126) continue
            if (i - start >= 6) names.appendLine(String(bytes, start, i - start))
            start = i + 1
        }
        return names.toString()
    }
}
