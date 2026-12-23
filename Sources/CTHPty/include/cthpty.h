#ifndef CTHPTY_H
#define CTHPTY_H

#include <sys/ioctl.h>
#include <sys/types.h>
#include <termios.h>

/// Opens a PTY pair (both ends close-on-exec). `tio` and `ws` may be NULL;
/// `tty_name` must hold at least 128 bytes. Returns 0, or -1 with errno set.
int cth_openpty(const struct termios *tio, const struct winsize *ws,
                int *master_out, int *slave_out, char *tty_name);

/// Starts `path` as a session leader with `slave` as its controlling terminal.
/// Returns the child pid, or -1 with errno set, including when the exec fails.
pid_t cth_spawn(const char *path, char *const argv[], char *const envp[],
                const char *cwd, int slave);

/// Routes SIGCHLD, SIGWINCH, SIGHUP and SIGTERM to a pipe (one byte per signal)
/// and ignores job-control signals. Returns the pipe's read end, or -1.
int cth_signals_install(void);
void cth_signals_restore(void);

#endif
