// Run with `wrangler dev` already serving on BASE. Usage: node --test scripts/smoke.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';

const BASE = process.env.BASE ?? 'http://127.0.0.1:8787';
const PASSWORD = process.env.TEST_PASSWORD ?? 'local-test-password-1';
let token = '';
const uid = () => 't' + crypto.randomUUID().replace(/-/g, '').slice(0, 20);

async function api(method, path, body, auth = true) {
  const res = await fetch(BASE + path, {
    method,
    headers: { ...(body ? { 'content-type': 'application/json' } : {}), ...(auth && token ? { authorization: 'Bearer ' + token } : {}) },
    body: body ? JSON.stringify(body) : undefined,
  });
  const text = await res.text();
  let json; try { json = JSON.parse(text); } catch { json = null; }
  return { status: res.status, json, text, res };
}
// A date inside the current week keeps these tests independent of the calendar.
const today = new Intl.DateTimeFormat('en-CA', { timeZone: 'Asia/Kuala_Lumpur' }).format(new Date());

test('health is public', async () => {
  const r = await api('GET', '/health', null, false);
  assert.equal(r.status, 200);
  assert.equal(r.json.ok, true);
});

test('protected routes return 401 without a token', async () => {
  for (const [m, p] of [['GET', '/transactions'], ['GET', '/sync'], ['GET', '/photos/usage'], ['GET', '/categories'], ['GET', '/bills'], ['GET', '/settings'], ['GET', '/export.csv'], ['PUT', '/transactions/abcdef1']]) {
    const r = await api(m, p, m === 'PUT' ? {} : null, false);
    assert.equal(r.status, 401, `${m} ${p}`);
  }
  const bad = await fetch(BASE + '/transactions', { headers: { authorization: 'Bearer not.a.token' } });
  assert.equal(bad.status, 401);
});

test('wrong password is rejected, right password returns a token', async () => {
  const wrong = await api('POST', '/auth/login', { password: 'nope-nope-nope' }, false);
  assert.equal(wrong.status, 401);
  const ok = await api('POST', '/auth/login', { password: PASSWORD }, false);
  assert.equal(ok.status, 200);
  assert.ok(ok.json.token);
  token = ok.json.token;
});

let spendCat, incomeCat;
test('categories and settings', async () => {
  const c = await api('GET', '/categories');
  assert.equal(c.status, 200);
  spendCat = c.json.categories.find((x) => x.kind === 'spend').id;
  incomeCat = c.json.categories.find((x) => x.kind === 'income').id;
  assert.equal(c.json.categories.filter((x) => x.kind === 'spend').length, 7);
  const s = await api('GET', '/settings');
  assert.equal(s.json.settings.weekly_cap_cents, '25000');
  assert.equal((await api('PUT', '/settings/timezone', { value: 'UTC' })).status, 403);
  assert.equal((await api('PUT', '/settings/weekly_cap_cents', { value: 'abc' })).status, 400);
  assert.equal((await api('PUT', '/settings/weekly_cap_cents', { value: 25000 })).status, 200);
});

test('transaction create, idempotent retry, validation', async () => {
  const id = uid();
  const body = { spent_at: today, merchant: 'Smoke Kopitiam', amount_cents: 980, category_id: spendCat, payment_type: 'cash', source: 'manual' };
  const a = await api('PUT', '/transactions/' + id, body);
  assert.equal(a.status, 200);
  assert.equal(a.json.applied, true);
  const b = await api('PUT', '/transactions/' + id, body);
  assert.equal(b.status, 200);
  const list = await api('GET', '/transactions?from=' + today + '&to=' + today);
  assert.equal(list.json.transactions.filter((t) => t.id === id).length, 1);
  assert.equal((await api('PUT', '/transactions/' + uid(), { ...body, amount_cents: 9.5 })).status, 400);
  assert.equal((await api('PUT', '/transactions/' + uid(), { ...body, spent_at: '2026-02-30' })).status, 400);
  assert.equal((await api('PUT', '/transactions/' + uid(), { ...body, category_id: 99999 })).status, 400);
  assert.equal((await api('PUT', '/transactions/' + uid(), { ...body, category_id: incomeCat })).status, 400);
  await api('DELETE', '/transactions/' + id);
});

