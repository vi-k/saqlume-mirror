-- Whether a lease is a claim: a phone the desk handed to the first in its
-- queue for ten minutes, whose holder has not started on it yet.
--
-- Until this column a claim was memory alone, and after a restart of the
-- helper it was a lease like any other: its holder's first take, with others
-- still waiting, kept the ten minutes instead of starting the term it asked
-- for (the lease model, 2026-11-28). 1 is a claim, 0 a lease begun; a row from
-- before is a lease begun.
ALTER TABLE device_leases ADD COLUMN claim INTEGER NOT NULL DEFAULT 0;

PRAGMA user_version = 21;
