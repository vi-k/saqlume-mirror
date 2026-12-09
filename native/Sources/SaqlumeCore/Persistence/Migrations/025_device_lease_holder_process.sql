-- The root process of a lease's holder: its pid, start time and uid, by
-- spaces (`ProcessIdentity.written`).
--
-- A holder was its session's id alone, and `/resume` opens the same id in
-- another process: a conversation resumed beside a running session took that
-- session's phone for its own (task 179). Whose a lease is now goes by the
-- process too (`heldBy`): a running process holds under any of its ids, and
-- one gone hands what it held to whoever opens its id again. Null is a holder
-- of no known process — the owner, a thread on Codex's shared server, a row
-- from before — which goes by its id.
ALTER TABLE device_leases ADD COLUMN holder_process TEXT;

PRAGMA user_version = 25;
