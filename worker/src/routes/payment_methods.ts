import { Hono } from 'hono';
import { HttpError, type AppEnv } from '../types';
import { bad, isInt, oneOf, readJson, reqStr } from '../util';

export const paymentMethods = new Hono<AppEnv>();

export const PAY_TYPES = ['cash', 'debit', 'credit_card', 'spaylater', 'ewallet'] as const;
const COLS = 'id, name, type, sort_order';
const MAX_METHODS = 40;

interface Row {
  id: number;
  name: string;
  type: string;
  sort_order: number;
}

function methodId(raw: string): number {
  const id = Number(raw);
  if (!isInt(id, 1, 1_000_000)) throw bad('id must be a number');
  return id;
}

paymentMethods.get('/', async (c) => {
  const res = await c.env.DB.prepare(`SELECT ${COLS} FROM payment_methods ORDER BY sort_order, id`).all();
  return c.json({ payment_methods: res.results });
});

paymentMethods.post('/', async (c) => {
  const b = await readJson(c);
  const name = reqStr(b.name, 'name', 40);
  const type = oneOf(b.type, PAY_TYPES, 'type');
  const db = c.env.DB;
  const count = await db.prepare('SELECT COUNT(*) AS n FROM payment_methods').first<{ n: number }>();
  if ((count?.n ?? 0) >= MAX_METHODS) throw bad(`You can have up to ${MAX_METHODS} payment methods`);
  if (await db.prepare('SELECT id FROM payment_methods WHERE lower(name) = lower(?)').bind(name).first()) throw bad('A payment method with that name already exists');
  const row = await db
    .prepare(`INSERT INTO payment_methods (name, type, sort_order) VALUES (?, ?, (SELECT COALESCE(MAX(sort_order), 0) + 1 FROM payment_methods)) RETURNING ${COLS}`)
    .bind(name, type)
    .first<Row>();
  return c.json({ payment_method: row }, 201);
});

/** Rename, change type or reorder. Entries keep the name and type they were saved with. */
paymentMethods.put('/:id', async (c) => {
  const id = methodId(c.req.param('id'));
  const b = await readJson(c);
  const db = c.env.DB;
  const cur = await db.prepare(`SELECT ${COLS} FROM payment_methods WHERE id = ?`).bind(id).first<Row>();
  if (!cur) throw new HttpError(404, 'not_found', 'No such payment method');
  let name = cur.name;
  if (b.name !== undefined) {
    name = reqStr(b.name, 'name', 40);
    if (name.toLowerCase() !== cur.name.toLowerCase() && (await db.prepare('SELECT id FROM payment_methods WHERE lower(name) = lower(?) AND id <> ?').bind(name, id).first())) {
      throw bad('A payment method with that name already exists');
    }
  }
  const type = b.type === undefined ? cur.type : oneOf(b.type, PAY_TYPES, 'type');
  let sort = cur.sort_order;
  if (b.sort_order !== undefined) {
    if (!isInt(b.sort_order, 0, 10_000)) throw bad('sort_order must be a whole number');
    sort = b.sort_order;
  }
  const row = await db.prepare(`UPDATE payment_methods SET name = ?, type = ?, sort_order = ? WHERE id = ? RETURNING ${COLS}`).bind(name, type, sort, id).first<Row>();
  return c.json({ payment_method: row });
});

/** Removes a method from the list. Entries saved with it keep their name and type. */
paymentMethods.delete('/:id', async (c) => {
  const id = methodId(c.req.param('id'));
  const db = c.env.DB;
  const count = await db.prepare('SELECT COUNT(*) AS n FROM payment_methods').first<{ n: number }>();
  if ((count?.n ?? 0) <= 1) throw bad('Keep at least one payment method');
  const res = await db.prepare('DELETE FROM payment_methods WHERE id = ?').bind(id).run();
  if ((res.meta.changes ?? 0) === 0) throw new HttpError(404, 'not_found', 'No such payment method');
  return c.json({ deleted: true });
});
