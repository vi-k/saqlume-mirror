-- The last limits of a Claude subscription heard for each login, kept across
-- a restart of the helper.
--
-- Claude Code says how much of its five-hour and seven-day windows a login
-- has used only to the command of its status line, and that line runs when a
-- session asks it to: after an answer of the model, or on its own interval.
-- The helper restarts with every rebuild, and a week's number heard an hour
-- before is still worth showing after it (`RateLimitBook`).
--
-- A row is one login, by the word the panel gives it (`c1` for
-- `~/.claude-auth-1`); the shared login, which has no word, is the empty
-- string, which no word is. A window is its used percentage and the moment it
-- resets, in whole seconds since 1970 as Claude Code says it; both are null
-- for a window no session of the login has said yet. `received_at` is when
-- the numbers last changed, in seconds since 1970. The sessions that said
-- them are not kept: the numbers are the login's, merged from all of its
-- sessions (`RateLimitBook.apply`).
CREATE TABLE rate_limits (
    account_slot TEXT PRIMARY KEY NOT NULL,
    five_hour_percent REAL,
    five_hour_resets_at INTEGER,
    seven_day_percent REAL,
    seven_day_resets_at INTEGER,
    received_at REAL NOT NULL
);

PRAGMA user_version = 23;