test('last write wins, stale write ignored, soft delete', async () => {
  const id = uid();
  const base = { spent_at: today, merchant: 'LWW Shop', amount_cents: 1000, category_id: spendCat, payment_type: 'debit', source: 'manual' };
  await api('PUT', '/transactions/' + id, { ...base, updated_at: '2026-11-04T10:00:00.000Z' });
  const stale = await api('PUT', '/transactions/' + id, { ...base, amount_cents: 5, updated_at: '2026-11-04T09:00:00.000Z' });
  assert.equal(stale.json.applied, false);
  assert.equal((await api('GET', '/transactions/' + id)).json.transaction.amount_cents, 1000);
  const fresh = await api('PUT', '/transactions/' + id, { ...base, amount_cents: 1200, updated_at: '2026-11-04T11:00:00.000Z' });
  assert.equal(fresh.json.applied, true);
  assert.equal((await api('GET', '/transactions/' + id)).json.transaction.amount_cents, 1200);
  assert.equal((await api('DELETE', '/transactions/' + id)).status, 200);
  assert.equal((await api('DELETE', '/transactions/' + id)).status, 200);
  assert.equal((await api('GET', '/transactions?from=' + today + '&to=' + today)).json.transactions.some((t) => t.id === id), false);
  assert.equal((await api('GET', '/transactions?include_deleted=1&from=' + today + '&to=' + today)).json.transactions.some((t) => t.id === id), true);
  assert.equal((await api('DELETE', '/transactions/' + uid())).status, 404);
});

test('item split stores items and your share', async () => {
  const id = uid();
  const r = await api('PUT', '/transactions/' + id, {
    spent_at: today, merchant: 'Split Mart', amount_cents: 1500, receipt_total_cents: 4000, category_id: spendCat,
    payment_type: 'ewallet', source: 'scan',
    items: [{ id: uid(), name: 'Mine', price_cents: 1500, included: true }, { id: uid(), name: 'Friend', price_cents: 2500, included: false }],
  });
  assert.equal(r.status, 200);
  const t = (await api('GET', '/transactions/' + id)).json.transaction;
  assert.equal(t.items.length, 2);
  assert.equal(t.receipt_total_cents, 4000);
  await api('DELETE', '/transactions/' + id);
});

test('an entry and its items are saved together, and an older copy touches neither', async () => {
  const id = uid();
  const base = { spent_at: today, merchant: 'Together', amount_cents: 500, category_id: spendCat, payment_type: 'cash', source: 'scan' };
  const many = Array.from({ length: 100 }, (_, i) => ({ id: uid(), name: `Item "${i}" 面`, price_cents: 5, included: i % 2 === 0 }));
  assert.equal((await api('PUT', '/transactions/' + id, { ...base, updated_at: '2026-12-01T10:00:00.000Z', items: many })).status, 200);
  let t = (await api('GET', '/transactions/' + id)).json.transaction;
  assert.equal(t.items.length, 100);
  assert.ok(t.items.some((i) => i.name === 'Item "3" 面' && i.included === false));

  const stale = await api('PUT', '/transactions/' + id, { ...base, amount_cents: 1, updated_at: '2026-12-01T09:00:00.000Z', items: [] });
  assert.equal(stale.json.applied, false);
  t = (await api('GET', '/transactions/' + id)).json.transaction;
  assert.equal(t.items.length, 100);

  // an item id that already belongs to another entry fails the whole write: the entry keeps its old amount too
  const other = uid();
  assert.equal((await api('PUT', '/transactions/' + other, { ...base, items: [{ id: uid(), name: 'Mine', price_cents: 500, included: true }] })).status, 200);
  const clash = await api('PUT', '/transactions/' + other, { ...base, amount_cents: 999, items: [{ id: many[0].id, name: 'Clash', price_cents: 1, included: true }] });
  assert.equal(clash.status, 500);
  const after = (await api('GET', '/transactions/' + other)).json.transaction;
  assert.equal(after.amount_cents, 500);
  assert.equal(after.items[0].name, 'Mine');
  await api('DELETE', '/transactions/' + id);
  await api('DELETE', '/transactions/' + other);
});

