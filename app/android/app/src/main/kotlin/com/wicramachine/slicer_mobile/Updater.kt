package com.wicramachine.slicer_mobile

import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.BroadcastReceiver
import android.content.ClipData
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.PersistableBundle
import android.provider.Settings
import androidx.core.content.FileProvider
import java.io.File
import java.lang.ref.WeakReference
import kotlin.concurrent.thread

/**
 * Replaces the app with its next version, which lib/state/updates.dart fetched and checked. Android itself refuses a file that is
 * not signed with the key of this app.
 */
object Updater {
    private const val JOB = 1
    private const val NOTE = 3
    private const val CHANNEL = "updates"

    /** The screen of the app while the user is in front of it. */
    var screen: WeakReference<Activity>? = null

    /** Who waits for the end of the installation. */
    @Volatile private var waiting: ((String?) -> Unit)? = null

    fun mayInstall(context: Context) = context.packageManager.canRequestPackageInstalls()

    fun permission(context: Context) = Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${context.packageName}"))

    /** With the installer of the phone, for those that refuse the other way. */
    fun open(activity: Activity, file: File) {
        val uri = FileProvider.getUriForFile(activity, "${activity.packageName}.files", file)
        val view = Intent(Intent.ACTION_VIEW)
            .setDataAndType(uri, "application/vnd.android.package-archive")
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        view.clipData = ClipData.newRawUri(file.name, uri)
        activity.startActivity(view)
    }

    /**
     * Hands the file over to Android, which stops the app at the end. [done] is only called when it did not work, with the
     * reason, or null when the user said no. [asked]: they are in front of the phone, and want the app back.
     */
    fun install(context: Context, file: File, asked: Boolean, done: (String?) -> Unit) {
        waiting?.invoke(null)
        waiting = null
        refusal(context, file)?.let { return done(it) }
        val installer = context.packageManager.packageInstaller
        // Those the user never answered.
        installer.mySessions.forEach { runCatching { installer.abandonSession(it.sessionId) } }
        val wish = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL).apply {
            setAppPackageName(context.packageName)
            setSize(file.length())
            if (Build.VERSION.SDK_INT >= 31) setRequireUserAction(PackageInstaller.SessionParams.USER_ACTION_NOT_REQUIRED)
        }
        val id = installer.createSession(wish)
        installer.openSession(id).use { session ->
            session.openWrite("app", 0, file.length()).use { out ->
                file.inputStream().use { it.copyTo(out, 1 shl 16) }
                session.fsync(out)
            }
            memory(context).edit().putLong("asked", if (asked) System.currentTimeMillis() else 0).commit()
            waiting = done
            // Android writes its answer in this intent.
            val mutable = if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0
            val answer = PendingIntent.getBroadcast(context, id, Intent(context, UpdateReceiver::class.java), PendingIntent.FLAG_UPDATE_CURRENT or mutable)
            session.commit(answer.intentSender)
        }
    }

    /** What Android would refuse in the end, with a clear reason. */
    private fun refusal(context: Context, file: File): String? {
        val packages = context.packageManager
        val next = packages.getPackageArchiveInfo(file.path, PackageManager.GET_SIGNING_CERTIFICATES) ?: return "invalid"
        val now = packages.getPackageInfo(context.packageName, PackageManager.GET_SIGNING_CERTIFICATES)
        if (next.packageName != now.packageName) return "invalid"
        if (next.longVersionCode < now.longVersionCode) return "older"
        // Android 9 does not tell the key of a file.
        val theirs = next.signingInfo?.apkContentsSigners?.toSet() ?: return null
        return if (theirs == now.signingInfo?.apkContentsSigners?.toSet()) null else "conflict"
    }

    fun answered(context: Context, answer: Intent) {
        val status = answer.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)
        if (status == PackageInstaller.STATUS_PENDING_USER_ACTION) {
            @Suppress("DEPRECATION") val question = answer.getParcelableExtra<Intent>(Intent.EXTRA_INTENT)
            val screen = screen?.get()
            if (screen != null && question != null) return screen.startActivity(question)
            // Nobody to answer: the app will ask when it is opened.
            runCatching { context.packageManager.packageInstaller.abandonSession(answer.getIntExtra(PackageInstaller.EXTRA_SESSION_ID, 0)) }
        }
        val reason = when (status) {
            PackageInstaller.STATUS_SUCCESS, PackageInstaller.STATUS_FAILURE_ABORTED, PackageInstaller.STATUS_PENDING_USER_ACTION -> null
            PackageInstaller.STATUS_FAILURE_BLOCKED -> "blocked"
            PackageInstaller.STATUS_FAILURE_CONFLICT -> "conflict"
            PackageInstaller.STATUS_FAILURE_INCOMPATIBLE -> "incompatible"
            PackageInstaller.STATUS_FAILURE_INVALID -> "invalid"
            PackageInstaller.STATUS_FAILURE_STORAGE -> "storage"
            else -> "failed"
        }
        waiting?.invoke(reason)
        waiting = null
    }

    /** Lets Android install [path] while nobody uses the phone. False when it cannot without the user. */
    fun later(context: Context, path: String?): Boolean {
        val jobs = context.getSystemService(JobScheduler::class.java)
        if (path == null || Build.VERSION.SDK_INT < 31 || !mayInstall(context)) {
            jobs.cancel(JOB)
            return false
        }
        val job = JobInfo.Builder(JOB, ComponentName(context, UpdateJob::class.java))
            .setRequiresDeviceIdle(true)
            .setExtras(PersistableBundle().apply { putString("path", path) })
        return jobs.schedule(job.build()) == JobScheduler.RESULT_SUCCESS
    }

    /** This is the new version, which was just put in place. */
    fun replaced(context: Context) {
        val asked = memory(context).getLong("asked", 0)
        memory(context).edit().remove("asked").apply()
        // Android does not open it again by itself. Installed at night, it says so when it is opened.
        if (System.currentTimeMillis() - asked > 10 * 60 * 1000) return
        val open = Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        val note = Notification.Builder(context, CHANNEL)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle("La nouvelle version est installée")
            .setContentText("Touchez pour rouvrir l’app.")
            .setContentIntent(PendingIntent.getActivity(context, 0, open, PendingIntent.FLAG_IMMUTABLE))
            .setAutoCancel(true)
        val channel = NotificationChannel(CHANNEL, "Mises à jour", NotificationManager.IMPORTANCE_HIGH).apply { setSound(null, null) }
        notes(context).apply {
            createNotificationChannel(channel)
            notify(NOTE, note.build())
        }
    }

    fun clear(context: Context) = notes(context).cancel(NOTE)

    private fun notes(context: Context) = context.getSystemService(NotificationManager::class.java)

    private fun memory(context: Context) = context.getSharedPreferences("updates", Context.MODE_PRIVATE)
}

/** What Android answers to an installation, and the first sign of life of a new version. */
class UpdateReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) =
        if (intent.action == Intent.ACTION_MY_PACKAGE_REPLACED) Updater.replaced(context) else Updater.answered(context, intent)
}

/** The phone has not been used for a while. */
class UpdateJob : JobService() {
    override fun onStartJob(job: JobParameters): Boolean {
        val file = File(job.extras.getString("path")!!)
        if (!file.exists() || Updater.screen?.get() != null || WorkService.running) return false
        thread {
            runCatching { Updater.install(applicationContext, file, asked = false) { jobFinished(job, false) } }.onFailure { jobFinished(job, false) }
        }
        return true
    }

    override fun onStopJob(job: JobParameters) = false
}
