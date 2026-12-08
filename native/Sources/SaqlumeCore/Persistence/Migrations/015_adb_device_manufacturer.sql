-- Who made the phone, beside the address it answered at.
--
-- The adb server's list carries a model and says nothing of its maker, and a
-- model can say nothing to a person: on 2026-10-14 the owner had «24117RN76O»
-- standing in his block as a phone's whole name and asked for the maker on its
-- card. The phone is asked at the press that writes this row, and the row is
-- what the card of a phone that has gone is drawn from — so the answer is kept
-- here, or the card would lose it the moment the phone left.
--
-- NULL for every row written before this migration, and for a phone that would
-- not say. A row learns its maker at the next press that reaches the phone.
ALTER TABLE adb_device_addresses ADD COLUMN manufacturer TEXT;

PRAGMA user_version = 15;
