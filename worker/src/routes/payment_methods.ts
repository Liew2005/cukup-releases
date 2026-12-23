import { Hono } from 'hono';
import { HttpError, type AppEnv } from '../types';
import { bad, isInt, nowIso, oneOf, optStr, readJson, reqStr } from '../util';

/** Your accounts: each card, e-wallet, cash. (The table and route are still called payment methods, as older app versions know them.) */
export const paymentMethods = new Hono<AppEnv>();

export const PAY_TYPES = ['cash', 'debit', 'credit_card', 'spaylater', 'ewallet'] as const;
/** What an entry saved before accounts had names is shown as. Same words as payTypeLabels in the app. */
const TYPE_LABELS: Record<string, string> = { ewallet: 'E-wallet', debit: 'Debit', credit_card: 'Credit card', cash: 'Cash', spaylater: 'SPayLater' };
const COLORS = ['red', 'blue', 'teal', 'plum', 'olive', 'grey', 'forest'] as const;
export const ACCOUNT_COLS = 'id, name, type, sort_order, bank, last4, color, wallet_name';
const MAX_METHODS = 40;
const TAKEN = 'An account with that name already exists';

interface Row {
  id: number;
  name: string;
  type: string;
  sort_order: number;
  bank: string | null;
  last4: string | null;
  color: string | null;
  wallet_name: string | null;
}

function methodId(raw: string): number {
  const id = Number(raw);
  if (!isInt(id, 1, 1_000_000)) throw bad('id must be a number');
  return id;
}

/** Only ever the last 4 digits: anything longer, such as a whole card number, is refused. */
function last4Of(v: unknown): string | null {
  if (v === undefined || v === null || v === '') return null;
  if (typeof v !== 'string' || !/^\d{4}$/.test(v)) throw bad('last4 must be exactly 4 digits');
  return v;
}

const colorOf = (v: unknown) => (v === undefined || v === null || v === '' ? null : oneOf(v, COLORS, 'color'));
const endDigits = (name: string) => /\D(\d{4})$/.exec(name)?.[1] ?? null;

paymentMethods.get('/', async (c) => {
  const res = await c.env.DB.prepare(`SELECT ${ACCOUNT_COLS} FROM payment_methods ORDER BY sort_order, id`).all();
  return c.json({ payment_methods: res.results });
});

paymentMethods.post('/', async (c) => {
  const b = await readJson(c);
  const name = reqStr(b.name, 'name', 40);
  const type = oneOf(b.type, PAY_TYPES, 'type');
  const bank = optStr(b.bank, 'bank', 30);
  const last4 = last4Of(b.last4);
  const color = colorOf(b.color);
  const wallet = optStr(b.wallet_name, 'wallet_name', 80);
  const db = c.env.DB;
  const count = await db.prepare('SELECT COUNT(*) AS n FROM payment_methods').first<{ n: number }>();
  if ((count?.n ?? 0) >= MAX_METHODS) throw bad(`You can have up to ${MAX_METHODS} accounts`);
  if (await db.prepare('SELECT id FROM payment_methods WHERE lower(name) = lower(?)').bind(name).first()) throw bad(TAKEN);
  const row = await db
    .prepare(
      `INSERT INTO payment_methods (name, type, sort_order, bank, last4, color, wallet_name)
       VALUES (?, ?, (SELECT COALESCE(MAX(sort_order), 0) + 1 FROM payment_methods), ?, ?, ?, ?) RETURNING ${ACCOUNT_COLS}`,
    )
    .bind(name, type, bank, last4, color, wallet)
    .first<Row>();
  return c.json({ payment_method: row }, 201);
});

/**
 * Change an account. Fields left out keep their value. A new name is also put on everything already paid with the account,
 * so its total stays whole; `renamed_at` is the time given to those entries.
 */
paymentMethods.put('/:id', async (c) => {
  const id = methodId(c.req.param('id'));
  const b = await readJson(c);
  const db = c.env.DB;
  const cur = await db.prepare(`SELECT ${ACCOUNT_COLS} FROM payment_methods WHERE id = ?`).bind(id).first<Row>();
  if (!cur) throw new HttpError(404, 'not_found', 'No such account');
  let name = cur.name;
  if (b.name !== undefined) {
    name = reqStr(b.name, 'name', 40);
    if (name.toLowerCase() !== cur.name.toLowerCase() && (await db.prepare('SELECT id FROM payment_methods WHERE lower(name) = lower(?) AND id <> ?').bind(name, id).first())) {
      throw bad(TAKEN);
    }
  }
  const type = b.type === undefined ? cur.type : oneOf(b.type, PAY_TYPES, 'type');
  let sort = cur.sort_order;
  if (b.sort_order !== undefined) {
    if (!isInt(b.sort_order, 0, 10_000)) throw bad('sort_order must be a whole number');
    sort = b.sort_order;
  }
  const bank = b.bank === undefined ? cur.bank : optStr(b.bank, 'bank', 30);
  const last4 = b.last4 === undefined ? cur.last4 : last4Of(b.last4);
  const color = b.color === undefined ? cur.color : colorOf(b.color);
  const renamed = name !== cur.name;
  // a card that Google Wallet named keeps that name on the side, so its payments still find it
  const wallet = cur.wallet_name ?? (renamed && endDigits(cur.name) ? cur.name : null);

  const change = db
    .prepare(`UPDATE payment_methods SET name = ?, type = ?, sort_order = ?, bank = ?, last4 = ?, color = ?, wallet_name = ? WHERE id = ? RETURNING ${ACCOUNT_COLS}`)
    .bind(name, type, sort, bank, last4, color, wallet, id);
  if (!renamed) return c.json({ payment_method: await change.first<Row>(), renamed_at: null });

  const at = nowIso();
  const labelled = Object.keys(TYPE_LABELS).find((t) => TYPE_LABELS[t].toLowerCase() === cur.name.toLowerCase()) ?? '';
  const paidWithIt = `direction = 'spend' AND (lower(payment_method) = lower(?) OR (COALESCE(trim(payment_method), '') = '' AND payment_type = ?))`;
  const [row] = await db.batch<Row>([
    change,
    db.prepare(`UPDATE transactions SET payment_method = ?, updated_at = ? WHERE ${paidWithIt}`).bind(name, at, cur.name, labelled),
    db.prepare(`UPDATE recurring SET payment_method = ?, updated_at = ? WHERE ${paidWithIt}`).bind(name, at, cur.name, labelled),
  ]);
  return c.json({ payment_method: row.results[0], renamed_at: at });
});

/** Removes an account from the list. Entries paid with it keep its name and type. */
paymentMethods.delete('/:id', async (c) => {
  const id = methodId(c.req.param('id'));
  const db = c.env.DB;
  const count = await db.prepare('SELECT COUNT(*) AS n FROM payment_methods').first<{ n: number }>();
  if ((count?.n ?? 0) <= 1) throw bad('Keep at least one account');
  const res = await db.prepare('DELETE FROM payment_methods WHERE id = ?').bind(id).run();
  if ((res.meta.changes ?? 0) === 0) throw new HttpError(404, 'not_found', 'No such account');
  return c.json({ deleted: true });
});