test('income and SPayLater never count toward the cap, whatever the phone says', async () => {
  const mk = (extra) => ({ spent_at: today, merchant: 'Cap Test', amount_cents: 1000, category_id: spendCat, payment_type: 'cash', source: 'manual', ...extra });
  const ids = [uid(), uid(), uid()];
  await api('PUT', '/transactions/' + ids[0], mk({}));
  await api('PUT', '/transactions/' + ids[1], mk({ payment_type: 'spaylater', counts_toward_cap: 1 }));
  await api('PUT', '/transactions/' + ids[2], mk({ direction: 'income', category_id: incomeCat, amount_cents: 50000, counts_toward_cap: 1 }));
  const counts = [];
  for (const i of ids) counts.push((await api('GET', '/transactions/' + i)).json.transaction.counts_toward_cap);
  assert.deepEqual(counts, [true, false, false]);
  for (const i of ids) await api('DELETE', '/transactions/' + i);
});

test('one sync answer says the same as the single routes', async () => {
  const id = uid();
  await api('PUT', '/transactions/' + id, { spent_at: today, merchant: 'Sync all', amount_cents: 700, category_id: spendCat, payment_type: 'cash', source: 'scan', items: [{ id: uid(), name: 'Bun', price_cents: 700, included: true }] });
  const at = new Date().toISOString();
  assert.equal((await api('PUT', '/ledger', { doc: JSON.stringify({ v: 1, friends: [], debts: [], payments: [] }), updated_at: at })).status, 200);
  const all = (await api('GET', '/sync')).json;
  assert.deepEqual(all.categories, (await api('GET', '/categories')).json.categories);
  assert.deepEqual(all.payment_methods, (await api('GET', '/payment-methods')).json.payment_methods);
  assert.deepEqual(all.settings, (await api('GET', '/settings')).json.settings);
  assert.deepEqual(all.bills, (await api('GET', '/bills')).json.bills);
  assert.deepEqual(all.recurring, (await api('GET', '/recurring')).json.recurring);
  assert.deepEqual(all.transactions, (await api('GET', '/transactions?include_deleted=1&limit=5000')).json.transactions);
  assert.equal(all.ledger.updated_at, at);
  assert.ok(all.ledger.doc);

  const known = (await api('GET', '/sync?ledger_at=' + encodeURIComponent(at) + '&updated_since=' + encodeURIComponent(new Date(Date.now() + 60000).toISOString()))).json;
  assert.deepEqual(known.ledger, { doc: null, updated_at: at, same: true });
  assert.deepEqual(known.transactions, []);
  assert.equal((await api('GET', '/sync?updated_since=yesterday')).status, 400);
  await api('DELETE', '/transactions/' + id);
});

test('friends ledger from two devices: a copy made from an older one is turned away, not stored over the newer', async () => {
  const doc = (n) => JSON.stringify({ v: 1, friends: [{ id: n, name: n }], debts: [], payments: [], splits: {} });
  const at = (await api('GET', '/ledger')).json?.updated_at ?? null;
  const start = Math.max(Date.now(), at ? Date.parse(at) : 0); // later than what an earlier run left behind
  const t = (n) => new Date(start + n * 1000).toISOString();
  const put = (n, updated_at, on_top_of) => api('PUT', '/ledger', { doc: doc(n), updated_at, ...(on_top_of === undefined ? {} : { on_top_of }) });
  assert.equal((await put('one', t(1), at)).json.stored, true);
  const late = await put('two', t(2), at);
  assert.equal(late.json.stored, false);
  assert.equal(late.json.updated_at, t(1));
  assert.equal(JSON.parse(late.json.doc).friends[0].id, 'one');
  assert.equal((await put('two', t(2), late.json.updated_at)).json.stored, true);
  assert.equal((await put('three', t(3))).json.stored, true, 'app versions before 2.7.0 do not say');
});

