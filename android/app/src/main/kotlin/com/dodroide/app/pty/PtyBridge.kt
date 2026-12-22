package com.dodroide.app.pty

object PtyBridge {
    init {
        System.loadLibrary("dodroide_pty")
    }

    external fun createSubprocess(
        cmd: String,
        cwd: String?,
        args: Array<String>,
        envp: Array<String>,
        rows: Int,
        cols: Int
    ): IntArray?

    external fun setWindowSize(fd: Int, rows: Int, cols: Int)
    external fun killProcess(pid: Int, sig: Int): Int
    external fun closeFd(fd: Int): Int
    external fun waitFor(pid: Int): Int
}
