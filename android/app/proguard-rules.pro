# DoDroide R8 / ProGuard Release Rules

# Preserve JNI native PTY bridge and native methods
-keep class com.dodroide.app.pty.PtyBridge { *; }
-keepclasseswithmembernames class * {
    native <methods>;
}

# Preserve AndroidManifest components and WorkManager workers
-keep class com.dodroide.app.MainActivity { *; }
-keep class com.dodroide.app.service.EngineForegroundService { *; }
-keep class com.dodroide.app.service.NotificationActionReceiver { *; }
-keep class com.dodroide.app.service.BootCompletedReceiver { *; }
-keep class com.dodroide.app.service.EngineWatchdogWorker { *; }
-keep class com.dodroide.app.service.ScheduledTaskWorker { *; }

# Preserve Flutter embedding and plugin interop
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.embedding.** { *; }
-dontwarn io.flutter.embedding.**

# Preserve AndroidX WorkManager, Biometric, and Security classes
-keep class androidx.work.** { *; }
-keep class androidx.biometric.** { *; }
-keep class androidx.security.crypto.** { *; }
-dontwarn androidx.security.crypto.**

# Strip verbose and debug Android logs in release builds
-assumenosideeffects class android.util.Log {
    public static int d(...);
    public static int v(...);
}