test('bills', async () => {
  await api('PUT', '/bills/test-bill-1', { name: 'Internet', kind: 'utilities', due_date: today, amount_cents: 12900, paid_at: null });
  const bills = (await api('GET', '/bills')).json.bills;
  assert.equal(bills.find((b) => b.id === 'test-bill-1').amount_cents, 12900);
  const b0 = bills[0];
  const paid = await api('PUT', '/bills/' + b0.id, { name: b0.name, kind: b0.kind, due_date: b0.due_date, amount_cents: b0.amount_cents, paid_at: today });
  assert.equal(paid.status, 200);
  assert.equal(paid.json.bill.paid_at, today);
  await api('PUT', '/bills/' + b0.id, { name: b0.name, kind: b0.kind, due_date: b0.due_date, amount_cents: b0.amount_cents, paid_at: null });
});

test('csv export is formula-safe', async () => {
  const id = uid();
  await api('PUT', '/transactions/' + id, { spent_at: today, merchant: '=HYPERLINK("x")', amount_cents: 100, category_id: spendCat, payment_type: 'cash', source: 'manual' });
  const r = await api('GET', '/export.csv');
  assert.equal(r.status, 200);
  assert.match(r.res.headers.get('content-type'), /text\/csv/);
  assert.ok(r.text.includes("'=HYPERLINK"));
  assert.ok(!/,=HYPERLINK/.test(r.text));
  await api('DELETE', '/transactions/' + id);
});

test('custom categories: add, rename, keep out of the cap, delete moves entries to Other', async () => {
  const name = 'Zz ' + uid().slice(1, 9);
  const made = await api('POST', '/categories', { name, kind: 'spend', cap_default: false });
  assert.equal(made.status, 201);
  const cat = made.json.category;
  assert.equal(cat.name, name);
  assert.equal(cat.cap_default, 0);

  assert.equal((await api('POST', '/categories', { name: name.toUpperCase(), kind: 'spend' })).status, 400); // same name, different case
  assert.equal((await api('POST', '/categories', { name: '', kind: 'spend' })).status, 400);
  assert.equal((await api('POST', '/categories', { name: 'Nope', kind: 'saving' })).status, 400);

  const renamed = await api('PUT', '/categories/' + cat.id, { name: name + ' 2', cap_default: true, sort_order: 55 });
  assert.equal(renamed.status, 200);
  assert.equal(renamed.json.category.name, name + ' 2');
  assert.equal(renamed.json.category.cap_default, 1);
  assert.equal(renamed.json.category.sort_order, 55);

  const list = (await api('GET', '/categories')).json.categories;
  assert.ok(list.some((c) => c.id === cat.id && c.cap_default === 1));
  assert.equal(list.find((c) => c.name === 'Bills').cap_default, 0);
  const other = list.find((c) => c.name === 'Other');

  // the fallbacks are fixed
  assert.equal((await api('PUT', '/categories/' + other.id, { name: 'Misc' })).status, 400);
  assert.equal((await api('DELETE', '/categories/' + other.id)).status, 400);
  assert.equal((await api('PUT', '/categories/' + other.id, { cap_default: true })).status, 200);

  const id = uid();
  await api('PUT', '/transactions/' + id, { spent_at: today, merchant: 'Cat test', amount_cents: 100, category_id: cat.id, payment_type: 'cash', source: 'manual' });
  const gone = await api('DELETE', '/categories/' + cat.id);
  assert.equal(gone.status, 200);
  assert.equal(gone.json.moved_to, other.id);
  assert.equal(gone.json.moved_entries, 1);
  assert.equal((await api('GET', '/transactions/' + id)).json.transaction.category_id, other.id);
  assert.equal((await api('DELETE', '/categories/' + cat.id)).status, 404);
  await api('DELETE', '/transactions/' + id);
});

