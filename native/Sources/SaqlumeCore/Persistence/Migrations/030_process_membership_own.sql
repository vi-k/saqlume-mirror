-- Whether the session that claimed a process was started from saqlume
-- (task 606).
--
-- The load block counts what a closed session left running to saqlume when
-- the session was the owner's own, and to the rest of the machine when it was
-- not. The mark is the session's row's, and that row is gone by then. Null,
-- which every row from before is, means the owner's own.
ALTER TABLE process_membership ADD COLUMN own INTEGER;

PRAGMA user_version = 30;
