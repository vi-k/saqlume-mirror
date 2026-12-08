CREATE TABLE rule_transition_outbox (
    sequence INTEGER PRIMARY KEY AUTOINCREMENT,
    stable_id TEXT NOT NULL UNIQUE,
    kind TEXT NOT NULL CHECK (kind IN ('opened', 'updated', 'escalated', 'recovered')),
    incident_id TEXT NOT NULL,
    rule_id TEXT NOT NULL,
    target_identity TEXT NOT NULL,
    severity TEXT NOT NULL CHECK (severity IN ('warning', 'critical')),
    message TEXT NOT NULL,
    occurred_at REAL NOT NULL,
    opened_at REAL NOT NULL,
    cooldown REAL NOT NULL CHECK (cooldown >= 0)
);

CREATE INDEX idx_rule_transition_outbox_sequence
ON rule_transition_outbox(sequence);

PRAGMA user_version = 3;
