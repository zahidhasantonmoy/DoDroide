#include <jni.h>
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <termios.h>
#include <unistd.h>

static int set_nonblock(int fd) {
    int flags = fcntl(fd, F_GETFL, 0);
    if (flags < 0) return -1;
    return fcntl(fd, F_SETFL, flags | O_NONBLOCK);
}

JNIEXPORT jintArray JNICALL
Java_com_dodroide_app_pty_PtyBridge_createSubprocess(
    JNIEnv *env,
    jobject thiz,
    jstring cmd,
    jstring cwd,
    jobjectArray args,
    jobjectArray envp,
    jint rows,
    jint cols
) {
    const char *cmd_str = (*env)->GetStringUTFChars(env, cmd, NULL);
    const char *cwd_str = cwd != NULL ? (*env)->GetStringUTFChars(env, cwd, NULL) : NULL;

    int ptm = open("/dev/ptmx", O_RDWR | O_CLOEXEC);
    if (ptm < 0) {
        if (cwd_str) (*env)->ReleaseStringUTFChars(env, cwd, cwd_str);
        (*env)->ReleaseStringUTFChars(env, cmd, cmd_str);
        return NULL;
    }

    if (grantpt(ptm) != 0 || unlockpt(ptm) != 0) {
        close(ptm);
        if (cwd_str) (*env)->ReleaseStringUTFChars(env, cwd, cwd_str);
        (*env)->ReleaseStringUTFChars(env, cmd, cmd_str);
        return NULL;
    }

    char slave_name[128];
    if (ptsname_r(ptm, slave_name, sizeof(slave_name)) != 0) {
        close(ptm);
        if (cwd_str) (*env)->ReleaseStringUTFChars(env, cwd, cwd_str);
        (*env)->ReleaseStringUTFChars(env, cmd, cmd_str);
        return NULL;
    }

    struct winsize ws;
    memset(&ws, 0, sizeof(ws));
    ws.ws_row = (unsigned short)(rows > 0 ? rows : 24);
    ws.ws_col = (unsigned short)(cols > 0 ? cols : 80);
    ioctl(ptm, TIOCSWINSZ, &ws);

    jsize argc = args != NULL ? (*env)->GetArrayLength(env, args) : 0;
    char **argv = calloc((size_t)argc + 1, sizeof(char *));
    for (jsize i = 0; i < argc; i++) {
        jstring s = (jstring)(*env)->GetObjectArrayElement(env, args, i);
        const char *cs = (*env)->GetStringUTFChars(env, s, NULL);
        argv[i] = strdup(cs);
        (*env)->ReleaseStringUTFChars(env, s, cs);
        (*env)->DeleteLocalRef(env, s);
    }
    argv[argc] = NULL;

    jsize envc = envp != NULL ? (*env)->GetArrayLength(env, envp) : 0;
    char **env_arr = calloc((size_t)envc + 1, sizeof(char *));
    for (jsize i = 0; i < envc; i++) {
        jstring s = (jstring)(*env)->GetObjectArrayElement(env, envp, i);
        const char *cs = (*env)->GetStringUTFChars(env, s, NULL);
        env_arr[i] = strdup(cs);
        (*env)->ReleaseStringUTFChars(env, s, cs);
        (*env)->DeleteLocalRef(env, s);
    }
    env_arr[envc] = NULL;

    pid_t pid = fork();
    if (pid < 0) {
        close(ptm);
        for (jsize i = 0; i < argc; i++) free(argv[i]);
        free(argv);
        for (jsize i = 0; i < envc; i++) free(env_arr[i]);
        free(env_arr);
        if (cwd_str) (*env)->ReleaseStringUTFChars(env, cwd, cwd_str);
        (*env)->ReleaseStringUTFChars(env, cmd, cmd_str);
        return NULL;
    }

    if (pid == 0) {
        close(ptm);
        setsid();
        int pts = open(slave_name, O_RDWR);
        if (pts < 0) _exit(126);

        ioctl(pts, TIOCSCTTY, 0);
        ioctl(pts, TIOCSWINSZ, &ws);

        dup2(pts, STDIN_FILENO);
        dup2(pts, STDOUT_FILENO);
        dup2(pts, STDERR_FILENO);
        if (pts > STDERR_FILENO) close(pts);

        if (cwd_str != NULL && cwd_str[0] != '\0') {
            chdir(cwd_str);
        }

        if (envc > 0) {
            execve(cmd_str, argv, env_arr);
        } else {
            execv(cmd_str, argv);
        }
        _exit(127);
    }

    for (jsize i = 0; i < argc; i++) free(argv[i]);
    free(argv);
    for (jsize i = 0; i < envc; i++) free(env_arr[i]);
    free(env_arr);
    if (cwd_str) (*env)->ReleaseStringUTFChars(env, cwd, cwd_str);
    (*env)->ReleaseStringUTFChars(env, cmd, cmd_str);

    set_nonblock(ptm);
    jintArray out = (*env)->NewIntArray(env, 2);
    jint vals[2] = { ptm, (jint)pid };
    (*env)->SetIntArrayRegion(env, out, 0, 2, vals);
    return out;
}

JNIEXPORT void JNICALL
Java_com_dodroide_app_pty_PtyBridge_setWindowSize(
    JNIEnv *env,
    jobject thiz,
    jint fd,
    jint rows,
    jint cols
) {
    if (fd < 0) return;
    struct winsize ws;
    memset(&ws, 0, sizeof(ws));
    ws.ws_row = (unsigned short)(rows > 0 ? rows : 24);
    ws.ws_col = (unsigned short)(cols > 0 ? cols : 80);
    ioctl(fd, TIOCSWINSZ, &ws);
}

JNIEXPORT jint JNICALL
Java_com_dodroide_app_pty_PtyBridge_killProcess(
    JNIEnv *env,
    jobject thiz,
    jint pid,
    jint sig
) {
    if (pid <= 0) return -1;
    return kill((pid_t)pid, sig);
}

JNIEXPORT jint JNICALL
Java_com_dodroide_app_pty_PtyBridge_closeFd(
    JNIEnv *env,
    jobject thiz,
    jint fd
) {
    if (fd < 0) return -1;
    return close(fd);
}

JNIEXPORT jint JNICALL
Java_com_dodroide_app_pty_PtyBridge_waitFor(
    JNIEnv *env,
    jobject thiz,
    jint pid
) {
    int status = 0;
    if (waitpid((pid_t)pid, &status, 0) < 0) return -1;
    if (WIFEXITED(status)) return WEXITSTATUS(status);
    return -1;
}
