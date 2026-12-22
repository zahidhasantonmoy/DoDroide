package com.dodroide.app.service

import android.content.Context
import androidx.work.Constraints
import androidx.work.CoroutineWorker
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import androidx.work.workDataOf
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.TimeUnit

/**
 * Constraint-aware WorkManager worker that triggers scheduled agent tasks in the background.
 */
class ScheduledTaskWorker(
    appContext: Context,
    params: WorkerParameters
) : CoroutineWorker(appContext, params) {

    companion object {
        fun enqueue(
            context: Context,
            taskId: String,
            title: String,
            delaySeconds: Long,
            wifiOnly: Boolean,
            chargingOnly: Boolean
        ) {
            val constraints = Constraints.Builder()
                .setRequiredNetworkType(if (wifiOnly) NetworkType.UNMETERED else NetworkType.CONNECTED)
                .setRequiresCharging(chargingOnly)
                .setRequiresBatteryNotLow(true)
                .build()

            val request = OneTimeWorkRequestBuilder<ScheduledTaskWorker>()
                .setInitialDelay(delaySeconds.coerceAtLeast(0), TimeUnit.SECONDS)
                .setConstraints(constraints)
                .setInputData(workDataOf("taskId" to taskId, "title" to title))
                .build()

            WorkManager.getInstance(context).enqueueUniqueWork(
                "dodroide_sched_$taskId",
                ExistingWorkPolicy.REPLACE,
                request
            )
        }

        fun cancel(context: Context, taskId: String) {
            WorkManager.getInstance(context).cancelUniqueWork("dodroide_sched_$taskId")
        }
    }

    override suspend fun doWork(): Result {
        val taskId = inputData.getString("taskId") ?: return Result.failure()
        val title = inputData.getString("title") ?: "Scheduled task"
        val port = EngineForegroundService.activePort
        val token = EngineForegroundService.activeToken

        if (token.isNotEmpty()) {
            try {
                val conn = (URL("http://127.0.0.1:$port/schedules/$taskId/trigger").openConnection() as HttpURLConnection).apply {
                    requestMethod = "POST"
                    connectTimeout = 5000
                    readTimeout = 5000
                    doOutput = true
                    setRequestProperty("X-DoDroide-Token", token)
                }
                conn.outputStream.use { it.write("{}".toByteArray()) }
                val code = conn.responseCode
                conn.disconnect()
                if (code in 200..299) {
                    NotificationManagerHelper.showSimple(
                        applicationContext,
                        NotificationManagerHelper.CHANNEL_SCHEDULES,
                        "Scheduled run started",
                        title
                    )
                    return Result.success()
                }
            } catch (_: Exception) {}
        }

        NotificationManagerHelper.showSimple(
            applicationContext,
            NotificationManagerHelper.CHANNEL_SCHEDULES,
            "Scheduled task due: $title",
            "Open DoDroide to resume this scheduled run."
        )
        return Result.success()
    }
}
