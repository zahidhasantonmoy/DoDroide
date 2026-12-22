package com.dodroide.app.pty

import android.content.Context
import java.io.File

/**
 * Discovers Play-compliant bundled toolchain binaries inside nativeLibraryDir
 * (extractNativeLibs=true, W^X compliant on Android 10-15) with /system/bin/sh fallback.
 */
class ToolchainManager(private val context: Context) {
    private val nativeDir: String get() = context.applicationInfo.nativeLibraryDir

    fun toolPath(soName: String): String? {
        val candidate = File(nativeDir, soName)
        return if (candidate.exists() && candidate.canExecute()) candidate.absolutePath else null
    }

    fun resolveShell(): String {
        return toolPath("libbash.so") ?: "/system/bin/sh"
    }

    fun getStatus(): Map<String, Any> {
        val bash = toolPath("libbash.so")
        val git = toolPath("libgit.so")
        val python = toolPath("libpython.so")
        val node = toolPath("libnode.so")
        val busybox = toolPath("libbusybox.so")
        return mapOf(
            "shell" to resolveShell(),
            "nativeDir" to nativeDir,
            "bash" to (bash != null),
            "git" to (git != null),
            "busybox" to (busybox != null),
            "python" to (python != null),
            "node" to (node != null),
            "systemSh" to File("/system/bin/sh").exists()
        )
    }

    fun buildEnv(cwd: String): Array<String> {
        val home = context.filesDir.absolutePath
        val tmp = context.cacheDir.absolutePath
        val path = "$nativeDir:/system/bin:/system/xbin"
        return arrayOf(
            "HOME=$home",
            "TMPDIR=$tmp",
            "PATH=$path",
            "TERM=xterm-256color",
            "LANG=en_US.UTF-8",
            "PWD=$cwd"
        )
    }
}
