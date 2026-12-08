-- An incident carried why it opened only as an English sentence, so a reader in
-- another language had nothing of his own to build one from. The reason rides as
-- JSON beside the measurements it is read with: it is a small closed record, and
-- a column each would fix its shape in the schema rather than in the type.
--
-- `opened_reason` follows the same rule as `opened_message` and
-- `opened_measurements`: written when the incident opens, rewritten only when the
-- moment of opening changes.
--
-- Rows that predate these columns have no reason and never will. It cannot be
-- recovered after the fact, and guessing it from the text would be lying — the
-- same border already drawn for measurements one version ago. NULL rather than
-- an empty object, because absent is what they are, and a reader has to be able
-- to tell that apart from a reason that says nothing.
ALTER TABLE incidents ADD COLUMN reason TEXT;
ALTER TABLE incidents ADD COLUMN opened_reason TEXT;

-- The outbox holds a transition until its notification is delivered. Without the
-- reason here, a notification reloaded after a restart would have only the
-- English sentence to fall back on — which is exactly the case the owner is most
-- likely to meet, since a queue survives precisely what interrupts delivery.
ALTER TABLE rule_transition_outbox ADD COLUMN reason TEXT;

PRAGMA user_version = 6;