test('app state: stores a kv document, newest write wins, rejects bad shapes', async () => {
  const doc = (kv) => JSON.stringify({ v: 1, kv });
  const t1 = new Date().toISOString();
  const put = await api('PUT', '/state', { doc: doc({ 'goal.name': 'Trip', 'rule.mixue': '1' }), updated_at: t1 });
  assert.equal(put.status, 200);
  assert.equal(put.json.stored, true);

  const got = await api('GET', '/state');
  assert.equal(got.status, 200);
  assert.deepEqual(JSON.parse(got.json.doc).kv, { 'goal.name': 'Trip', 'rule.mixue': '1' });
  assert.equal(got.json.updated_at, t1);

  // an older write does not replace a newer copy: the server hands its copy back
  const stale = await api('PUT', '/state', { doc: doc({ 'goal.name': 'Old' }), updated_at: '2020-01-01T00:00:00.000Z' });
  assert.equal(stale.json.stored, false);
  assert.equal(JSON.parse(stale.json.doc).kv['goal.name'], 'Trip');

  assert.equal((await api('PUT', '/state', { doc: 'not json', updated_at: t1 })).status, 400);
  assert.equal((await api('PUT', '/state', { doc: JSON.stringify({ v: 1 }), updated_at: t1 })).status, 400);
  assert.equal((await api('PUT', '/state', { doc: doc({ a: 5 }), updated_at: t1 })).status, 400);
  assert.equal((await api('PUT', '/state', { doc: doc({ a: '1' }) })).status, 400);
  assert.equal((await api('GET', '/state', null, false)).status, 401);
});

test('payment methods: add, rename, retype, delete; entries keep their method name', async () => {
  const list0 = (await api('GET', '/payment-methods')).json.payment_methods;
  assert.ok(list0.some((m) => m.name === 'E-wallet' && m.type === 'ewallet'));

  const name = 'Card ' + uid().slice(1, 9);
  const made = await api('POST', '/payment-methods', { name, type: 'credit_card' });
  assert.equal(made.status, 201);
  const m = made.json.payment_method;
  assert.equal(m.type, 'credit_card');

  assert.equal((await api('POST', '/payment-methods', { name: name.toUpperCase(), type: 'debit' })).status, 400); // same name
  assert.equal((await api('POST', '/payment-methods', { name: 'Nope', type: 'bitcoin' })).status, 400);

  const changed = await api('PUT', '/payment-methods/' + m.id, { name: name + ' 2', type: 'debit' });
  assert.equal(changed.status, 200);
  assert.equal(changed.json.payment_method.name, name + ' 2');
  assert.equal(changed.json.payment_method.type, 'debit');

  // an entry remembers the method by name; one without a method still works
  const id = uid();
  const put = await api('PUT', '/transactions/' + id, { spent_at: today, merchant: 'Method test', amount_cents: 100, category_id: spendCat, payment_type: 'debit', payment_method: name + ' 2', source: 'manual', note: 'Dinner with friends' });
  assert.equal(put.status, 200);
  const got = (await api('GET', '/transactions/' + id)).json.transaction;
  assert.equal(got.payment_method, name + ' 2');
  assert.equal(got.note, 'Dinner with friends');
  const id2 = uid();
  await api('PUT', '/transactions/' + id2, { spent_at: today, merchant: 'No method', amount_cents: 100, category_id: spendCat, payment_type: 'cash', source: 'manual' });
  assert.equal((await api('GET', '/transactions/' + id2)).json.transaction.payment_method, null);

  assert.equal((await api('DELETE', '/payment-methods/' + m.id)).status, 200);
  assert.equal((await api('GET', '/transactions/' + id)).json.transaction.payment_method, name + ' 2'); // entry keeps it
  assert.equal((await api('DELETE', '/payment-methods/' + m.id)).status, 404);
  await api('DELETE', '/transactions/' + id);
  await api('DELETE', '/transactions/' + id2);
});

