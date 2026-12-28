package com.dodroide.app.service

import android.app.NotificationManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import java.net.HttpURLConnection
import java.net.URL

/**
 * Handles Approve / Deny / Stop actions tapped directly from Android notification shade.
 * Posts authenticated requests to the loopback engine without opening the UI.
 */
class NotificationActionReceiver : BroadcastReceiver() {
    companion object {
        const val ACTION_APPROVE = "com.dodroide.app.ACTION_APPROVE"
        const val ACTION_DENY = "com.dodroide.app.ACTION_DENY"
        const val ACTION_STOP_ALL = "com.dodroide.app.ACTION_STOP_ALL"
        const val ACTION_GOAL_PAUSE = "com.dodroide.app.ACTION_GOAL_PAUSE"
        const val ACTION_GOAL_RESUME = "com.dodroide.app.ACTION_GOAL_RESUME"
        const val ACTION_GOAL_STOP = "com.dodroide.app.ACTION_GOAL_STOP"
        const val ACTION_PC_MODE_STOP = "com.dodroide.app.ACTION_PC_MODE_STOP"
    }

    override fun onReceive(context: Context, intent: Intent) {
        val pendingResult = goAsync()
        val action = intent.action ?: run {
            pendingResult.finish()
            return
        }
        val approvalId = intent.getStringExtra("approvalId")
        val goalId = intent.getStringExtra("goalId") ?: GoalService.activeGoalId
        val notifId = intent.getStringExtra("notifId")?.toIntOrNull()

        CoroutineScope(Dispatchers.IO).launch {
            try {
                val port = EngineForegroundService.activePort
                val token = EngineForegroundService.activeToken
                if (token.isNotEmpty()) {
                    when (action) {
                        ACTION_APPROVE -> {
                            if (approvalId != null) {
                                postJson(
                                    "http://127.0.0.1:$port/approvals/$approvalId",
                                    token,
                                    """{"approved":true}"""
                                )
                            }
                        }
                        ACTION_DENY -> {
                            if (approvalId != null) {
                                postJson(
                                    "http://127.0.0.1:$port/approvals/$approvalId",
                                    token,
                                    """{"approved":false}"""
                                )
                            }
                        }
                        ACTION_STOP_ALL -> {
                            postJson("http://127.0.0.1:$port/sessions/stop-all", token, "{}")
                        }
                        ACTION_GOAL_PAUSE -> {
                            if (goalId != null) {
                                postJson("http://127.0.0.1:$port/goals/$goalId/pause", token, "{}")
                            }
                        }
                        ACTION_GOAL_RESUME -> {
                            if (goalId != null) {
                                postJson("http://127.0.0.1:$port/goals/$goalId/resume", token, "{}")
                            }
                        }
                        ACTION_GOAL_STOP -> {
                            if (goalId != null) {
                                postJson("http://127.0.0.1:$port/goals/$goalId/stop", token, "{}")
                            }
                        }
                        ACTION_PC_MODE_STOP -> {
                            context.stopService(Intent(context, PcModeService::class.java))
                            if (token.isNotEmpty()) {
                                postJson("http://127.0.0.1:$port/pc-mode/stop", token, "{}")
                            }
                        }
                    }
                }
                if (notifId != null) {
                    val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                    nm.cancel(notifId)
                }
            } catch (_: Exception) {
            } finally {
                pendingResult.finish()
            }
        }
    }

    private fun postJson(urlStr: String, token: String, body: String) {
        val conn = (URL(urlStr).openConnection() as HttpURLConnection).apply {
            requestMethod = "POST"
            connectTimeout = 3000
            readTimeout = 3000
            doOutput = true
            setRequestProperty("Content-Type", "application/json")
            setRequestProperty("X-DoDroide-Token", token)
        }
        conn.outputStream.use { it.write(body.toByteArray(Charsets.UTF_8)) }
        conn.responseCode
        conn.disconnect()
    }
}
