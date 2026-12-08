-- The address a phone answered at, so a vanished server does not cost a cable.
--
-- Measured 2026-09-21: the adb server disappeared three times in an afternoon
-- and the phone kept listening on 5555 each time. Reconnecting then wants one
-- `host:connect` and nothing else — but the address is readable only off the
-- phone, and the phone is reachable only over USB, so without this row the
-- panel has nothing to offer in the one minute it is needed.
--
-- One row per device, written only after a connect that worked. Retention does
-- not prune it: there are as many rows as the owner has phones, and an address
-- is useful exactly when nothing else knows it. The age travels with it because
-- the panel shows how old the promise is instead of implying it is current.
CREATE TABLE adb_device_addresses (
    serial TEXT PRIMARY KEY NOT NULL,
    model TEXT,
    address TEXT NOT NULL,
    remembered_at REAL NOT NULL
);

PRAGMA user_version = 13;
