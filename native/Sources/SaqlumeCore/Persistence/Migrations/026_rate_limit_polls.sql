-- What asking claude itself for a login's limits adds to them (task 385).
--
-- `checked_at` is when the numbers were last known to be right, in seconds
-- since 1970: a poll's answer or a session's new one, though it said the same
-- numbers. `received_at` stays the moment they last changed. Null is a row
-- from before, whose numbers were last known right when they changed.
--
-- `polled` is what only the poll says, as JSON (`PolledLimits`): the limits of
-- single models and what is left of the credits, with the moment they were
-- asked for.
--
-- A window's reset is null from now on where its percentage is not: the
-- window has not begun since its last reset.
ALTER TABLE rate_limits ADD COLUMN checked_at REAL;
ALTER TABLE rate_limits ADD COLUMN polled TEXT;

PRAGMA user_version = 26;
