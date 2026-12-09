-- The projects the helper has had a tracker desk for, kept across a restart
-- of the helper.
--
-- `/clear` and `/resume` give a running Claude Code another session id, and
-- `/new` a Codex window another thread; the sampling cycle hands what the old
-- id held in the trackers, and what it held when its tasks closed, on to the
-- new one (`handTheTrackerToTheNewSession`, task 182). A session holds and
-- closes tasks of other projects than its folder's, and until this table the
-- cycle knew only the desks of this run: a project whose desk a restarted
-- helper had not opened yet kept the old id, live and in its archive, and the
-- session's Conversation lost its tasks there (the second review of task 182,
-- finding 2). Every desk the helper makes names its project here, and the
-- cycle hands the old id on in each of them at once, as in the open ones.
--
-- A row is one project, by the path of its main checkout, as the desks are
-- keyed. Nothing else is kept: not the hand-overs, which are made when the
-- cycle sees them, nor which session held what, which the trackers say. A
-- project whose tracker is gone is forgotten at the next hand-over.
CREATE TABLE tracker_projects (
    project TEXT PRIMARY KEY NOT NULL
);

PRAGMA user_version = 24;
