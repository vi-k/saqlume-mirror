-- The last conversation each Claude Code row carried, kept across a restart
-- of the helper.
--
-- `/clear` and `/resume` give a running Claude Code another session id while
-- its row stays, and the sampling cycle hands what the old id held, a phone's
-- lease or a place in its queue, on to the new one (`ClaudeRowConversations`).
-- Until this table the old id was memory alone: a helper restarted between
-- the change and its first cycle saw the new id only, and the lease stayed
-- with a session nobody runs until its term ran out (trace `stranded.out` of
-- the lease model, 2026-11-27).
--
-- A row is one agent row, by the id the helper gives it from its process, and
-- the conversation it last named. Nothing else is kept: the time it was last
-- seen is the start that reads it back, and a row whose process is gone is
-- forgotten, here as in memory, `ClaudeRowConversations.keep` later.
CREATE TABLE claude_row_conversations (
    row_id TEXT PRIMARY KEY NOT NULL,
    conversation TEXT NOT NULL
);

PRAGMA user_version = 20;
