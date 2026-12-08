-- A notification is always sent from a transition read back out of this table,
-- never from the one held in memory: the outbox is what makes delivery survive a
-- restart, and every transition goes through it. So a field the table does not
-- have is a field delivery never sees.
--
-- `held_since` is when the condition began, which is earlier than the incident
-- opened by exactly the wait the rule makes before opening. The all-clear says
-- how long it lasted, and without this it could only count from the opening —
-- so the owner read «длилось 47 минут» under an all-clear whose own update, two
-- minutes earlier, had said the process had been holding for 55. Both numbers
-- were right and the pair was not.
--
-- NULL for every row written before this migration: the moment cannot be
-- recovered after the fact, and delivery falls back to the opening for those,
-- exactly as it did for all of them until now.
ALTER TABLE rule_transition_outbox ADD COLUMN held_since REAL;

PRAGMA user_version = 7;
