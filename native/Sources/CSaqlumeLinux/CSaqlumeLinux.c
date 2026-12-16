// The calls `CSaqlumeLinux.h` declares, made where `_GNU_SOURCE` is defined.
#ifdef __linux__

#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <sys/random.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/types.h>
#include <unistd.h>

#include "CSaqlumeLinux.h"

int saqlume_renameat2(int fromDirectory, const char *from, int toDirectory, const char *to, unsigned int flags) {
    int result = renameat2(fromDirectory, from, toDirectory, to, flags);
    if (result != 0 && errno == EINVAL) errno = ENOTSUP;
    return result;
}

int saqlume_o_path(void) { return O_PATH; }

int saqlume_pidfd_open(int pid) { return (int)syscall(SYS_pidfd_open, pid, 0); }

int saqlume_peer_credentials(int descriptor, unsigned int *user, int *process) {
    struct ucred credentials;
    socklen_t size = sizeof(credentials);
    if (getsockopt(descriptor, SOL_SOCKET, SO_PEERCRED, &credentials, &size) != 0) return -1;
    if (user) *user = credentials.uid;
    if (process) *process = credentials.pid;
    return 0;
}

long saqlume_getrandom(void *buffer, unsigned long count) { return getrandom(buffer, count, 0); }

int saqlume_birth_time(const char *path, long long *seconds, unsigned int *nanoseconds, unsigned int *mode) {
    struct statx info;
    if (statx(AT_FDCWD, path, 0, STATX_BTIME | STATX_TYPE, &info) != 0) return -1;
    if (!(info.stx_mask & STATX_BTIME)) {
        errno = ENODATA;
        return -1;
    }
    *seconds = info.stx_btime.tv_sec;
    *nanoseconds = info.stx_btime.tv_nsec;
    *mode = info.stx_mode;
    return 0;
}

#endif // __linux__
