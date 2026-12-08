-- When the trouble behind an incident began, which is earlier than the incident
-- opened: by the wait the rule makes before it may speak, and for a rule that
-- reads a window by the age of the oldest sample its number was built from.
--
-- The outbox has held this since migration 7 and the all-clear counts from it,
-- so the owner's phone already reads the whole stretch. The panel could not:
-- a card builds its period from `opened_at`, and for the swap incident of
-- 2026-09-11 that was two minutes ten seconds short of what Telegram said about
-- the same incident.
--
-- NULL for every row written before this migration. The moment cannot be
-- recovered after the fact, and a card without it falls back to the opening,
-- which is what every card did until now.
ALTER TABLE incidents ADD COLUMN held_since REAL;

PRAGMA user_version = 12;
