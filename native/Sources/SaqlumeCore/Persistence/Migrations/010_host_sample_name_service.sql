-- Name resolution was already measured for the network rule, but the reading
-- was discarded after evaluation. Keeping it with the host sample lets history
-- draw the same fact the rule saw.
--
-- Existing rows stay NULL because no later observation can recover whether name
-- resolution worked at their capture time.
ALTER TABLE host_samples ADD COLUMN has_name_service INTEGER
    CHECK (has_name_service IN (0, 1) OR has_name_service IS NULL);

PRAGMA user_version = 10;
