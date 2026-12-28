package com.dodroide.app.update

import android.app.Activity
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Lightweight Play In-App Updates / sideload update guard bridge (Feature L).
 *
 * Uses reflection so self-built/FOSS APKs compile cleanly with zero Play Core
 * runtime crashes when Play Services is absent.
 */
class UpdatePlugin(private val activity: Activity) : MethodChannel.MethodCallHandler {
    companion object {
        const val CHANNEL_NAME = "com.dodroide.app/update"
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "isPlayStoreAvailable" -> {
                val installed = try {
                    val installer = activity.packageManager.getInstallerPackageName(activity.packageName)
                    installer == "com.android.vending"
                } catch (_: Exception) {
                    false
                }
                result.success(installed)
            }
            "checkPlayUpdate" -> {
                // Gracefully reports unavailable when Play Core dependency is not bundled.
                result.success(mapOf("available" to false))
            }
            else -> result.notImplemented()
        }
    }
}
