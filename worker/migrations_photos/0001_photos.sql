-- Receipt photos, apart from the entries (which are in the other database). One shrunk JPEG per entry.
CREATE TABLE receipt_images (
  txn_id TEXT PRIMARY KEY,
  data BLOB NOT NULL,
  bytes INTEGER NOT NULL,
  updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ','now'))
);
