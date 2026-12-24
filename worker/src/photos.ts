import type { D1Database } from '@cloudflare/workers-types';
import type { Env } from './types';

/**
 * Receipt photos live in their own database (PHOTOS). They used to share DB with the entries, where they could have
 * filled its 500 MB; [upkeep] moves what is still there, a few at a time. Without a PHOTOS binding everything stays in DB.
 */
export const PHOTO_LIMIT_BYTES = 500_000_000;
const KEEP_DELETED_DAYS = 30;
const MOVE_PER_RUN = 5;

export const photoDb = (env: Env): D1Database => env.PHOTOS ?? env.DB;

export const asBytes = (data: ArrayBuffer | number[]): Uint8Array<ArrayBuffer> => (data instanceof ArrayBuffer ? new Uint8Array(data) : Uint8Array.from(data));

export type PhotoRow = { txn_id: string; data: ArrayBuffer | number[]; bytes: number; updated_at: string };

export async function readPhoto(env: Env, id: string): Promise<PhotoRow | null> {
  const q = 'SELECT txn_id, data, bytes, updated_at FROM receipt_images WHERE txn_id = ?';
  const row = await photoDb(env).prepare(q).bind(id).first<PhotoRow>();
  return row ?? (env.PHOTOS ? await env.DB.prepare(q).bind(id).first<PhotoRow>() : null); // not moved yet
}

export async function savePhoto(env: Env, id: string, body: Uint8Array): Promise<void> {
  await photoDb(env)
    .prepare(
      `INSERT INTO receipt_images (txn_id, data, bytes) VALUES (?, ?, ?)
       ON CONFLICT(txn_id) DO UPDATE SET data = excluded.data, bytes = excluded.bytes, updated_at = strftime('%Y-%m-%dT%H:%M:%fZ','now')`,
    )
    .bind(id, body, body.length)
    .run();
  if (env.PHOTOS) await env.DB.prepare('DELETE FROM receipt_images WHERE txn_id = ?').bind(id).run();
}

export async function deletePhoto(env: Env, id: string): Promise<void> {
  await photoDb(env).prepare('DELETE FROM receipt_images WHERE txn_id = ?').bind(id).run();
  if (env.PHOTOS) await env.DB.prepare('DELETE FROM receipt_images WHERE txn_id = ?').bind(id).run();
}

export async function photoUsage(env: Env): Promise<{ count: number; bytes: number; limit_bytes: number }> {
  const q = 'SELECT COUNT(*) AS n, COALESCE(SUM(bytes), 0) AS b FROM receipt_images';
  let count = 0;
  let bytes = 0;
  for (const db of env.PHOTOS ? [env.PHOTOS, env.DB] : [env.DB]) {
    const r = await db.prepare(q).first<{ n: number; b: number }>();
    count += r?.n ?? 0;
    bytes += r?.b ?? 0;
  }
  return { count, bytes, limit_bytes: PHOTO_LIMIT_BYTES };
}

/** Which entries have a photo, for the app's "Check my data". */
export async function photoIds(env: Env): Promise<string[]> {
  const ids = new Set<string>();
  for (const db of env.PHOTOS ? [env.PHOTOS, env.DB] : [env.DB]) {
    for (const r of (await db.prepare('SELECT txn_id FROM receipt_images').all<{ txn_id: string }>()).results) ids.add(r.txn_id);
  }
  return [...ids];
}

/** Copies a few photos out of the entries' database. The original goes only once the copy is there in full. */
async function moveSome(env: Env): Promise<number> {
  if (!env.PHOTOS) return 0;
  const rows = await env.DB.prepare('SELECT txn_id, data, bytes, updated_at FROM receipt_images LIMIT ?').bind(MOVE_PER_RUN).all<PhotoRow>();
  let moved = 0;
  for (const r of rows.results) {
    await env.PHOTOS
      .prepare('INSERT INTO receipt_images (txn_id, data, bytes, updated_at) VALUES (?, ?, ?, ?) ON CONFLICT(txn_id) DO NOTHING') // one already there is newer
      .bind(r.txn_id, asBytes(r.data), r.bytes, r.updated_at)
      .run();
    const copy = await env.PHOTOS.prepare('SELECT bytes, length(data) AS n FROM receipt_images WHERE txn_id = ?').bind(r.txn_id).first<{ bytes: number; n: number }>();
    if (!copy || copy.n !== copy.bytes) continue;
    await env.DB.prepare('DELETE FROM receipt_images WHERE txn_id = ?').bind(r.txn_id).run();
    moved++;
  }
  return moved;
}

/** Removes photos whose entry was deleted over 30 days ago (Undo is long gone by then). */
async function dropOld(env: Env, now: Date): Promise<number> {
  const cutoff = new Date(now.getTime() - KEEP_DELETED_DAYS * 86_400_000).toISOString();
  const have = await photoDb(env).prepare('SELECT txn_id FROM receipt_images').all<{ txn_id: string }>();
  if (have.results.length === 0) return 0;
  const gone = await env.DB
    .prepare('SELECT id FROM transactions WHERE deleted_at IS NOT NULL AND deleted_at < ? AND id IN (SELECT value FROM json_each(?))')
    .bind(cutoff, JSON.stringify(have.results.map((r) => r.txn_id)))
    .all<{ id: string }>();
  if (gone.results.length === 0) return 0;
  await photoDb(env).prepare('DELETE FROM receipt_images WHERE txn_id IN (SELECT value FROM json_each(?))').bind(JSON.stringify(gone.results.map((r) => r.id))).run();
  return gone.results.length;
}

export async function upkeep(env: Env, now: Date = new Date()): Promise<{ moved: number; dropped: number }> {
  return { moved: await moveSome(env), dropped: await dropOld(env, now) };
}
