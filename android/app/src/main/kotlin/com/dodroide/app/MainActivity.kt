package com.dodroide.app

import android.Manifest
import android.app.ActivityManager
import android.content.ComponentCallbacks2
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import android.os.StrictMode
import android.view.WindowManager
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import com.dodroide.app.pty.PtyPlugin
import com.dodroide.app.saf.SafPlugin
import com.dodroide.app.service.BackgroundPlugin
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity(), ComponentCallbacks2 {
    private val systemChannel = "com.dodroide.app/system"
    private val memoryTrimChannel = "com.dodroide.app/memory_trim"
    private var trimEventSink: EventChannel.EventSink? = null
    private var safPlugin: SafPlugin? = null
    private var ptyPlugin: PtyPlugin? = null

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

    override fun onDestroy() {
        safPlugin?.dispose()
        safPlugin = null
        ptyPlugin?.dispose()
        ptyPlugin = null
        super.onDestroy()
    }
}
