#include "cthpty.h"

#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>
#include <util.h>

int cth_openpty(const struct termios *tio, const struct winsize *ws,
                int *master_out, int *slave_out, char *tty_name) {
    if (openpty(master_out, slave_out, tty_name, (struct termios *)tio, (struct winsize *)ws) != 0)
        return -1;
    fcntl(*master_out, F_SETFD, FD_CLOEXEC);
    fcntl(*slave_out, F_SETFD, FD_CLOEXEC);
    return 0;
}

pid_t cth_spawn(const char *path, char *const argv[], char *const envp[],
                const char *cwd, int slave) {
    int errpipe[2];
    if (pipe(errpipe) != 0) return -1;
    fcntl(errpipe[0], F_SETFD, FD_CLOEXEC);
    fcntl(errpipe[1], F_SETFD, FD_CLOEXEC);
    int maxfd = getdtablesize();
    if (maxfd > 4096) maxfd = 4096;

    pid_t pid = fork();
    if (pid < 0) {
        int e = errno;
        close(errpipe[0]);
        close(errpipe[1]);
        errno = e;
        return -1;
    }
    if (pid == 0) {
        // Only async-signal-safe calls from here to execve.
        for (int s = 1; s < NSIG; s++) signal(s, SIG_DFL);
        sigset_t none;
        sigemptyset(&none);
        sigprocmask(SIG_SETMASK, &none, NULL);
        if (login_tty(slave) != 0) _exit(127);
        for (int fd = 3; fd < maxfd; fd++)
            if (fd != errpipe[1]) close(fd);
        if (cwd) (void)chdir(cwd);
        execve(path, argv, envp);
        int e = errno;
        (void)write(errpipe[1], &e, sizeof e);
        _exit(127);
    }

    close(errpipe[1]);
    int child_errno = 0;
    ssize_t n;
    do {
        n = read(errpipe[0], &child_errno, sizeof child_errno);
    } while (n < 0 && errno == EINTR);
    close(errpipe[0]);
    if (n == (ssize_t)sizeof child_errno) {
        while (waitpid(pid, NULL, 0) < 0 && errno == EINTR) {}
        errno = child_errno;
        return -1;
    }
    return pid;
}

static int sigpipe_fds[2] = {-1, -1};
static const int routed[] = {SIGCHLD, SIGWINCH, SIGHUP, SIGTERM};
static const int ignored[] = {SIGINT, SIGQUIT, SIGTSTP, SIGTTIN, SIGTTOU, SIGPIPE};

static void on_signal(int sig) {
    int saved = errno;
    unsigned char b = (unsigned char)sig;
    (void)write(sigpipe_fds[1], &b, 1);
    errno = saved;
}

int cth_signals_install(void) {
    if (sigpipe_fds[0] < 0) {
        if (pipe(sigpipe_fds) != 0) return -1;
        for (int i = 0; i < 2; i++) {
            fcntl(sigpipe_fds[i], F_SETFD, FD_CLOEXEC);
            fcntl(sigpipe_fds[i], F_SETFL, O_NONBLOCK);
        }
    }
    struct sigaction sa;
    memset(&sa, 0, sizeof sa);
    sigemptyset(&sa.sa_mask);
    sa.sa_handler = on_signal;
    for (size_t i = 0; i < sizeof routed / sizeof *routed; i++) sigaction(routed[i], &sa, NULL);
    for (size_t i = 0; i < sizeof ignored / sizeof *ignored; i++) signal(ignored[i], SIG_IGN);
    return sigpipe_fds[0];
}

void cth_signals_restore(void) {
    for (size_t i = 0; i < sizeof routed / sizeof *routed; i++) signal(routed[i], SIG_DFL);
    for (size_t i = 0; i < sizeof ignored / sizeof *ignored; i++) signal(ignored[i], SIG_DFL);
}
