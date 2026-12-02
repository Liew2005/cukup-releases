import { Hono } from 'hono';
import { HttpError, type AppEnv } from '../types';
import { ID_RE, bad } from '../util';

/** Receipt photos, one JPEG per entry, at /transactions/:id/receipt. */
export const receipts = new Hono<AppEnv>();

const MAX_BYTES = 1_000_000;

function entryId(raw: string): string {
  if (!ID_RE.test(raw)) throw bad('id must be 6 to 64 letters, digits, - or _');
  return raw;
}

receipts.get('/:id/receipt', async (c) => {
  const id = entryId(c.req.param('id'));
  const row = await c.env.DB.prepare('SELECT data, updated_at FROM receipt_images WHERE txn_id = ?').bind(id).first<{ data: ArrayBuffer | number[]; updated_at: string }>();
  if (!row) throw new HttpError(404, 'not_found', 'No photo for this entry');
  const bytes = row.data instanceof ArrayBuffer ? new Uint8Array(row.data) : Uint8Array.from(row.data);
  return new Response(bytes, { headers: { 'Content-Type': 'image/jpeg', 'Cache-Control': 'private, max-age=86400', 'X-Updated-At': row.updated_at } });
});

receipts.put('/:id/receipt', async (c) => {
  const id = entryId(c.req.param('id'));
  const type = c.req.header('content-type') ?? '';
  if (!type.startsWith('image/jpeg')) throw bad('send the photo as image/jpeg');
  const body = new Uint8Array(await c.req.arrayBuffer());
  if (body.length < 100) throw bad('the photo is empty');
  if (body.length > MAX_BYTES) throw bad('the photo is too large (1 MB at most)');
  if (body[0] !== 0xff || body[1] !== 0xd8) throw bad('that is not a JPEG');
  const entry = await c.env.DB.prepare('SELECT id FROM transactions WHERE id = ?').bind(id).first();
  if (!entry) throw new HttpError(404, 'not_found', 'Save the entry before its photo');
  await c.env.DB
    .prepare(
      `INSERT INTO receipt_images (txn_id, data, bytes) VALUES (?, ?, ?)
       ON CONFLICT(txn_id) DO UPDATE SET data = excluded.data, bytes = excluded.bytes, updated_at = strftime('%Y-%m-%dT%H:%M:%fZ','now')`,
    )
    .bind(id, body, body.length)
    .run();
  return c.json({ stored: true, bytes: body.length });
});

receipts.delete('/:id/receipt', async (c) => {
  const id = entryId(c.req.param('id'));
  await c.env.DB.prepare('DELETE FROM receipt_images WHERE txn_id = ?').bind(id).run();
  return c.json({ deleted: true });
});
