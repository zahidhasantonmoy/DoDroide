package com.dodroide.app.service

import android.app.NotificationManager
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ServiceInfo
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.os.BatteryManager
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import java.io.File
import java.io.FileOutputStream
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream

/**
 * Dedicated foreground service for DoDroide Goal Mode (Autopilot) (§15).
 *
 * - START_STICKY, foregroundServiceType="dataSync"
 * - Low-importance "Goal progress" channel with Pause / Stop actions
 * - Scoped PARTIAL_WAKE_LOCK held ONLY during active model calls / tool steps
 * - Streams OS connectivity, battery (<15%, temp >40°C), and thermal status
 *   signals to the Dart harness via [eventListener]
 */
class GoalService : Service() {
    companion object {
        const val EXTRA_GOAL_ID = "goalId"
        const val EXTRA_TITLE = "title"
        const val EXTRA_BODY = "body"
        const val EXTRA_ACTIVE_WORK = "activeWork"
        const val EXTRA_PORT = "port"
        const val EXTRA_TOKEN = "token"

        const val BATTERY_LOW_PCT = 15
        const val BATTERY_HIGH_TEMP_TENTHS_C = 400 // 40.0 °C

        @Volatile var isRunning: Boolean = false
        @Volatile var activeGoalId: String? = null
        @Volatile var eventListener: ((Map<String, Any>) -> Unit)? = null

        fun shouldThrottleForTemp(tempTenthsC: Int): Boolean =
            tempTenthsC > BATTERY_HIGH_TEMP_TENTHS_C

        fun shouldPauseForBattery(batteryPct: Int): Boolean =
            batteryPct in 0 until BATTERY_LOW_PCT

        /** Compresses all files in [sourceDir] into [zipFile] using JDK ZipOutputStream. */
        fun zipDirectory(sourceDir: File, zipFile: File): Boolean {
            if (!sourceDir.exists() || !sourceDir.isDirectory) return false
            zipFile.parentFile?.mkdirs()
            ZipOutputStream(FileOutputStream(zipFile)).use { zos ->
                sourceDir.walkTopDown()
                    .filter { it.isFile }
                    .forEach { file ->
                        val entryName = file.relativeTo(sourceDir).path.replace('\\', '/')
                        zos.putNextEntry(ZipEntry(entryName))
                        file.inputStream().use { it.copyTo(zos) }
                        zos.closeEntry()
                    }
            }
            return true
        }
    }

    private var wakeLock: PowerManager.WakeLock? = null
    private var connectivityManager: ConnectivityManager? = null
    private var thermalListener: Any? = null

    private val networkCallback = object : ConnectivityManager.NetworkCallback() {
        override fun onAvailable(network: Network) {
            emitEvent(mapOf("type" to "connectivity", "online" to true))
        }

        override fun onLost(network: Network) {
            emitEvent(mapOf("type" to "connectivity", "online" to isCurrentlyOnline()))
        }
    }

