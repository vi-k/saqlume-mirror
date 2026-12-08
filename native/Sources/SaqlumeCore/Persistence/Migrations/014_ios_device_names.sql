-- What an iPhone said about itself, kept so the panel never has to ask it over
-- Wi-Fi.
--
-- Measured 2026-09-23: a question to a phone on Wi-Fi sync travels through the
-- Bonjour record `usbmuxd` holds for it, and a phone that does not answer takes
-- that record down with it — the row leaves the panel until the network says
-- something new. That day it was an hour, and only a cable ended it. Down the
-- cable the same question costs six milliseconds and disturbs nothing.
--
-- So the phone is asked on the cable and remembered here, and a row drawn over
-- Wi-Fi is drawn from this table. One row per device, by the UDID: it outlives
-- cables, addresses and names. Retention does not prune it — there are as many
-- rows as the owner has phones. Everything but the UDID may be NULL, because a
-- phone can decline to say any of it.
CREATE TABLE ios_device_names (
    udid TEXT PRIMARY KEY NOT NULL,
    name TEXT,
    model TEXT,
    system_version TEXT,
    remembered_at REAL NOT NULL
);

PRAGMA user_version = 14;
