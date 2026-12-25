#ifndef C_SYMBOLS_TIDY_H
#define C_SYMBOLS_TIDY_H

#if defined(__APPLE__)

#include <stdbool.h>

// The test bundle's entry in macOS's symbols cache, taken away when a run of
// the tests ends (task 494). See CSymbolsTidy.c.

/// One process that runs the tests, and the mark that says it owes the cache
/// a deletion.
typedef struct SymbolsRun SymbolsRun;

/// Leaves a mark of the build `uuid` in `folder`, locked while this process
/// lives. NULL when no mark could be left.
SymbolsRun *_Nullable symbols_run_begin(const char *_Nonnull folder, const char *_Nonnull uuid);

/// Has `tool` delete the entries of this run's build and of the runs that
/// died without doing so, and frees `run`. Waits no longer than `limit`
/// seconds. A dead run's mark stays until `settle` seconds after it was first
/// found dead: ReportCrash writes the entry of a crashed process after its
/// death. False when `tool` did not do it; the marks then stay for the next
/// run.
bool symbols_run_end(SymbolsRun *_Nonnull run, const char *_Nonnull tool, double limit, double settle);

/// The folder of the marks of this very process, or NULL when it left none.
const char *_Nullable symbols_own_folder(void);

/// The UUID of the test bundle this code is linked into.
const char *_Nonnull symbols_own_uuid(void);

#endif

#endif
