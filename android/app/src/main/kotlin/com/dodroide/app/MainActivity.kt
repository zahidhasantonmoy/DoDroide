package com.dodroide.app

import android.Manifest
import android.app.ActivityManager
import android.content.ComponentCallbacks2
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.StrictMode
import android.provider.Settings
import android.view.WindowManager
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import com.dodroide.app.pty.PtyPlugin
import com.dodroide.app.saf.SafPlugin
import com.dodroide.app.service.BackgroundPlugin
import com.dodroide.app.service.GoalService
import com.dodroide.app.update.UpdatePlugin
import com.dodroide.app.voice.VoicePlugin
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity(), ComponentCallbacks2 {
    private val systemChannel = "com.dodroide.app/system"
    private val memoryTrimChannel = "com.dodroide.app/memory_trim"
    private val goalEventsChannel = "com.dodroide.app/goal_events"
    private var trimEventSink: EventChannel.EventSink? = null
    private var goalEventSink: EventChannel.EventSink? = null
    private var safPlugin: SafPlugin? = null
    private var ptyPlugin: PtyPlugin? = null
    private var voicePlugin: VoicePlugin? = null
    private var updatePlugin: UpdatePlugin? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        val isDebuggable = (applicationInfo.flags and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE) != 0
        if (isDebuggable) {
            StrictMode.setThreadPolicy(
                StrictMode.ThreadPolicy.Builder()
                    .detectNetwork()
                    .detectCustomSlowCalls()
                    .penaltyLog()
                    .build()
            )
            StrictMode.setVmPolicy(
                StrictMode.VmPolicy.Builder()
                    .detectLeakedClosableObjects()
                    .detectActivityLeaks()
                    .penaltyLog()
                    .build()
            )
        }
        super.onCreate(savedInstanceState)
        requestNotificationPermissionIfNeeded()
    }

    private fun requestNotificationPermissionIfNeeded() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val granted = ContextCompat.checkSelfPermission(
                this,
                Manifest.permission.POST_NOTIFICATIONS
            ) == PackageManager.PERMISSION_GRANTED
            if (!granted) {
                ActivityCompat.requestPermissions(
                    this,
                    arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                    4201
                )
            }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        safPlugin = SafPlugin(this)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SafPlugin.CHANNEL_NAME)
            .setMethodCallHandler(safPlugin)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, BackgroundPlugin.CHANNEL_NAME)
            .setMethodCallHandler(BackgroundPlugin(this))

        ptyPlugin = PtyPlugin(this)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, PtyPlugin.METHOD_CHANNEL)
            .setMethodCallHandler(ptyPlugin)
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, PtyPlugin.OUTPUT_CHANNEL)
            .setStreamHandler(ptyPlugin)

        voicePlugin = VoicePlugin(this)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, VoicePlugin.CHANNEL_NAME)
            .setMethodCallHandler(voicePlugin)

        updatePlugin = UpdatePlugin(this)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, UpdatePlugin.CHANNEL_NAME)
            .setMethodCallHandler(updatePlugin)

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, goalEventsChannel)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    goalEventSink = events
                    GoalService.eventListener = { payload ->
                        runOnUiThread { goalEventSink?.success(payload) }
                    }
                }

                override fun onCancel(arguments: Any?) {
                    GoalService.eventListener = null
                    goalEventSink = null
                }
            })

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, systemChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getDeviceProfile" -> {
                        val am = getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
                        val memInfo = ActivityManager.MemoryInfo()
                        am.getMemoryInfo(memInfo)
                        val totalMb = (memInfo.totalMem / (1024 * 1024)).toInt()
                        val isLowRam = am.isLowRamDevice || totalMb <= 4096
                        result.success(
                            mapOf(
                                "isLowRam" to isLowRam,
                                "totalRamMb" to totalMb,
                                "sdkInt" to Build.VERSION.SDK_INT,
                                "manufacturer" to Build.MANUFACTURER.lowercase()
                            )
                        )
                    }
                    "setFlagSecure" -> {
                        val enabled = call.argument<Boolean>("enabled") ?: false
                        runOnUiThread {
                            if (enabled) {
                                window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                            } else {
                                window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                            }
                            result.success(true)
                        }
                    }
                    "requestNotificationPermission" -> {
                        requestNotificationPermissionIfNeeded()
                        result.success(true)
                    }
                    "openOemAutostartSettings" -> {
                        val manufacturer = (call.argument<String>("manufacturer") ?: Build.MANUFACTURER).lowercase()
                        val opened = openOemAutostart(manufacturer)
                        result.success(opened)
                    }
                    else -> result.notImplemented()
                }
            }

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, memoryTrimChannel)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    trimEventSink = events
                }

                override fun onCancel(arguments: Any?) {
                    trimEventSink = null
                }
            })
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (safPlugin?.onActivityResult(requestCode, resultCode, data) == true) {
            return
        }
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun onTrimMemory(level: Int) {
        super.onTrimMemory(level)
        if (level >= ComponentCallbacks2.TRIM_MEMORY_RUNNING_MODERATE) {
            trimEventSink?.success(level)
        }
    }

    private fun openOemAutostart(manufacturer: String): Boolean {
        val candidates = when {
            manufacturer.contains("xiaomi") || manufacturer.contains("redmi") || manufacturer.contains("poco") -> listOf(
                Intent().setClassName("com.miui.securitycenter", "com.miui.permcenter.autostart.AutoStartManagementActivity")
            )
            manufacturer.contains("samsung") -> listOf(
                Intent().setClassName("com.samsung.android.lool", "com.samsung.android.sm.battery.ui.BatteryActivity")
            )
            manufacturer.contains("vivo") -> listOf(
                Intent().setClassName("com.iqoo.secure", "com.iqoo.secure.ui.phoneoptimize.AddWhiteListActivity")
            )
            manufacturer.contains("oppo") || manufacturer.contains("realme") || manufacturer.contains("oneplus") -> listOf(
                Intent().setClassName("com.coloros.safecenter", "com.coloros.safecenter.permission.startup.StartupAppListActivity")
            )
            manufacturer.contains("huawei") || manufacturer.contains("honor") -> listOf(
                Intent().setClassName("com.huawei.systemmanager", "com.huawei.systemmanager.startupmgr.ui.StartupNormalAppListActivity")
            )
            else -> emptyList()
        }
        for (intent in candidates) {
            try {
                intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                startActivity(intent)
                return true
            } catch (_: Exception) {}
        }
        return try {
            val fallback = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                data = Uri.fromParts("package", packageName, null)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(fallback)
            true
        } catch (_: Exception) {
            false
        }
    }

    override fun onDestroy() {
        GoalService.eventListener = null
        goalEventSink = null
        updatePlugin = null
        safPlugin?.dispose()
        safPlugin = null
        ptyPlugin?.dispose()
        ptyPlugin = null
        voicePlugin?.dispose()
        voicePlugin = null
        super.onDestroy()
    }
}
