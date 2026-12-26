-- The previous refresh token now works until the device refreshes with the new one, however long
-- that takes (a phone can be suspended before it saves the new token). spent_refresh_hash is the
-- last token that stopped working; using it again means two copies of the session exist, and
-- revokes the device.
ALTER TABLE devices ADD COLUMN spent_refresh_hash TEXT;
CREATE INDEX devices_spent_refresh ON devices(spent_refresh_hash);
