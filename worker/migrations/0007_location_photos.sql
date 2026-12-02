-- Where you were when you paid, and the receipt photo.
ALTER TABLE transactions ADD COLUMN lat REAL;
ALTER TABLE transactions ADD COLUMN lng REAL;
ALTER TABLE transactions ADD COLUMN place TEXT;

-- One shrunk JPEG per entry (about 150 KB), kept apart from the entries so syncing entries stays light.
CREATE TABLE receipt_images (
  txn_id TEXT PRIMARY KEY,
  data BLOB NOT NULL,
  bytes INTEGER NOT NULL,
  updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ','now'))
);
