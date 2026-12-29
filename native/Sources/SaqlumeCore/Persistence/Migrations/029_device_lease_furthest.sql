-- How far a lease can be extended while others wait for the device (task 601).
--
-- While somebody waits, the holder can move the end of its lease by an hour in
-- all, at once or in parts. This is the moment past which the end does not go:
-- written at the first such extension, so that neither another one nor a
-- restart gives a second hour, and at the end the owner cut the lease to when
-- they asked for the device back. Null, which every row from before is, means
-- an hour past `until`.
ALTER TABLE device_leases ADD COLUMN furthest REAL;

PRAGMA user_version = 29;
