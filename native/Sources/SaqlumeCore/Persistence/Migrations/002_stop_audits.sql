CREATE TABLE stop_audits (
    event_id TEXT PRIMARY KEY REFERENCES events(id) ON DELETE CASCADE,
    version INTEGER NOT NULL CHECK(version = 1),
    result_id TEXT NOT NULL CHECK(length(result_id) BETWEEN 22 AND 128),
    record_json TEXT NOT NULL CHECK(length(record_json) <= 262144)
);

PRAGMA user_version=2;
