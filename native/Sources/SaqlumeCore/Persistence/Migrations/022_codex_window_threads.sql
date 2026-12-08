-- The thread each Codex window last showed alone, kept across a restart of
-- the helper.
--
-- `/new` and `/resume` give a running Codex window another thread while its
-- row stays, and the sampling cycle hands what the old thread held, a phone's
-- lease, a place in its queue or a task of the tracker, on to the new one
-- (`CodexWindowThreads`). Until this table the old thread was memory alone: a
-- helper restarted after Codex wrote the new thread down and before a cycle
-- saw it there knew the new thread only, and what the old one held stayed
-- with a thread nobody runs, for any session to take (world codex_restart of
-- the tracker model, 2026-12-02).
--
-- A row is one window: its process's identity (`pid`, `start_time` in
-- microseconds since 1970 as libproc gives it, `uid`), as in
-- `process_membership`, and the thread it last showed alone. Rows leave when
-- the window does: the first cycle after a start forgets every window it
-- does not see.
CREATE TABLE codex_window_threads (
    pid INTEGER NOT NULL,
    start_time INTEGER NOT NULL,
    uid INTEGER NOT NULL,
    thread TEXT NOT NULL,
    PRIMARY KEY (pid, start_time, uid)
);

PRAGMA user_version = 22;
