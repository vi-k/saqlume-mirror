-- Which session holds which phone, until when.
--
-- On 2026-11-04 the owner asked for a lease of Saqlume's own: the helper keeps
-- it, the agents take and drop phones through it, and the panel shows it. The
-- table is the lease and nothing else; the queue of those waiting is not kept,
-- because a place in it is worth a few minutes and a restart may forget it.
--
-- `device` is the phone itself (`ro.serialno`, UDID), not the way it is reached,
-- so a cable and an address are one row. A holder is a session (its vendor and
-- id) or the owner, who has no session. `until` and `taken_at` are seconds since
-- 1970, like `remembered_at` beside them. A row whose `until` has passed is a
-- free phone; the lease desk removes the row when it settles. `apps` is a JSON
-- array of application ids.
CREATE TABLE device_leases (
    device TEXT PRIMARY KEY,
    platform TEXT NOT NULL,
    holder_kind TEXT NOT NULL CHECK (holder_kind IN ('session', 'owner')),
    holder_vendor TEXT,
    holder_session TEXT,
    until REAL NOT NULL,
    apps TEXT NOT NULL DEFAULT '[]',
    taken_at REAL NOT NULL
);

PRAGMA user_version = 17;
