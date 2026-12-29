package com.dodroide.app.service

import android.annotation.SuppressLint
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

class BackgroundPlugin(private val activity: Activity) : MethodChannel.MethodCallHandler {
    companion object {
        const val CHANNEL_NAME = "com.dodroide.app/background"
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "startService" -> {
                val port = call.argument<Int>("port") ?: 4096
                val token = call.argument<String>("token") ?: ""
                val title = call.argument<String>("title") ?: "DoDroide Running"
                val body = call.argument<String>("body") ?: "Engine ready · 127.0.0.1:$port"
                val activeCount = call.argument<Int>("activeCount") ?: 0
                val intent = Intent(activity, EngineForegroundService::class.java).apply {
                    putExtra(EngineForegroundService.EXTRA_PORT, port)
                    putExtra(EngineForegroundService.EXTRA_TOKEN, token)
                    putExtra(EngineForegroundService.EXTRA_TITLE, title)
                    putExtra(EngineForegroundService.EXTRA_BODY, body)
                    putExtra(EngineForegroundService.EXTRA_ACTIVE_COUNT, activeCount)
                }
                ContextCompat.startForegroundService(activity, intent)
                result.success(true)
            }
            "stopService" -> {
                activity.stopService(Intent(activity, EngineForegroundService::class.java))
                result.success(true)
            }
            "startGoalService" -> {
                val goalId = call.argument<String>("goalId") ?: ""
                val title = call.argument<String>("title") ?: "Autopilot running"
                val body = call.argument<String>("body") ?: ""
                val activeWork = call.argument<Boolean>("activeWork") ?: false
                val port = call.argument<Int>("port") ?: EngineForegroundService.activePort
                val token = call.argument<String>("token") ?: EngineForegroundService.activeToken
                val intent = Intent(activity, GoalService::class.java).apply {
                    putExtra(GoalService.EXTRA_GOAL_ID, goalId)
                    putExtra(GoalService.EXTRA_TITLE, title)
                    putExtra(GoalService.EXTRA_BODY, body)
                    putExtra(GoalService.EXTRA_ACTIVE_WORK, activeWork)
                    putExtra(GoalService.EXTRA_PORT, port)
                    putExtra(GoalService.EXTRA_TOKEN, token)
                }
                ContextCompat.startForegroundService(activity, intent)
                result.success(true)
            }
            "stopGoalService" -> {
                activity.stopService(Intent(activity, GoalService::class.java))
                result.success(true)
            }
            "getWifiInfo" -> {
                result.success(PcModeService.inspectWifi(activity))
            }
            "startPcModeService" -> {
                val url = call.argument<String>("url") ?: ""
                val ip = call.argument<String>("ip") ?: ""
                val port = call.argument<Int>("port") ?: 8718
                val ssid = call.argument<String>("ssid") ?: ""
                val stopOnWifiChange = call.argument<Boolean>("stopOnWifiChange") ?: true
                val intent = Intent(activity, PcModeService::class.java).apply {
                    putExtra(PcModeService.EXTRA_URL, url)
                    putExtra(PcModeService.EXTRA_IP, ip)
                    putExtra(PcModeService.EXTRA_PORT, port)
                    putExtra(PcModeService.EXTRA_SSID, ssid)
                    putExtra(PcModeService.EXTRA_STOP_ON_WIFI_CHANGE, stopOnWifiChange)
                }
                ContextCompat.startForegroundService(activity, intent)
                result.success(true)
            }
            "stopPcModeService" -> {
                activity.stopService(Intent(activity, PcModeService::class.java))
                result.success(true)
            }
            "openBatteryOptimizationSettings" -> {
                try {
                    activity.startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
                    result.success(true)
                } catch (_: Exception) {
                    result.success(false)
                }
            }
            "shareFile" -> {
                val path = call.argument<String>("path") ?: return result.error("ARG", "Missing path", null)
                val mime = call.argument<String>("mimeType") ?: "application/octet-stream"
                val file = java.io.File(path)
                if (!file.exists()) {
                    result.success(false)
                    return
                }
                val uri = androidx.core.content.FileProvider.getUriForFile(
                    activity,
                    "${activity.packageName}.fileprovider",
                    file
                )
                val shareIntent = Intent(Intent.ACTION_SEND).apply {
                    type = mime
                    putExtra(Intent.EXTRA_STREAM, uri)
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                }
                activity.startActivity(Intent.createChooser(shareIntent, "Share Session Report"))
                result.success(true)
            }
            "zipGoalLogs" -> {
                val sourcePath = call.argument<String>("sourceDir") ?: return result.error("ARG", "Missing sourceDir", null)
                val destPath = call.argument<String>("destZip") ?: return result.error("ARG", "Missing destZip", null)
                val ok = GoalService.zipDirectory(java.io.File(sourcePath), java.io.File(destPath))
                result.success(ok)
            }
            "showApprovalNotification" -> {
                val id = call.argument<String>("approvalId") ?: "unknown"
                val title = call.argument<String>("title") ?: "Approval required"
                val detail = call.argument<String>("detail") ?: ""
                NotificationManagerHelper.showApproval(activity, id, title, detail)
                result.success(true)
            }
            "showNotification" -> {
                val channel = call.argument<String>("channel") ?: NotificationManagerHelper.CHANNEL_COMPLETED
                val title = call.argument<String>("title") ?: "DoDroide"
                val body = call.argument<String>("body") ?: ""
                val high = call.argument<Boolean>("highPriority") ?: false
                NotificationManagerHelper.showSimple(activity, channel, title, body, high)
                result.success(true)
            }
            "armWatchdog" -> {
                EngineWatchdogWorker.schedule(activity)
                result.success(true)
            }
            "scheduleBackgroundTask" -> {
                val taskId = call.argument<String>("taskId") ?: return result.error("ARG", "Missing taskId", null)
                val title = call.argument<String>("title") ?: "Scheduled task"
                val delaySeconds = (call.argument<Int>("delaySeconds") ?: 60).toLong()
                val wifiOnly = call.argument<Boolean>("wifiOnly") ?: false
                val chargingOnly = call.argument<Boolean>("chargingOnly") ?: false
                ScheduledTaskWorker.enqueue(activity, taskId, title, delaySeconds, wifiOnly, chargingOnly)
                result.success(true)
            }
            "cancelBackgroundTask" -> {
                val taskId = call.argument<String>("taskId") ?: return result.error("ARG", "Missing taskId", null)
                ScheduledTaskWorker.cancel(activity, taskId)
                result.success(true)
            }
            "isIgnoringBatteryOptimizations" -> {
                val pm = activity.getSystemService(Context.POWER_SERVICE) as PowerManager
                result.success(pm.isIgnoringBatteryOptimizations(activity.packageName))
            }
            "requestIgnoreBatteryOptimizations" -> {
                @SuppressLint("BatteryLife")
                val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                    Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS).apply {
                        data = Uri.parse("package:${activity.packageName}")
                    }
                } else {
                    Intent(Settings.ACTION_SETTINGS)
                }
                try {
                    activity.startActivity(intent)
                    result.success(true)
                } catch (_: Exception) {
                    activity.startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
                    result.success(true)
                }
            }
            else -> result.notImplemented()
        }
    }
}
