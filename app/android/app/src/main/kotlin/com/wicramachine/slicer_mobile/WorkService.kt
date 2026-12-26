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

/** Keeps slicing alive, screen off or app hidden, behind a notification with its progress. */
class WorkService : Service() {
    private var awake: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val notification = notification(this, intent?.getStringExtra("title") ?: "", intent?.getIntExtra("percent", 0) ?: 0)
        if (Build.VERSION.SDK_INT >= 29) startForeground(ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
        else startForeground(ID, notification)
        if (awake == null) {
            awake = (getSystemService(Context.POWER_SERVICE) as PowerManager)
                .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "slicer:work")
                .apply { acquire(3 * 60 * 60 * 1000L) }
        }
        up = true
        if (!running) stopSelf()
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        up = false
        awake?.takeIf { it.isHeld }?.release()
        super.onDestroy()
    }

    companion object {
        private const val ID = 1
        private const val DONE = 2
        private const val CHANNEL = "work"
        var running = false
            private set

        /** Android stops the whole app when a service ends before it has shown its notification: until then, it ends by itself. */
        private var up = false

        fun update(context: Context, title: String, percent: Int) {
            if (running) {
                manager(context).notify(ID, notification(context, title, percent))
                return
            }
            val intent = Intent(context, WorkService::class.java).putExtra("title", title).putExtra("percent", percent)
            // Refused when the app was already hidden: the work goes on without it.
            running = runCatching { context.startForegroundService(intent) }.isSuccess
        }

        /** [message] is shown when the user is elsewhere. */
        fun finish(context: Context, message: String?) {
            running = false
            if (up) context.stopService(Intent(context, WorkService::class.java))
            up = false
            if (message != null) manager(context).notify(DONE, builder(context, message).setAutoCancel(true).build())
        }

        fun clear(context: Context) = manager(context).cancel(DONE)

        private fun manager(context: Context): NotificationManager {
            val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            manager.createNotificationChannel(NotificationChannel(CHANNEL, "Découpe", NotificationManager.IMPORTANCE_LOW))
            return manager
        }

        private fun builder(context: Context, title: String): Notification.Builder {
            val open = Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP)
            manager(context)
            return Notification.Builder(context, CHANNEL)
                .setSmallIcon(R.drawable.ic_notification)
                .setContentTitle(title)
                .setContentIntent(PendingIntent.getActivity(context, 0, open, PendingIntent.FLAG_IMMUTABLE))
        }

        private fun notification(context: Context, title: String, percent: Int): Notification =
            builder(context, title).setProgress(100, percent, false).setContentText("$percent %").setOngoing(true).setOnlyAlertOnce(true).build()
    }
}
