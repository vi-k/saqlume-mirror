// Takes the test bundle's entry out of macOS's symbols cache when a run of
// the tests ends (task 494).
//
// A failed XCTest case makes the system look up the line it failed on, and
// `coresymbolicationd` keeps the symbols of the whole bundle for it: 73 MB,
// 125 MB with coverage. Every build has a new UUID and so an entry of its
// own, and nothing ever took the old ones away: 140 GB by 2026-12-25.
//
// The bundle does it itself, not a script around it, for agents run
// `swift test` by hand as often as through scripts/check.sh. A constructor
// runs as the bundle is loaded, by whichever program runs the tests, and
// `atexit` calls back when that program ends; a passed run asks too, which
// takes some ten milliseconds. Several processes of one build may run at
// once: each deletes the entry as it ends, a case that fails after that puts
// it back, and the last to end deletes it for good. The words of a failure
// do not need the entry once they are printed.
//
// A run that was killed or crashed calls nobody back. So each process leaves
// a mark in `symbols-owed` beside the bundle, an empty file named
// `<UUID>.<pid>-<time>`, locked while the process lives; the kernel lets the
// lock go with it. The run that ends next deletes the entries of the marks
// whose lock is free, and says so in their names: `….dead`. Such a mark is
// kept for a while, for ReportCrash writes the entry of a crashed process
// seconds after its death, when the run beside it may have ended already.
//
// Nothing here fails a run: a cache that does not answer is left alone at the
// limit, and the marks stay for the next run.

#include "CSymbolsTidy.h"

#if defined(__APPLE__)

#include <crt_externs.h>
#include <dirent.h>
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <mach-o/loader.h>
#include <signal.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
#include <uuid/uuid.h>

#define UUID_LENGTH 36
/// More marks than runs have left at once; the rest wait for the next run.
#define DEAD_AT_ONCE 64

static const char dead_suffix[] = ".dead";

struct SymbolsRun {
    char folder[PATH_MAX];
    char uuid[UUID_LENGTH + 1];
    char mark[PATH_MAX];
    int lock;
};

SymbolsRun *symbols_run_begin(const char *folder, const char *uuid) {
    SymbolsRun *run = calloc(1, sizeof *run);
    if (run == NULL) return NULL;
    strlcpy(run->uuid, uuid, sizeof run->uuid);
    int length = snprintf(
        run->mark, sizeof run->mark, "%s/%s.%d-%llu", folder, uuid, getpid(),
        (unsigned long long)clock_gettime_nsec_np(CLOCK_REALTIME));
    if (length < 0 || (size_t)length >= sizeof run->mark
        || strlcpy(run->folder, folder, sizeof run->folder) >= sizeof run->folder
        || (mkdir(folder, 0755) != 0 && errno != EEXIST)) {
        free(run);
        return NULL;
    }
    // Locked as it is made: no other run may find it free for a moment. Not
    // for the programs the tests start, or one that outlives the run would
    // hold the lock for it.
    run->lock = open(run->mark, O_RDWR | O_CREAT | O_EXCL | O_EXLOCK | O_NONBLOCK | O_CLOEXEC, 0644);
    if (run->lock < 0) {
        free(run);
        return NULL;
    }
    return run;
}

static double seconds_now(void) {
    return (double)clock_gettime_nsec_np(CLOCK_MONOTONIC) / 1e9;
}

/// Runs `argv` with nothing to read or write, for `limit` seconds at most.
static bool ran_well(char *const argv[], double limit) {
    posix_spawn_file_actions_t files;
    posix_spawnattr_t attributes;
    if (posix_spawn_file_actions_init(&files) != 0) return false;
    if (posix_spawnattr_init(&attributes) != 0) {
        posix_spawn_file_actions_destroy(&files);
        return false;
    }
    posix_spawn_file_actions_addopen(&files, STDIN_FILENO, "/dev/null", O_RDONLY, 0);
    posix_spawn_file_actions_addopen(&files, STDOUT_FILENO, "/dev/null", O_WRONLY, 0);
    posix_spawn_file_actions_addopen(&files, STDERR_FILENO, "/dev/null", O_WRONLY, 0);
    posix_spawnattr_setflags(&attributes, POSIX_SPAWN_CLOEXEC_DEFAULT);
    pid_t pid = 0;
    int refused = posix_spawn(&pid, argv[0], &files, &attributes, argv, *_NSGetEnviron());
    posix_spawnattr_destroy(&attributes);
    posix_spawn_file_actions_destroy(&files);
    if (refused != 0) return false;

    double end = seconds_now() + limit;
    bool stopped = false;
    for (;;) {
        int status = 0;
        pid_t ended = waitpid(pid, &status, WNOHANG);
        if (ended == pid) return !stopped && WIFEXITED(status) && WEXITSTATUS(status) == 0;
        if (ended < 0 && errno != EINTR) return false;
        if (seconds_now() >= end) {
            // A second for the kill to be taken, and the run ends without it.
            if (stopped) return false;
            kill(pid, SIGKILL);
            stopped = true;
            end = seconds_now() + 1;
        }
        usleep(2000);
    }
}

