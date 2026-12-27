package com.wicramachine.slicer_mobile

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import android.util.Log

/**
 * Keeps the app alive and awake while it follows a print, behind a notification that says how far it is. The app itself goes on asking
 * the printer: see `PrintFollow` (lib/state/follow.dart).
 */
class FollowService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val notification = shown ?: progress(this, "", "", null)
        if (Build.VERSION.SDK_INT >= 29) startForeground(ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE)
        else startForeground(ID, notification)
        up = true
        if (!running) stopSelf()
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        up = false
        super.onDestroy()
    }

    companion object {
        /** What the notifications open: the page of the printer. */
        const val RECALL = "com.wicramachine.slicer_mobile.RECALL"
        private const val ID = 3
        private const val ALERT = 4
        private const val PRINT = "print"
        private const val ALERTS = "alerts"
        private var awake: PowerManager.WakeLock? = null
        private var shown: Notification? = null
        private var told: String? = null
        var running = false
            private set

        /** See [WorkService]. */
        private var up = false

        /** False when the phone may not show it. Only an app on the screen may begin. The app calls it now and then, or it falls asleep. */
        fun update(context: Context, title: String, text: String, percent: Int?): Boolean {
            if (!manager(context).areNotificationsEnabled()) return false
            WorkService.clear(context) // "the print has started": this says more
            val news = "$title $text $percent"
            val fresh = news != told
            if (fresh) shown = progress(context, title, text, percent)
            told = news
            if (running) {
                if (fresh) manager(context).notify(ID, shown)
            } else running = runCatching { context.startForegroundService(Intent(context, FollowService::class.java)) }
                .onFailure { Log.w("slicer", "print not followed", it) }.isSuccess
            // It ends by itself if the app says nothing more.
            val lock = awake ?: (context.getSystemService(Context.POWER_SERVICE) as PowerManager)
                .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "slicer:print").also {
                    it.setReferenceCounted(false)
                    awake = it
                }
            if (running) lock.acquire(AWAKE)
            return running
        }

        fun finish(context: Context) {
            running = false
            if (up) context.stopService(Intent(context, FollowService::class.java))
            up = false
            shown = null
            told = null
            awake?.takeIf { it.isHeld }?.release()
        }

        fun alert(context: Context, title: String, text: String, about: String) {
            WorkService.clear(context)
            manager(context).notify(
                about,
                ALERT,
                builder(context, ALERTS, title, text).setStyle(Notification.BigTextStyle().bigText(text)).setAutoCancel(true).build(),
            )
        }

        private const val AWAKE = 10 * 60 * 1000L

        private fun manager(context: Context): NotificationManager {
            val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            manager.createNotificationChannel(NotificationChannel(PRINT, "Impression suivie", NotificationManager.IMPORTANCE_LOW))
            manager.createNotificationChannel(NotificationChannel(ALERTS, "Fin ou arrêt d’une impression", NotificationManager.IMPORTANCE_HIGH))
            return manager
        }

        private fun builder(context: Context, channel: String, title: String, text: String): Notification.Builder {
            val open = Intent(context, MainActivity::class.java).setAction(RECALL).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP)
            return Notification.Builder(context, channel)
                .setSmallIcon(R.drawable.ic_notification)
                .setContentTitle(title)
                .setContentText(text)
                .setContentIntent(PendingIntent.getActivity(context, 1, open, PendingIntent.FLAG_IMMUTABLE))
        }

        private fun progress(context: Context, title: String, text: String, percent: Int?): Notification {
            manager(context)
            val news = builder(context, PRINT, title, text)
            if ('\n' in text) news.setStyle(Notification.BigTextStyle().bigText(text)) // several prints, a line each
            return news.setProgress(100, percent ?: 0, percent == null).setOngoing(true).setOnlyAlertOnce(true).build()
        }
    }
}
