import { Hono } from 'hono';
import type { AppEnv } from '../types';
import { normIso } from '../util';
import { ACCOUNT_COLS } from './payment_methods';
import { changedSince } from './transactions';

export const sync = new Hono<AppEnv>();

/**
 * Everything a phone fetches after sending its changes, in one answer instead of eight. The single routes stay for
 * older app versions.
 *   updated_since  entries changed after this time (all of them when left out)
 *   ledger_at      the ledger copy the phone has: when it is still the newest, the document is left out ("same")
 */
sync.get('/', async (c) => {
  const q = c.req.query();
  const db = c.env.DB;
  const [cats, methods, settings, bills, recurring, ledger, state] = await db.batch<Record<string, unknown>>([
    db.prepare('SELECT id, name, kind, sort_order, cap_default FROM categories ORDER BY sort_order, id'),
    db.prepare(`SELECT ${ACCOUNT_COLS} FROM payment_methods ORDER BY sort_order, id`),
    db.prepare('SELECT key, value FROM settings ORDER BY key'),
    db.prepare('SELECT * FROM bills ORDER BY due_date, id'),
    db.prepare('SELECT * FROM recurring WHERE deleted_at IS NULL ORDER BY day_of_month, id'),
    db.prepare('SELECT doc, updated_at FROM ledger WHERE id = 1'),
    db.prepare('SELECT doc, updated_at FROM app_state WHERE id = 1'),
  ]);
  const led = ledger.results[0];
  const same = led !== undefined && q.ledger_at === led.updated_at;
  return c.json({
    categories: cats.results,
    payment_methods: methods.results,
    settings: Object.fromEntries(settings.results.map((r) => [r.key, r.value])),
    transactions: await changedSince(db, q.updated_since === undefined ? null : normIso(q.updated_since, 'updated_since')),
    bills: bills.results,
    recurring: recurring.results,
    ledger: { doc: same ? null : (led?.doc ?? null), updated_at: led?.updated_at ?? null, same },
    state: { doc: state.results[0]?.doc ?? null, updated_at: state.results[0]?.updated_at ?? null },
  });
});
