-- Who waits for which phone, in what order (task 467).
--
-- `017_device_leases.sql` kept the lease alone: a place in the queue was taken
-- to be worth a few minutes. Since then a place lasts as long as the leases
-- ahead of it, hours of them, and on 2026-12-24 one restart of the helper took
-- twelve sessions' places away without a word to any.
--
-- `place` counts from 0 in the order of arrival. The holder is written as in
-- `device_leases`; `since` is when it came, `until` the end the desk gave its
-- place. The platform is the phone's: it is what a lease granted from the
-- queue needs and a waiter does not carry. A phone's rows are written with its
-- lease's in one transaction, so no crash leaves a session waiting for the
-- phone it holds, or neither holding nor waiting.
CREATE TABLE device_lease_queue (
    device TEXT NOT NULL,
    place INTEGER NOT NULL,
    platform TEXT NOT NULL,
    holder_kind TEXT NOT NULL CHECK (holder_kind IN ('session', 'owner')),
    holder_vendor TEXT,
    holder_session TEXT,
    holder_process TEXT,
    until REAL NOT NULL,
    since REAL NOT NULL,
    PRIMARY KEY (device, place)
);

PRAGMA user_version = 27;
