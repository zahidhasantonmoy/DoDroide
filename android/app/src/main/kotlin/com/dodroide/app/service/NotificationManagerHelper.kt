package com.dodroide.app.service

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.core.app.NotificationCompat
import com.dodroide.app.MainActivity

object NotificationManagerHelper {
    const val CHANNEL_RUNNING = "dodroide_running"
    const val CHANNEL_APPROVAL = "dodroide_approval"
    const val CHANNEL_COMPLETED = "dodroide_completed"
    const val CHANNEL_ALERTS = "dodroide_alerts"
    const val CHANNEL_SCHEDULES = "dodroide_schedules"
    const val CHANNEL_GOAL_PROGRESS = "dodroide_goal_progress"
    const val CHANNEL_PC_MODE = "dodroide_pc_mode"

    const val ID_RUNNING = 1001
    const val ID_GOAL_PROGRESS = 1002
    const val ID_PC_MODE = 1003
    private var dynamicId = 2000

    fun ensureChannels(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

        val channels = listOf(
            NotificationChannel(
                CHANNEL_RUNNING,
                "Active Agent Runs",
                NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = "Ongoing status while DoDroide embedded engine is running."
                setShowBadge(false)
            },
            NotificationChannel(
                CHANNEL_APPROVAL,
                "Approval Requests",
                NotificationManager.IMPORTANCE_HIGH
            ).apply {
                description = "Heads-up alerts when an agent tool or form submit needs approval."
            },
            NotificationChannel(
                CHANNEL_COMPLETED,
                "Completed Tasks",
                NotificationManager.IMPORTANCE_DEFAULT
            ).apply {
                description = "Notifications when background tasks complete."
            },
            NotificationChannel(
                CHANNEL_ALERTS,
                "Errors & Health Alerts",
                NotificationManager.IMPORTANCE_HIGH
            ).apply {
                description = "Important error, low-battery, and permission alerts."
            },
            NotificationChannel(
                CHANNEL_SCHEDULES,
                "Scheduled Automations",
                NotificationManager.IMPORTANCE_DEFAULT
            ).apply {
                description = "Status updates for scheduled and recurring agent runs."
            },
            NotificationChannel(
                CHANNEL_GOAL_PROGRESS,
                "Goal progress",
                NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = "Ongoing Autopilot progress while Goal Mode is running."
                setShowBadge(false)
            },
            NotificationChannel(
                CHANNEL_PC_MODE,
                "PC Mode (Web Remote)",
                NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = "Shows the local WiFi URL while PC Mode is active."
                setShowBadge(false)
            }
        )
        channels.forEach { nm.createNotificationChannel(it) }
    }

    private fun openAppIntent(context: Context): PendingIntent {
        val intent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        return PendingIntent.getActivity(
            context,
            0,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
    }

    private fun actionIntent(
        context: Context,
        action: String,
        reqCode: Int,
        extras: Map<String, String> = emptyMap()
    ): PendingIntent {
        val intent = Intent(context, NotificationActionReceiver::class.java).apply {
            this.action = action
            extras.forEach { (k, v) -> putExtra(k, v) }
        }
        return PendingIntent.getBroadcast(
            context,
            reqCode,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
    }

    fun buildRunningNotification(
        context: Context,
        title: String,
        body: String
    ): Notification {
        ensureChannels(context)
        return NotificationCompat.Builder(context, CHANNEL_RUNNING)
            .setSmallIcon(android.R.drawable.ic_menu_manage)
            .setContentTitle(title)
            .setContentText(body)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setContentIntent(openAppIntent(context))
            .addAction(
                0,
                "Stop",
                actionIntent(context, NotificationActionReceiver.ACTION_STOP_ALL, 11)
            )
            .addAction(0, "Open", openAppIntent(context))
            .build()
    }

    fun buildGoalProgressNotification(
        context: Context,
        goalId: String,
        title: String,
        body: String
    ): Notification {
        ensureChannels(context)
        return NotificationCompat.Builder(context, CHANNEL_GOAL_PROGRESS)
            .setSmallIcon(android.R.drawable.ic_menu_manage)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setContentIntent(openAppIntent(context))
            .addAction(
                0,
                "Pause",
                actionIntent(
                    context,
                    NotificationActionReceiver.ACTION_GOAL_PAUSE,
                    21,
                    mapOf("goalId" to goalId)
                )
            )
            .addAction(
                0,
                "Resume",
                actionIntent(
                    context,
                    NotificationActionReceiver.ACTION_GOAL_RESUME,
                    23,
                    mapOf("goalId" to goalId)
                )
            )
            .addAction(
                0,
                "Stop",
                actionIntent(
                    context,
                    NotificationActionReceiver.ACTION_GOAL_STOP,
                    22,
                    mapOf("goalId" to goalId)
                )
            )
            .build()
    }

    fun buildPcModeNotification(
        context: Context,
        title: String,
        body: String
    ): Notification {
        ensureChannels(context)
        val stopIntent = actionIntent(
            context,
            NotificationActionReceiver.ACTION_PC_MODE_STOP,
            31
        )
        return NotificationCompat.Builder(context, CHANNEL_PC_MODE)
            .setSmallIcon(android.R.drawable.ic_menu_share)
            .setContentTitle(title)
            .setContentText(body)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setContentIntent(stopIntent)
            .addAction(0, "Stop", stopIntent)
            .addAction(0, "Open", openAppIntent(context))
            .build()
    }

    fun showApproval(
        context: Context,
        approvalId: String,
        title: String,
        detail: String
    ): Int {
        ensureChannels(context)
        val notifId = nextId()
        val notif = NotificationCompat.Builder(context, CHANNEL_APPROVAL)
            .setSmallIcon(android.R.drawable.ic_dialog_alert)
            .setContentTitle(title)
            .setContentText(detail)
            .setStyle(NotificationCompat.BigTextStyle().bigText(detail))
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setAutoCancel(true)
            .setContentIntent(openAppIntent(context))
            .addAction(
                0,
                "Approve",
                actionIntent(
                    context,
                    NotificationActionReceiver.ACTION_APPROVE,
                    notifId + 1,
                    mapOf("approvalId" to approvalId, "notifId" to notifId.toString())
                )
            )
            .addAction(
                0,
                "Deny",
                actionIntent(
                    context,
                    NotificationActionReceiver.ACTION_DENY,
                    notifId + 2,
                    mapOf("approvalId" to approvalId, "notifId" to notifId.toString())
                )
            )
            .build()

        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        nm.notify(notifId, notif)
        return notifId
    }

    fun showSimple(
        context: Context,
        channelId: String,
        title: String,
        body: String,
        highPriority: Boolean = false
    ): Int {
        ensureChannels(context)
        val notifId = nextId()
        val notif = NotificationCompat.Builder(context, channelId)
            .setSmallIcon(
                if (highPriority) android.R.drawable.ic_dialog_alert
                else android.R.drawable.ic_dialog_info
            )
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setPriority(
                if (highPriority) NotificationCompat.PRIORITY_HIGH
                else NotificationCompat.PRIORITY_DEFAULT
            )
            .setAutoCancel(true)
            .setContentIntent(openAppIntent(context))
            .build()
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        nm.notify(notifId, notif)
        return notifId
    }

    private fun nextId(): Int {
        dynamicId = if (dynamicId > 9000) 2000 else dynamicId + 1
        return dynamicId
    }
}
