-- Which devices a session waits for any one of (task 549).
--
-- A session that will do with any of several stands in the queue of each. The
-- places of one such request carry the same list: the keys of the devices it
-- named, this one among them, as a JSON array in the order named. Null is a
-- place of a session that waits for this device alone, which every row from
-- before is. A list that does not read is read as null: the place stands.
ALTER TABLE device_lease_queue ADD COLUMN among TEXT;

PRAGMA user_version = 28;
