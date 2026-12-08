-- The installs and uninstalls the guard let through for a session holding no
-- lease on the phone.
--
-- On 2026-11-05 the owner asked whether Saqlume can tell when someone installs
-- or removes an app without a lease, and only agents' work interests him. The
-- guard already sees each such command, so it is written down here: the phone
-- (`device`, the lease's key), when (`at`, seconds since 1970, like `until`
-- beside it), the bridge's phrase for the command (`what`), the app id when the
-- bridge read one, and the session that ran it. A row says the guard let the
-- command through, not that the app was installed: the command may still fail,
-- or the owner may refuse it.
--
-- The lease journal keeps at most 20 rows per phone and none older than seven
-- days, and prunes the rest whenever it writes and whenever it loads.
CREATE TABLE device_lease_journal (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    device TEXT NOT NULL,
    platform TEXT NOT NULL,
    at REAL NOT NULL,
    what TEXT NOT NULL,
    app TEXT,
    session_vendor TEXT NOT NULL,
    session_id TEXT NOT NULL
);

CREATE INDEX device_lease_journal_device_at_idx ON device_lease_journal(device, at);

PRAGMA user_version = 18;
