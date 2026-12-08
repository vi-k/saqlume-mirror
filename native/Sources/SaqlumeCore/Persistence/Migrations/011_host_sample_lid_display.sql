-- A jointly observed lid and built-in display state. Old history is unknown.
-- 0 open/off, 1 open/on, 2 closed/off, 3 closed/on; MAX selects an actual pair.
ALTER TABLE host_samples ADD COLUMN lid_display_state INTEGER
    CHECK (lid_display_state IN (0, 1, 2, 3) OR lid_display_state IS NULL);

PRAGMA user_version = 11;
