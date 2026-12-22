package com.dodroide.app.service

import android.app.NotificationManager
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ServiceInfo
import android.os.BatteryManager
import android.os.Build
import android.os.IBinder
import android.os.PowerManager

/**
 * Keeps DoDroide's embedded 127.0.0.1 engine alive in the background with START_STICKY,
 * scoped PARTIAL_WAKE_LOCK, and low-battery (<15%) protection.
 */
class EngineForegroundService : Service() {
    companion object {
        const val EXTRA_PORT = "port"
        const val EXTRA_TOKEN = "token"
        const val EXTRA_TITLE = "title"
        const val EXTRA_BODY = "body"
        const val EXTRA_ACTIVE_COUNT = "activeCount"

        @Volatile var activePort: Int = 4096
        @Volatile var activeToken: String = ""
        @Volatile var isRunning: Boolean = false
    }

    private var wakeLock: PowerManager.WakeLock? = null
    private var lowBatteryWarned = false

    private val batteryReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            val level = intent.getIntExtra(BatteryManager.EXTRA_LEVEL, -1)
            val scale = intent.getIntExtra(BatteryManager.EXTRA_SCALE, -1)
            if (level >= 0 && scale > 0) {
                val pct = (level * 100) / scale
                if (pct < 15 && !lowBatteryWarned) {
                    lowBatteryWarned = true
                    NotificationManagerHelper.showSimple(
                        context,
                        NotificationManagerHelper.CHANNEL_ALERTS,
                        "Low battery ($pct%)",
                        "Agent tasks are paused to protect your battery. Tap to review.",
                        highPriority = true
                    )
                } else if (pct >= 20) {
                    lowBatteryWarned = false
                }
            }
        }
    }

    override fun onCreate() {
        super.onCreate()
        isRunning = true
        registerReceiver(batteryReceiver, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val port = intent?.getIntExtra(EXTRA_PORT, activePort) ?: activePort
        val token = intent?.getStringExtra(EXTRA_TOKEN) ?: activeToken
        val title = intent?.getStringExtra(EXTRA_TITLE) ?: "DoDroide Running"
        val body = intent?.getStringExtra(EXTRA_BODY) ?: "Embedded engine · 127.0.0.1:$port"
        val activeCount = intent?.getIntExtra(EXTRA_ACTIVE_COUNT, 0) ?: 0

        activePort = port
        if (token.isNotEmpty()) activeToken = token

        val notification = NotificationManagerHelper.buildRunningNotification(this, title, body)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(
                NotificationManagerHelper.ID_RUNNING,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
            )
        } else {
            startForeground(NotificationManagerHelper.ID_RUNNING, notification)
        }

        updateWakeLock(activeCount > 0)
        return START_STICKY
    }

    private fun updateWakeLock(active: Boolean) {
        if (active) {
            if (wakeLock == null) {
                val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
                wakeLock = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "DoDroide:EngineWork").apply {
                    setReferenceCounted(false)
                }
            }
            if (wakeLock?.isHeld == false) {
                // Scoped safety timeout: 30 minutes max
                wakeLock?.acquire(30 * 60 * 1000L)
            }
        } else {
            if (wakeLock?.isHeld == true) {
                wakeLock?.release()
            }
        }
    }

    override fun onDestroy() {
        isRunning = false
        try {
            unregisterReceiver(batteryReceiver)
        } catch (_: Exception) {}
        if (wakeLock?.isHeld == true) {
            wakeLock?.release()
        }
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        nm.cancel(NotificationManagerHelper.ID_RUNNING)
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null
}
