// What glibc hides behind `_GNU_SOURCE`, for the helper's Linux build.
//
// Swift's Glibc module is built without `_GNU_SOURCE`, so `renameat2`, its
// flags, `O_PATH`, `struct ucred`, `statx` and the `pidfd_open` system call
// are out of its sight. They are called in `CSaqlumeLinux.c`, which defines
// it; this header declares them in plain C types and includes no system
// header, because a system header read here with `_GNU_SOURCE` would define
// its structures unlike the Glibc module does, and the two would clash. On
// macOS the header is empty: the target is never a dependency there.
#ifndef C_SAQLUME_LINUX_H
#define C_SAQLUME_LINUX_H

#ifdef __linux__

/// `renameat2` with Linux's flags, answering `ENOTSUP` where macOS's
/// `renamex_np` would: Linux says `EINVAL` on a file system that cannot do
/// the flag, and the callers branch on `ENOTSUP`.
int saqlume_renameat2(int fromDirectory, const char *from, int toDirectory, const char *to, unsigned int flags);

/// `O_PATH`: a descriptor that names a folder for the `*at` calls without
/// needing the right to read it (macOS `O_SEARCH`).
int saqlume_o_path(void);

/// A descriptor that becomes readable when the process ends, or -1 with
/// errno (`pidfd_open`, Linux 5.3; close-on-exec by itself).
int saqlume_pidfd_open(int pid);

/// The user and process at the other end of a Unix socket (`SO_PEERCRED`);
/// either pointer may be null.
int saqlume_peer_credentials(int descriptor, unsigned int *user, int *process);

/// The pidfd of the process that connected (`SO_PEERPIDFD`, Linux 6.5),
/// close-on-exec; -1 with errno otherwise, `ENOPROTOOPT` on an older kernel.
int saqlume_peer_pidfd(int descriptor);

/// 1 while the process behind the pidfd has not been reaped, 0 once it has.
int saqlume_pidfd_alive(int pidfd);

/// Bytes from the kernel's random source (`getrandom`).
long saqlume_getrandom(void *buffer, unsigned long count);

/// When the file at `path` was made (`statx`'s birth time), and its type
/// bits; -1 with `ENODATA` where the file system keeps no birth time.
int saqlume_birth_time(const char *path, long long *seconds, unsigned int *nanoseconds, unsigned int *mode);

/// Marks every descriptor from `lowest` up close-on-exec in this process
/// (`close_range` with `CLOSE_RANGE_CLOEXEC`, or one by one from
/// `/proc/self/fd` on a kernel older than 5.11); 0, or -1 with `errno`.
int saqlume_cloexec_from(int lowest);

/// `accept4` with `SOCK_CLOEXEC`; `address` is a `struct sockaddr *`,
/// `length` a `socklen_t *`, either may be null.
int saqlume_accept_cloexec(int descriptor, void *address, void *length);

/// This process's environment, `environ`: musl declares it a plain global,
/// which Swift 6 refuses to read.
char **saqlume_environ(void);

/// `pipe2` with `O_CLOEXEC`.
int saqlume_pipe_cloexec(int descriptors[2]);

/// The version the build was given (`-DSAQLUME_VERSION="0.5.0"`, which
/// `scripts/build-linux-static.sh` takes from `pubspec.yaml`), `0.0.0`
/// without it: Linux has no bundle to read it from (task 110).
const char *saqlume_version(void);

#endif // __linux__

#endif // C_SAQLUME_LINUX_H
