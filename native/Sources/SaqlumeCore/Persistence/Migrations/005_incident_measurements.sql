-- An incident carried its evidence as a sentence and nothing else, so the panel
-- had no way to render a measurement in the units it renders thresholds in. The
-- owner read `Opens at 1.0 GB` beside `Swap grew by 313851904 bytes` and had to
-- divide in his head to find out whether the two agreed.
--
-- The facts ride as JSON: a list of measurements is a list, and giving each one
-- a column would fix the number of them a rule may take.
--
-- `opened_measurements` follows the same rule as `opened_message`: written when
-- the incident opens, rewritten only when the moment of opening changes. Rows
-- that predate this column have no facts and never will; the panel shows them
-- the way it always has, by their sentence.
ALTER TABLE incidents ADD COLUMN measurements TEXT NOT NULL DEFAULT '[]';
ALTER TABLE incidents ADD COLUMN opened_measurements TEXT NOT NULL DEFAULT '[]';

-- The outbox holds transitions until a notification is delivered. It stores this
-- only so a transition reloaded from disk is the transition that was written;
-- nothing in delivery reads it.
ALTER TABLE rule_transition_outbox ADD COLUMN measurements TEXT NOT NULL DEFAULT '[]';

PRAGMA user_version = 5;