    private val batteryReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            val level = intent.getIntExtra(BatteryManager.EXTRA_LEVEL, -1)
            val scale = intent.getIntExtra(BatteryManager.EXTRA_SCALE, -1)
            val tempTenthsC = intent.getIntExtra(BatteryManager.EXTRA_TEMPERATURE, 0)
            val plugged = intent.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0)
            val isCharging = plugged != 0
            val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
            val isPowerSave = pm.isPowerSaveMode
            if (level >= 0 && scale > 0) {
                val pct = (level * 100) / scale
                emitEvent(
                    mapOf(
                        "type" to "battery",
                        "pct" to pct,
                        "tempC" to (tempTenthsC / 10.0),
                        "isCharging" to isCharging,
                        "isPowerSave" to isPowerSave,
                        "throttle" to shouldThrottleForTemp(tempTenthsC),
                        "lowBattery" to (shouldPauseForBattery(pct) && !isCharging),
                    )
                )
            }
        }
    }

    override fun onCreate() {
        super.onCreate()
        isRunning = true
        registerReceiver(batteryReceiver, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
        registerNetworkMonitor()
        registerThermalMonitor()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val goalId = intent?.getStringExtra(EXTRA_GOAL_ID) ?: activeGoalId ?: ""
        val title = intent?.getStringExtra(EXTRA_TITLE) ?: "Autopilot running"
        val body = intent?.getStringExtra(EXTRA_BODY) ?: "Preparing goal..."
        val activeWork = intent?.getBooleanExtra(EXTRA_ACTIVE_WORK, false) ?: false
        val port = intent?.getIntExtra(EXTRA_PORT, EngineForegroundService.activePort)
            ?: EngineForegroundService.activePort
        val token = intent?.getStringExtra(EXTRA_TOKEN) ?: EngineForegroundService.activeToken

        if (goalId.isNotEmpty()) activeGoalId = goalId
        EngineForegroundService.activePort = port
        if (token.isNotEmpty()) EngineForegroundService.activeToken = token

        val notif = NotificationManagerHelper.buildGoalProgressNotification(
            this,
            goalId,
            title,
            body
        )
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(
                NotificationManagerHelper.ID_GOAL_PROGRESS,
                notif,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
            )
        } else {
            startForeground(NotificationManagerHelper.ID_GOAL_PROGRESS, notif)
        }

        updateWakeLock(activeWork, if (activeWork) "active_step" else "step_idle")
        return START_STICKY
    }

    private fun updateWakeLock(active: Boolean, reason: String) {
        if (active) {
            if (wakeLock == null) {
                val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
                wakeLock = pm.newWakeLock(
                    PowerManager.PARTIAL_WAKE_LOCK,
                    "DoDroide:GoalAutopilot"
                ).apply { setReferenceCounted(false) }
            }
            if (wakeLock?.isHeld == false) {
                wakeLock?.acquire(30 * 60 * 1000L)
                emitEvent(
                    mapOf(
                        "type" to "wakelock",
                        "state" to "acquire",
                        "reason" to reason,
                    )
                )
            }
        } else if (wakeLock?.isHeld == true) {
            wakeLock?.release()
            emitEvent(
                mapOf(
                    "type" to "wakelock",
                    "state" to "release",
                    "reason" to reason,
                )
            )
        }
    }

    private fun registerNetworkMonitor() {
        try {
            val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
            connectivityManager = cm
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                cm.registerDefaultNetworkCallback(networkCallback)
            }
        } catch (_: Exception) {}
    }

    private fun isCurrentlyOnline(): Boolean {
        val cm = connectivityManager ?: return true
        val net = cm.activeNetwork ?: return false
        val caps = cm.getNetworkCapabilities(net) ?: return false
        return caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
    }

    private fun registerThermalMonitor() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return
        try {
            val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
            val listener = PowerManager.OnThermalStatusChangedListener { status ->
                val severe = status >= PowerManager.THERMAL_STATUS_SEVERE
                val critical = status >= PowerManager.THERMAL_STATUS_CRITICAL
                emitEvent(
                    mapOf(
                        "type" to "thermal",
                        "status" to status,
                        "throttle" to severe,
                        "critical" to critical,
                    )
                )
            }
            pm.addThermalStatusListener(listener)
            thermalListener = listener
        } catch (_: Exception) {}
    }

    private fun emitEvent(event: Map<String, Any>) {
        eventListener?.invoke(event)
    }

    override fun onDestroy() {
        isRunning = false
        try {
            unregisterReceiver(batteryReceiver)
        } catch (_: Exception) {}
        try {
            connectivityManager?.unregisterNetworkCallback(networkCallback)
        } catch (_: Exception) {}
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            (thermalListener as? PowerManager.OnThermalStatusChangedListener)?.let {
                try {
                    val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
                    pm.removeThermalStatusListener(it)
                } catch (_: Exception) {}
            }
        }
        if (wakeLock?.isHeld == true) {
            wakeLock?.release()
            emitEvent(
                mapOf(
                    "type" to "wakelock",
                    "state" to "release",
                    "reason" to "service_destroy",
                )
            )
        }
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        nm.cancel(NotificationManagerHelper.ID_GOAL_PROGRESS)
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null
}
