package com.octavian.bendbound.auto

import android.app.*
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.IBinder
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import expo.modules.kotlin.Promise

// Android Auto can be visible while the phone Activity is stopped. Keep the
// shared Expo GPS task foregrounded for the entire ride, including disconnects.
class RideForegroundService : Service() {
    companion object {
        private var pending: Promise? = null
        private const val CHANNEL = "bendbound_car_navigation"
        fun start(context: Context, promise: Promise) {
            if (pending != null) {
                promise.reject("RIDE_STARTING", "A ride is already starting.", null)
                return
            }
            pending = promise
            try {
                ContextCompat.startForegroundService(context, Intent(context, RideForegroundService::class.java))
            } catch (error: RuntimeException) {
                pending = null
                promise.reject("RIDE_START_DENIED", "Open Bendbound on your phone while parked to start recording.", error)
            }
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        try {
            if (Build.VERSION.SDK_INT >= 26) getSystemService(NotificationManager::class.java)
                .createNotificationChannel(NotificationChannel(CHANNEL, "Car navigation", NotificationManager.IMPORTANCE_LOW))
            val open = packageManager.getLaunchIntentForPackage(packageName)
            val notification = NotificationCompat.Builder(this, CHANNEL)
                .setSmallIcon(android.R.drawable.ic_menu_mylocation).setOngoing(true)
                .setContentTitle("Bendbound ride location is active")
                .setContentText("Open Bendbound to manage your ride.")
            if (open != null) notification.setContentIntent(PendingIntent.getActivity(this, 0, open, PendingIntent.FLAG_IMMUTABLE))
            startForeground(29017, notification.build())
            pending?.resolve(null)
        } catch (error: RuntimeException) {
            pending?.reject("RIDE_START_DENIED", "Allow precise and background location, then start the ride while parked.", error)
            stopSelf()
        } finally { pending = null }
        return START_NOT_STICKY
    }

    override fun onBind(intent: Intent?): IBinder? = null
}
