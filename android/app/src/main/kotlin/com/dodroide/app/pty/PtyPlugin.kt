package com.dodroide.app.pty

import android.content.Context
import android.os.ParcelFileDescriptor
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.FileInputStream
import java.io.FileOutputStream
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.TimeUnit

class PtyPlugin(private val context: Context) : MethodChannel.MethodCallHandler, EventChannel.StreamHandler {
    companion object {
        const val METHOD_CHANNEL = "com.dodroide.app/pty"
        const val OUTPUT_CHANNEL = "com.dodroide.app/pty_output"
    }

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val toolchain = ToolchainManager(context)
    private val sessions = ConcurrentHashMap<String, PtySession>()
    private var outputSink: EventChannel.EventSink? = null

    private data class PtySession(
        val id: String,
        val fd: Int,
        val pid: Int,
        val pfd: ParcelFileDescriptor,
        val output: FileOutputStream
    )

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        outputSink = events
    }

    override fun onCancel(arguments: Any?) {
        outputSink = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getToolchainStatus" -> result.success(toolchain.getStatus())

            "createSession" -> {
                val id = call.argument<String>("id") ?: return result.error("ARG", "Missing id", null)
                val cwd = call.argument<String>("cwd") ?: context.filesDir.absolutePath
                val rows = call.argument<Int>("rows") ?: 24
                val cols = call.argument<Int>("cols") ?: 80

                scope.launch {
                    try {
                        val shell = toolchain.resolveShell()
                        val env = toolchain.buildEnv(cwd)
                        val pair = PtyBridge.createSubprocess(shell, cwd, arrayOf(shell), env, rows, cols)
                        if (pair == null || pair.size < 2) {
                            withContext(Dispatchers.Main) {
                                result.error("PTY_FAIL", "Unable to spawn PTY subprocess.", null)
                            }
                            return@launch
                        }
                        val fd = pair[0]
                        val pid = pair[1]
                        val pfd = ParcelFileDescriptor.adoptFd(fd)
                        val outStream = FileOutputStream(pfd.fileDescriptor)
                        val session = PtySession(id, fd, pid, pfd, outStream)
                        sessions[id] = session
                        startReadLoop(session)
                        withContext(Dispatchers.Main) {
                            result.success(mapOf("id" to id, "pid" to pid, "shell" to shell))
                        }
                    } catch (e: Exception) {
                        withContext(Dispatchers.Main) {
                            result.error("PTY_ERR", e.message, null)
                        }
                    }
                }
            }

            "writeInput" -> {
                val id = call.argument<String>("id") ?: return result.error("ARG", "Missing id", null)
                val data = call.argument<String>("data") ?: ""
                val session = sessions[id]
                if (session == null) {
                    result.error("PTY_MISSING", "Session not found: $id", null)
                    return
                }
                scope.launch {
                    try {
                        session.output.write(data.toByteArray(Charsets.UTF_8))
                        session.output.flush()
                    } catch (_: Exception) {}
                }
                result.success(true)
            }

            "resize" -> {
                val id = call.argument<String>("id") ?: return result.error("ARG", "Missing id", null)
                val rows = call.argument<Int>("rows") ?: 24
                val cols = call.argument<Int>("cols") ?: 80
                sessions[id]?.let { PtyBridge.setWindowSize(it.fd, rows, cols) }
                result.success(true)
            }

            "killSession" -> {
                val id = call.argument<String>("id") ?: return result.error("ARG", "Missing id", null)
                closeSession(id)
                result.success(true)
            }

            "runOneShot" -> {
                val command = call.argument<String>("command") ?: return result.error("ARG", "Missing command", null)
                val cwd = call.argument<String>("cwd") ?: context.filesDir.absolutePath
                val timeoutSec = (call.argument<Int>("timeoutSec") ?: 30).toLong()

                scope.launch {
                    try {
                        val shell = toolchain.resolveShell()
                        val pb = ProcessBuilder(shell, "-c", command).apply {
                            directory(java.io.File(cwd))
                            redirectErrorStream(true)
                            val envMap = environment()
                            toolchain.buildEnv(cwd).forEach { entry ->
                                val idx = entry.indexOf('=')
                                if (idx > 0) envMap[entry.substring(0, idx)] = entry.substring(idx + 1)
                            }
                        }
                        val proc = pb.start()
                        val outputText = StringBuilder()
                        val reader = proc.inputStream.bufferedReader()
                        var finished = false
                        val waitJob = launch {
                            var line: String?
                            while (reader.readLine().also { line = it } != null) {
                                if (outputText.length < 32768) {
                                    outputText.append(line).append('\n')
                                }
                            }
                        }
                        finished = proc.waitFor(timeoutSec, TimeUnit.SECONDS)
                        if (!finished) {
                            proc.destroyForcibly()
                        }
                        waitJob.join()
                        val exitCode = if (finished) proc.exitValue() else -1
                        withContext(Dispatchers.Main) {
                            result.success(
                                mapOf(
                                    "exitCode" to exitCode,
                                    "output" to outputText.toString(),
                                    "timedOut" to !finished
                                )
                            )
                        }
                    } catch (e: Exception) {
                        withContext(Dispatchers.Main) {
                            result.error("CMD_ERR", e.message, null)
                        }
                    }
                }
            }

            else -> result.notImplemented()
        }
    }

    private fun startReadLoop(session: PtySession) {
        scope.launch {
            val buf = ByteArray(4096)
            try {
                FileInputStream(session.pfd.fileDescriptor).use { input ->
                    while (sessions.containsKey(session.id)) {
                        val read = try {
                            input.read(buf)
                        } catch (_: Exception) {
                            Thread.sleep(25)
                            continue
                        }
                        if (read > 0) {
                            val chunk = String(buf, 0, read, Charsets.UTF_8)
                            withContext(Dispatchers.Main) {
                                outputSink?.success(mapOf("id" to session.id, "data" to chunk))
                            }
                        } else if (read == 0) {
                            Thread.sleep(15)
                        } else {
                            break
                        }
                    }
                }
            } catch (_: Exception) {}
        }
    }

    private fun closeSession(id: String) {
        val session = sessions.remove(id) ?: return
        try {
            PtyBridge.killProcess(session.pid, 9)
        } catch (_: Exception) {}
        try {
            session.pfd.close()
        } catch (_: Exception) {}
    }

    fun dispose() {
        sessions.keys.toList().forEach { closeSession(it) }
    }
}
