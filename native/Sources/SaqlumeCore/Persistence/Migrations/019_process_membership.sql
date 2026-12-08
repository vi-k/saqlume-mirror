-- Which session once claimed which process, kept across a restart of the
-- helper.
--
-- A process tree says whose a process is only while the whole tree is there;
-- an orphan is worth showing exactly when its session is gone, so the helper
-- writes the answer down while it can still be read (`DescendantMembership`).
-- Until this table that was memory alone, and on 2026-11-05 a `dart analyze`
-- server sat under launchd for four days, invisible, because the helper had
-- been restarted since its session claimed it. The owner's word that day:
-- «делай сразу».
--
-- A row is one process: its identity (`pid`, `start_time` in microseconds
-- since 1970 as libproc gives it, `uid`), so that a pid reused by another
-- process is a different row, and the session that claimed it with the name
-- that session went by. Rows leave when the process does: the first cycle
-- after a start drops every one whose process is gone.
CREATE TABLE process_membership (
    pid INTEGER NOT NULL,
    start_time INTEGER NOT NULL,
    uid INTEGER NOT NULL,
    session_id TEXT NOT NULL,
    session_label TEXT,
    PRIMARY KEY (pid, start_time, uid)
);

PRAGMA user_version = 19;
