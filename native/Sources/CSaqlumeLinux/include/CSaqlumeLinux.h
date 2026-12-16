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

/// A descriptor that becomes readable when the process ends, or -1.
int saqlume_pidfd_open(int pid);

/// The user and process at the other end of a Unix socket (`SO_PEERCRED`);
/// either pointer may be null.
int saqlume_peer_credentials(int descriptor, unsigned int *user, int *process);

/// Bytes from the kernel's random source (`getrandom`).
long saqlume_getrandom(void *buffer, unsigned long count);

/// When the file at `path` was made (`statx`'s birth time), and its type
/// bits; -1 with `ENODATA` where the file system keeps no birth time.
int saqlume_birth_time(const char *path, long long *seconds, unsigned int *nanoseconds, unsigned int *mode);

#endif // __linux__

#endif // C_SAQLUME_LINUX_H
