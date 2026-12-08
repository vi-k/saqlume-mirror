-- Whether the lid was actually shut, which is not the same question as whether
-- Saqlume was holding it that way. The hold stands with the lid up while agents
-- work, and a lid shut without a hold is the ordinary case — so the row drawn
-- from `lid_held` answered «did Saqlume act» where the owner was asking «was the
-- Mac closed».
--
-- The helper has always read this (`AppleClamshellState`, the same reading the
-- lid budget counts from) and has always published it in the live snapshot. It
-- was never written down, so it could not be drawn behind the moment it was
-- read — the same gap `lid_held` closed one migration ago, for the fact beside
-- it.
--
-- 0 for every row written before this migration, and that is a claim the drawing
-- has to carry rather than hide: a helper that did not record the lid did not
-- record it open either. The panel draws the line from the first sample a helper
-- that knows this wrote, and nothing before it.
ALTER TABLE host_samples ADD COLUMN lid_closed INTEGER NOT NULL DEFAULT 0;

PRAGMA user_version = 9;
