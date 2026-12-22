package com.dodroide.app.service

import android.content.Context
import android.content.Intent
import androidx.core.content.ContextCompat
import androidx.work.CoroutineWorker
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import java.util.concurrent.TimeUnit

/**
 * 15-minute WorkManager watchdog that resurrects EngineForegroundService if killed by OEM ROMs.
 */
class EngineWatchdogWorker(
    appContext: Context,
    params: WorkerParameters
) : CoroutineWorker(appContext, params) {

    companion object {
        const val UNIQUE_NAME = "dodroide_engine_watchdog"

        fun schedule(context: Context) {
            val request = PeriodicWorkRequestBuilder<EngineWatchdogWorker>(15, TimeUnit.MINUTES)
                .build()
            WorkManager.getInstance(context).enqueueUniquePeriodicWork(
                UNIQUE_NAME,
                ExistingPeriodicWorkPolicy.KEEP,
                request
            )
        }
    }

    override suspend fun doWork(): Result {
        if (!EngineForegroundService.isRunning) {
            val intent = Intent(applicationContext, EngineForegroundService::class.java)
            try {
                ContextCompat.startForegroundService(applicationContext, intent)
            } catch (_: Exception) {
                NotificationManagerHelper.showSimple(
                    applicationContext,
                    NotificationManagerHelper.CHANNEL_ALERTS,
                    "DoDroide engine paused",
                    "Tap to reopen and resume pending background tasks.",
                    highPriority = false
                )
            }
        }
        return Result.success()
    }
}