static bool ends_with(const char *name, const char *suffix) {
    size_t length = strlen(name), tail = strlen(suffix);
    return length >= tail && strcmp(name + length - tail, suffix) == 0;
}

/// The build a mark is of, or false when the file is no mark.
static bool read_mark(const char *name, char uuid[UUID_LENGTH + 1]) {
    uuid_t parsed;
    if (strlen(name) <= UUID_LENGTH || name[UUID_LENGTH] != '.') return false;
    memcpy(uuid, name, UUID_LENGTH);
    uuid[UUID_LENGTH] = '\0';
    return uuid_parse(uuid, parsed) == 0;
}

typedef struct {
    char uuid[UUID_LENGTH + 1];
    char mark[PATH_MAX];
    /// Found dead long enough ago: the mark goes with the entry.
    bool settled;
} DeadRun;

/// The marks of the folder nobody holds, each named dead as it is found.
static int find_dead(const char *folder, double settle, DeadRun *found, int most) {
    DIR *listing = opendir(folder);
    if (listing == NULL) return 0;
    int count = 0;
    struct dirent *entry;
    while (count < most && (entry = readdir(listing)) != NULL) {
        DeadRun *dead = &found[count];
        char path[PATH_MAX];
        if (!read_mark(entry->d_name, dead->uuid)) continue;
        if (snprintf(path, sizeof path, "%s/%s", folder, entry->d_name) >= (int)sizeof path) continue;
        // A run still going holds its own; so does one that names it dead now.
        int lock = open(path, O_RDWR | O_EXLOCK | O_NONBLOCK | O_CLOEXEC);
        if (lock < 0) continue;
        bool known = ends_with(entry->d_name, dead_suffix);
        if (known) {
            strlcpy(dead->mark, path, sizeof dead->mark);
        } else {
            futimes(lock, NULL);
            known = snprintf(dead->mark, sizeof dead->mark, "%s%s", path, dead_suffix) < (int)sizeof dead->mark
                && rename(path, dead->mark) == 0;
        }
        struct stat facts;
        if (known && fstat(lock, &facts) == 0) {
            dead->settled = difftime(time(NULL), facts.st_mtimespec.tv_sec) >= settle;
            count++;
        }
        close(lock);
    }
    closedir(listing);
    return count;
}

bool symbols_run_end(SymbolsRun *run, const char *tool, double limit, double settle) {
    DeadRun *dead = calloc(DEAD_AT_ONCE, sizeof *dead);
    int count = dead == NULL ? 0 : find_dead(run->folder, settle, dead, DEAD_AT_ONCE);
    char *argv[4 + DEAD_AT_ONCE + 1] = {(char *)tool, "--quiet", "delete", run->uuid};
    for (int i = 0; i < count; i++) argv[4 + i] = dead[i].uuid;

    bool done = ran_well(argv, limit);
    if (done) {
        unlink(run->mark);
        for (int i = 0; i < count; i++) {
            if (dead[i].settled) unlink(dead[i].mark);
        }
    }
    close(run->lock);
    free(dead);
    free(run);
    return done;
}

static char own_uuid[UUID_LENGTH + 1];
static char own_folder[PATH_MAX];
static SymbolsRun *own_run;
static pid_t own_pid;

const char *symbols_own_uuid(void) { return own_uuid; }

const char *symbols_own_folder(void) { return own_run == NULL ? NULL : own_folder; }

static void end_own_run(void) {
    // A child the tests forked ends with the handlers of its parent: the run
    // is the parent's.
    if (own_run == NULL || getpid() != own_pid) return;
    SymbolsRun *run = own_run;
    own_run = NULL;
    symbols_run_end(run, "/usr/bin/symbolscache", 5, 60);
}

/// Finds the bundle this code was linked into: its UUID, and
/// `symbols-owed` beside `<name>.xctest/Contents/MacOS/<name>`.
static bool find_own_bundle(void) {
    Dl_info image;
    if (dladdr((const void *)find_own_bundle, &image) == 0) return false;
    const struct mach_header_64 *header = image.dli_fbase;
    if (header->magic != MH_MAGIC_64) return false;
    const char *next = (const char *)(header + 1);
    for (uint32_t i = 0; i < header->ncmds; i++) {
        const struct load_command *command = (const void *)next;
        if (command->cmd == LC_UUID) {
            uuid_unparse_upper(((const struct uuid_command *)command)->uuid, own_uuid);
        }
        next += command->cmdsize;
    }
    if (own_uuid[0] == '\0') return false;
    if (realpath(image.dli_fname, own_folder) == NULL) return false;
    for (int up = 0; up < 4; up++) {
        char *slash = strrchr(own_folder, '/');
        if (slash == NULL) return false;
        *slash = '\0';
    }
    return strlcat(own_folder, "/symbols-owed", sizeof own_folder) < sizeof own_folder;
}

__attribute__((constructor)) static void begin_own_run(void) {
    if (!find_own_bundle()) return;
    own_run = symbols_run_begin(own_folder, own_uuid);
    if (own_run == NULL) return;
    own_pid = getpid();
    atexit(end_own_run);
}

#endif
