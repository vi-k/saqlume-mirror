-- The panel draws the machine's stepped states as rows on a common time axis:
-- how hot it was admitting to being, how hard it was pressed for memory, and
-- whether Saqlume was holding its lid shut. The first two were already in every
-- sample; the third was known only to the running helper, and a fact that lives
-- nowhere cannot be drawn behind the moment it was read.
--
-- Stored beside the machine's own measurements although it is Saqlume's doing
-- rather than the machine's: it is measured on the same cycle, it is read on the
-- same axis, and a second table would buy nothing but a join.
--
-- 0 for every row written before this migration. That is honest rather than
-- convenient: the helper that wrote them was holding nothing it could have
-- recorded, and the row draws no mark where nothing was held.
ALTER TABLE host_samples ADD COLUMN lid_held INTEGER NOT NULL DEFAULT 0;

PRAGMA user_version = 8;
