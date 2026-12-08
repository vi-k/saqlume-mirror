-- An incident was written by one upsert that overwrote `message` on every
-- observation, so the sentence that opened it was destroyed by the sentence that
-- closed it: a recovered incident always displayed a healthy reading beside a
-- warning. This column holds the opening evidence, and the upsert never updates
-- it.
--
-- Rows written before this column existed are backfilled from what they hold
-- now. For an incident still open that is correct. For one already recovered it
-- is the recovery text, because the opening evidence no longer exists anywhere.
ALTER TABLE incidents ADD COLUMN opened_message TEXT NOT NULL DEFAULT '';

UPDATE incidents SET opened_message = message;

PRAGMA user_version = 4;