test('accounts: bank, last 4 digits and colour are kept, and a whole card number is refused', async () => {
  const name = 'Acc ' + uid().slice(1, 9);
  const made = await api('POST', '/payment-methods', { name, type: 'credit_card', bank: 'RHB', last4: '1234', color: 'red' });
  assert.equal(made.status, 201);
  const m = made.json.payment_method;
  assert.deepEqual([m.bank, m.last4, m.color, m.wallet_name], ['RHB', '1234', 'red', null]);
  assert.equal((await api('PUT', '/payment-methods/' + m.id, { last4: '4111111111111111' })).status, 400);
  assert.equal((await api('PUT', '/payment-methods/' + m.id, { last4: 'abcd' })).status, 400);
  assert.equal((await api('PUT', '/payment-methods/' + m.id, { color: 'url(x)' })).status, 400);
  const moved = (await api('PUT', '/payment-methods/' + m.id, { sort_order: 3 })).json;
  assert.deepEqual([moved.payment_method.last4, moved.payment_method.color, moved.renamed_at], ['1234', 'red', null]); // left out: kept
  const cleared = (await api('PUT', '/payment-methods/' + m.id, { last4: '', bank: null })).json.payment_method;
  assert.deepEqual([cleared.bank, cleared.last4], [null, null]);
  const inSync = (await api('GET', '/sync')).json.payment_methods.find((x) => x.id === m.id);
  assert.equal(inSync.color, 'red');
  await api('DELETE', '/payment-methods/' + m.id);
});

test('renaming an account carries its entries and repeating items along, and nothing else', async () => {
  const card = 'Test Visa ' + uid().slice(1, 6) + ' ••4242';
  const m = (await api('POST', '/payment-methods', { name: card, type: 'credit_card' })).json.payment_method;
  const mine = uid(), other = uid(), rec = uid();
  const entry = (extra) => ({ spent_at: today, merchant: 'Rename test', amount_cents: 700, category_id: spendCat, payment_type: 'credit_card', source: 'manual', ...extra });
  await api('PUT', '/transactions/' + mine, entry({ payment_method: card.toUpperCase() }));
  await api('PUT', '/transactions/' + other, entry({ payment_method: 'Another card' }));
  await api('PUT', '/recurring/' + rec, { title: 'Phone plan', direction: 'spend', amount_cents: 4000, category_id: spendCat, payment_type: 'credit_card', payment_method: card, day_of_month: 3 });
  const to = 'Shell card ' + uid().slice(1, 6);
  const res = (await api('PUT', '/payment-methods/' + m.id, { name: to })).json;
  assert.equal(res.payment_method.wallet_name, card); // so Google Wallet payments still find it
  assert.ok(res.renamed_at);
  const got = (await api('GET', '/transactions/' + mine)).json.transaction;
  assert.equal(got.payment_method, to);
  assert.equal(got.updated_at, res.renamed_at); // phones pick the change up on their next sync
  assert.equal((await api('GET', '/transactions/' + other)).json.transaction.payment_method, 'Another card');
  assert.equal((await api('GET', '/recurring')).json.recurring.find((r) => r.id === rec).payment_method, to);
  for (const id of [mine, other]) await api('DELETE', '/transactions/' + id);
  await api('DELETE', '/recurring/' + rec);
  await api('DELETE', '/payment-methods/' + m.id);
});

