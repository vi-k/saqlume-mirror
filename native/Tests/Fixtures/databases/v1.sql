CREATE TABLE host_samples (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    captured_at REAL NOT NULL,
    cpu_percent REAL NOT NULL,
    memory_used_bytes INTEGER NOT NULL,
    memory_total_bytes INTEGER NOT NULL,
    memory_compressed_bytes INTEGER NOT NULL,
    memory_pressure TEXT NOT NULL,
    swap_delta_bytes INTEGER NOT NULL,
    thermal_state TEXT NOT NULL,
    disk_free_bytes INTEGER NOT NULL,
    disk_free_percent REAL NOT NULL,
    user_process_count INTEGER NOT NULL
);

CREATE INDEX host_samples_captured_at_idx ON host_samples(captured_at, id);

CREATE TABLE sessions (
    id TEXT PRIMARY KEY,
    vendor TEXT NOT NULL,
    state TEXT NOT NULL,
    cwd_basename TEXT NOT NULL,
    started_at REAL NOT NULL,
    ended_at REAL
);

CREATE INDEX sessions_ended_at_idx ON sessions(ended_at);

CREATE TABLE agent_samples (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    session_id TEXT NOT NULL REFERENCES sessions(id) ON DELETE CASCADE,
    captured_at REAL NOT NULL,
    cpu_percent REAL NOT NULL,
    memory_bytes INTEGER NOT NULL
);

CREATE INDEX agent_samples_captured_at_idx ON agent_samples(captured_at, id);

CREATE TABLE events (
    id TEXT PRIMARY KEY,
    type TEXT NOT NULL,
    occurred_at REAL NOT NULL
);

CREATE INDEX events_occurred_at_idx ON events(occurred_at);

CREATE TABLE incidents (
    id TEXT PRIMARY KEY,
    rule_id TEXT NOT NULL,
    severity TEXT NOT NULL,
    status TEXT NOT NULL,
    message TEXT NOT NULL,
    opened_at REAL NOT NULL,
    closed_at REAL
);

CREATE INDEX incidents_closed_at_idx ON incidents(closed_at);

CREATE TABLE settings (
    key TEXT PRIMARY KEY,
    value TEXT NOT NULL,
    updated_at REAL NOT NULL
);

PRAGMA user_version=1;
