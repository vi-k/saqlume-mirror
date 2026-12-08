-- The name the phone goes by and the Android it runs, beside the address it
-- answered at.
--
-- A model is a code: the owner's Samsung is `SM_A556E` to the adb server and
-- «Galaxy A55 5G» to itself. On 2026-10-14 he took the name for the row and the
-- card and the version for the card — «берём имя и версию». The phone is asked
-- at the press that writes this row, and the row is what the block draws a
-- phone that has gone from, so the answers are kept here, or its row would go
-- back to the code the moment the phone left.
--
-- NULL for every row written before this migration, and for a phone that would
-- not say. A row learns them at the next press that reaches the phone.
ALTER TABLE adb_device_addresses ADD COLUMN phone_name TEXT;
ALTER TABLE adb_device_addresses ADD COLUMN android_release TEXT;
ALTER TABLE adb_device_addresses ADD COLUMN android_sdk INTEGER;

PRAGMA user_version = 16;
