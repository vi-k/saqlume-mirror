// The calls `CSaqlumeLinux.h` declares, made where `_GNU_SOURCE` is defined.
#ifdef __linux__

#define _GNU_SOURCE
#include <dirent.h>
#include <errno.h>
#include <stdlib.h>
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <sys/random.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/uio.h>
#include <sys/types.h>
#include <unistd.h>

#include "CSaqlumeLinux.h"

int saqlume_renameat2(int fromDirectory, const char *from, int toDirectory, const char *to, unsigned int flags) {
    // The system call, not glibc's wrapper: musl has none.
    int result = (int)syscall(SYS_renameat2, fromDirectory, from, toDirectory, to, flags);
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

#ifndef SO_PEERPIDFD
#define SO_PEERPIDFD 77
#endif
#ifndef SYS_pidfd_send_signal
#define SYS_pidfd_send_signal 424
#endif

int saqlume_peer_pidfd(int descriptor) {
    int pidfd = -1;
    socklen_t size = sizeof(pidfd);
    if (getsockopt(descriptor, SOL_SOCKET, SO_PEERPIDFD, &pidfd, &size) != 0) return -1;
    if (pidfd < 0) {
        errno = ESRCH;
        return -1;
    }
    // The kernel gives it close-on-exec today; said here once more, as the
    // helper spawns children of its own.
    (void)fcntl(pidfd, F_SETFD, FD_CLOEXEC);
    return pidfd;
}

int saqlume_pidfd_alive(int pidfd) {
    // Signal 0 checks without sending: a zombie still answers, and its pid is
    // not handed on before it is reaped.
    return syscall(SYS_pidfd_send_signal, pidfd, 0, NULL, 0) == 0 ? 1 : 0;
}

long saqlume_getrandom(void *buffer, unsigned long count) { return getrandom(buffer, count, 0); }

#ifndef SAQLUME_VERSION
#define SAQLUME_VERSION "0.0.0"
#endif

const char *saqlume_version(void) { return SAQLUME_VERSION; }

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

#ifndef SYS_close_range
#define SYS_close_range 436
#endif
#ifndef CLOSE_RANGE_CLOEXEC
#define CLOSE_RANGE_CLOEXEC (1U << 2)
#endif

int saqlume_cloexec_from(int lowest) {
    if (syscall(SYS_close_range, (unsigned int)lowest, ~0U, CLOSE_RANGE_CLOEXEC) == 0) return 0;
    if (errno != ENOSYS && errno != EINVAL) return -1;
    DIR *folder = opendir("/proc/self/fd");
    if (!folder) return -1;
    int own = dirfd(folder);
    struct dirent *entry;
    while ((entry = readdir(folder))) {
        char *end;
        long descriptor = strtol(entry->d_name, &end, 10);
        if (*end || end == entry->d_name || descriptor < lowest || descriptor == own) continue;
        int flags = fcntl((int)descriptor, F_GETFD);
        if (flags >= 0) fcntl((int)descriptor, F_SETFD, flags | FD_CLOEXEC);
    }
    closedir(folder);
    return 0;
}

int saqlume_accept_cloexec(int descriptor, void *address, void *length) {
    return accept4(descriptor, (struct sockaddr *)address, (socklen_t *)length, SOCK_CLOEXEC);
}

char **saqlume_environ(void) { return environ; }

int saqlume_pipe_cloexec(int descriptors[2]) { return pipe2(descriptors, O_CLOEXEC); }


long saqlume_receive_with_descriptors(int socket, void *buffer, unsigned long length, int *descriptors, int room, int *count) {
    // Room for 32 descriptors: one message of the bus carries one or two,
    // and the kernel truncates (MSG_CTRUNC, closing the rest) past it.
    union { struct cmsghdr align; char bytes[CMSG_SPACE(sizeof(int) * 32)]; } control;
    struct iovec part = { buffer, length };
    struct msghdr message = { 0 };
    message.msg_iov = &part;
    message.msg_iovlen = 1;
    message.msg_control = control.bytes;
    message.msg_controllen = sizeof(control.bytes);
    *count = 0;
    ssize_t read = recvmsg(socket, &message, MSG_CMSG_CLOEXEC);
    if (read < 0) return -1;
    for (struct cmsghdr *header = CMSG_FIRSTHDR(&message); header; header = CMSG_NXTHDR(&message, header)) {
        if (header->cmsg_level != SOL_SOCKET || header->cmsg_type != SCM_RIGHTS) continue;
        int given = (int)((header->cmsg_len - CMSG_LEN(0)) / sizeof(int));
        const int *passed = (const int *)CMSG_DATA(header);
        for (int index = 0; index < given; index++) {
            int descriptor;
            memcpy(&descriptor, passed + index, sizeof(int));
            if (*count < room) descriptors[(*count)++] = descriptor;
            else close(descriptor);
        }
    }
    return (long)read;
}

long saqlume_send_with_descriptors(int socket, const void *buffer, unsigned long length, const int *descriptors, int count) {
    union { struct cmsghdr align; char bytes[CMSG_SPACE(sizeof(int) * 32)]; } control;
    if (count < 0 || count > 32) { errno = EINVAL; return -1; }
    struct iovec part = { (void *)buffer, length };
    struct msghdr message = { 0 };
    message.msg_iov = &part;
    message.msg_iovlen = 1;
    if (count > 0) {
        memset(control.bytes, 0, sizeof(control.bytes));
        message.msg_control = control.bytes;
        message.msg_controllen = CMSG_SPACE(sizeof(int) * count);
        struct cmsghdr *header = CMSG_FIRSTHDR(&message);
        header->cmsg_level = SOL_SOCKET;
        header->cmsg_type = SCM_RIGHTS;
        header->cmsg_len = CMSG_LEN(sizeof(int) * count);
        memcpy(CMSG_DATA(header), descriptors, sizeof(int) * count);
    }
    return (long)sendmsg(socket, &message, MSG_NOSIGNAL);
}

#endif // __linux__