test('renaming a built-in account also covers older entries that only have a type', async () => {
  const cash = (await api('GET', '/payment-methods')).json.payment_methods.find((m) => m.name === 'Cash');
  const old = uid(), pay = uid();
  await api('PUT', '/transactions/' + old, { spent_at: today, merchant: 'Old cash', amount_cents: 100, category_id: spendCat, payment_type: 'cash', source: 'manual' });
  await api('PUT', '/transactions/' + pay, { spent_at: today, merchant: 'Old debit', amount_cents: 100, category_id: spendCat, payment_type: 'debit', source: 'manual' });
  await api('PUT', '/payment-methods/' + cash.id, { name: 'Wallet cash' });
  assert.equal((await api('GET', '/transactions/' + old)).json.transaction.payment_method, 'Wallet cash');
  assert.equal((await api('GET', '/transactions/' + pay)).json.transaction.payment_method, null);
  await api('PUT', '/payment-methods/' + cash.id, { name: 'Cash' });
  for (const id of [old, pay]) await api('DELETE', '/transactions/' + id);
});

test('location on an entry, and the receipt photo: upload, fetch, replace, delete, limits', async () => {
  const id = uid();
  const put = await api('PUT', '/transactions/' + id, { spent_at: today, merchant: 'Located', amount_cents: 500, category_id: spendCat, payment_type: 'cash', source: 'scan', lat: 2.9935, lng: 101.7876, place: 'Jalan Reko, Kajang' });
  assert.equal(put.status, 200);
  const got = (await api('GET', '/transactions/' + id)).json.transaction;
  assert.equal(got.lat, 2.9935);
  assert.equal(got.lng, 101.7876);
  assert.equal(got.place, 'Jalan Reko, Kajang');
  assert.equal((await api('PUT', '/transactions/' + uid(), { spent_at: today, merchant: 'Bad', amount_cents: 1, category_id: spendCat, payment_type: 'cash', source: 'manual', lat: 123 })).status, 400);

  const photo = (size) => { const b = new Uint8Array(size).fill(7); b[0] = 0xff; b[1] = 0xd8; return b; };
  const send = (body, type = 'image/jpeg', entry = id) =>
    fetch(BASE + '/transactions/' + entry + '/receipt', { method: 'PUT', headers: { authorization: 'Bearer ' + token, 'content-type': type }, body });

  assert.equal((await fetch(BASE + '/transactions/' + id + '/receipt', { headers: { authorization: 'Bearer ' + token } })).status, 404); // none yet
  assert.equal((await send(photo(5000))).status, 200);
  const back = await fetch(BASE + '/transactions/' + id + '/receipt', { headers: { authorization: 'Bearer ' + token } });
  assert.equal(back.status, 200);
  assert.equal(back.headers.get('content-type'), 'image/jpeg');
  const bytes = new Uint8Array(await back.arrayBuffer());
  assert.equal(bytes.length, 5000);
  assert.equal(bytes[0], 0xff);
  assert.equal((await send(photo(6000))).status, 200); // replacing works
  assert.equal(new Uint8Array(await (await fetch(BASE + '/transactions/' + id + '/receipt', { headers: { authorization: 'Bearer ' + token } })).arrayBuffer()).length, 6000);

  assert.equal((await send(photo(1_000_001))).status, 400); // too big
  assert.equal((await send(new Uint8Array(500).fill(1))).status, 400); // not a JPEG
  assert.equal((await send(photo(5000), 'image/png')).status, 400);
  assert.equal((await send(photo(5000), 'image/jpeg', uid())).status, 404); // no such entry
  assert.equal((await fetch(BASE + '/transactions/' + id + '/receipt')).status, 401); // needs a token

  assert.equal((await api('DELETE', '/transactions/' + id + '/receipt')).status, 200);
  assert.equal((await fetch(BASE + '/transactions/' + id + '/receipt', { headers: { authorization: 'Bearer ' + token } })).status, 404);
  await api('DELETE', '/transactions/' + id);
});

