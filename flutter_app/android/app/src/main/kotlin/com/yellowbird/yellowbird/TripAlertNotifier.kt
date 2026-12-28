package com.yellowbird.yellowbird

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.RingtoneManager
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat

/**
 * Displays high-priority heads-up & lockscreen Android notifications for SKH Transit trip updates
 * (`yellowbird_alerts` channel) and deduplicates simultaneous FCM/Firestore deliveries.
 */
object TripAlertNotifier {
    const val CHANNEL_ID = "yellowbird_alerts"
    private const val CHANNEL_NAME = "SKH Transit Trip Alerts"
    private const val PREFS_NAME = "yb_trip_alert_dedup"
    private const val DEDUP_WINDOW_MS = 120_000L

    fun ensureAlertsChannel(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
        val soundUri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION)
        val audioAttrs = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_NOTIFICATION)
            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
            .build()
        val channel = NotificationChannel(
            CHANNEL_ID,
            CHANNEL_NAME,
            NotificationManager.IMPORTANCE_HIGH,
        ).apply {
            description = "Real-time notifications when bus trips start, reach key stops, or end"
            enableVibration(true)
            enableLights(true)
            setShowBadge(true)
            lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            setSound(soundUri, audioAttrs)
        }
        nm.createNotificationChannel(channel)
    }

    fun showTripAlert(
        context: Context,
        id: String,
        title: String,
        body: String,
        dedupKey: String? = null,
    ): Boolean {
        if (title.isBlank() && body.isBlank()) return false
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            return false
        }

        ensureAlertsChannel(context)
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val key = (dedupKey?.takeIf { it.isNotBlank() } ?: "$title|$body").trim()
        val now = System.currentTimeMillis()
        val lastShownAt = prefs.getLong("seen_$key", 0L)
        if (lastShownAt > 0L && (now - lastShownAt) < DEDUP_WINDOW_MS) {
            return false
        }
        prefs.edit().putLong("seen_$key", now).apply()

        val launchIntent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val piFlags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        val pendingIntent = PendingIntent.getActivity(context, 0, launchIntent, piFlags)

        val safeTitle = if (title.isNotBlank()) title else "SKH Transit"
        val safeBody = if (body.isNotBlank()) body else safeTitle
        val notification = NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(safeTitle)
            .setContentText(safeBody)
            .setStyle(NotificationCompat.BigTextStyle().bigText(safeBody))
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setDefaults(NotificationCompat.DEFAULT_ALL)
            .setCategory(NotificationCompat.CATEGORY_STATUS)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setAutoCancel(true)
            .setContentIntent(pendingIntent)
            .build()

        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return false
        val notifId = ((if (id.isNotBlank()) id else key).hashCode() and 0x0fffffff) + 5000
        nm.notify(notifId, notification)
        return true
    }
}
