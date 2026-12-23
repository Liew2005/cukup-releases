import { Hono } from 'hono';
import { asBytes, deletePhoto, readPhoto, savePhoto } from '../photos';
import { HttpError, type AppEnv } from '../types';
import { ID_RE, bad } from '../util';

/** Receipt photos, one JPEG per entry, at /transactions/:id/receipt. Where they are kept: ../photos.ts. */
export const receipts = new Hono<AppEnv>();

const MAX_BYTES = 1_000_000;

function entryId(raw: string): string {
  if (!ID_RE.test(raw)) throw bad('id must be 6 to 64 letters, digits, - or _');
  return raw;
}

receipts.get('/:id/receipt', async (c) => {
  const row = await readPhoto(c.env, entryId(c.req.param('id')));
  if (!row) throw new HttpError(404, 'not_found', 'No photo for this entry');
  return new Response(asBytes(row.data), { headers: { 'Content-Type': 'image/jpeg', 'Cache-Control': 'private, max-age=86400', 'X-Updated-At': row.updated_at } });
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
  await savePhoto(c.env, id, body);
  return c.json({ stored: true, bytes: body.length });
});

receipts.delete('/:id/receipt', async (c) => {
  await deletePhoto(c.env, entryId(c.req.param('id')));
  return c.json({ deleted: true });
});