test('photos live in their own database: old ones are moved over whole, and space used is reported', async () => {
  const id = uid();
  await api('PUT', '/transactions/' + id, { spent_at: today, merchant: 'Photo home', amount_cents: 500, category_id: spendCat, payment_type: 'cash', source: 'scan' });
  const b = new Uint8Array(4321).fill(9);
  b[0] = 0xff;
  b[1] = 0xd8;
  const before = (await api('GET', '/photos/usage')).json;
  assert.equal(before.limit_bytes, 500_000_000);
  const put = await fetch(BASE + '/transactions/' + id + '/receipt', { method: 'PUT', headers: { authorization: 'Bearer ' + token, 'content-type': 'image/jpeg' }, body: b });
  assert.equal(put.status, 200);
  const after = (await api('GET', '/photos/usage')).json;
  assert.equal(after.count - before.count, 1);
  assert.equal(after.bytes - before.bytes, 4321);
  assert.ok((await api('GET', '/photos/ids')).json.ids.includes(id));
  assert.equal((await fetch(BASE + '/photos/ids')).status, 401, 'only when signed in');

  // the hourly job (wrangler dev --test-scheduled); LEGACY is an entry whose photo smoke.ps1 put in the old place
  if (process.env.LEGACY) {
    const old = process.env.LEGACY;
    const get = () => fetch(BASE + '/transactions/' + old + '/receipt', { headers: { authorization: 'Bearer ' + token } });
    assert.equal((await get()).status, 200, 'readable before it is moved');
    assert.ok((await api('GET', '/photos/ids')).json.ids.includes(old), 'listed before it is moved');
    assert.equal((await fetch(BASE + '/__scheduled?cron=*')).status, 200);
    const r = await get();
    assert.equal(r.status, 200, 'and after');
    assert.equal(new Uint8Array(await r.arrayBuffer()).length, 300);
    assert.equal((await fetch(BASE + '/transactions/' + process.env.LEGACY_GONE + '/receipt', { headers: { authorization: 'Bearer ' + token } })).status, 404, 'entry deleted long ago');
  }
  await api('DELETE', '/transactions/' + id + '/receipt');
  await api('DELETE', '/transactions/' + id);
});

test('a sign-in in regular use is renewed, an expired one is refused', { skip: !process.env.TEST_JWT_SECRET }, async () => {
  const { createHmac } = await import('node:crypto');
  const make = (exp) => {
    const enc = (o) => Buffer.from(JSON.stringify(o)).toString('base64url');
    const data = enc({ alg: 'HS256', typ: 'JWT' }) + '.' + enc({ sub: 'owner', iat: 0, exp });
    return data + '.' + createHmac('sha256', process.env.TEST_JWT_SECRET).update(data).digest('base64url');
  };
  const now = Math.floor(Date.now() / 1000);
  const ask = (t) => fetch(BASE + '/settings', { headers: { authorization: 'Bearer ' + t } });
  assert.equal((await ask(token)).headers.get('x-new-token'), null, 'a fresh one is left alone');
  const old = await ask(make(now + 20 * 86400));
  assert.equal(old.status, 200);
  const fresh = old.headers.get('x-new-token');
  assert.ok(fresh);
  assert.equal((await ask(fresh)).status, 200);
  const dead = await ask(make(now - 10));
  assert.equal(dead.status, 401);
  assert.equal(dead.headers.get('x-new-token'), null);
});

test('app updates are for signed-in phones only, and say when they are not set up', async () => {
  const anon = await fetch(BASE + '/update/latest');
  assert.equal(anon.status, 401);
  const apk = await fetch(BASE + '/update/apk');
  assert.equal(apk.status, 401);
  const r = await api('GET', '/update/latest');
  assert.ok([503, 502, 404].includes(r.status), `got ${r.status}`); // no GITHUB_TOKEN in local dev
});