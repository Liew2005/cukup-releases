import { Hono } from 'hono';
import { HttpError, type AppEnv } from '../types';
import { bad, readJson, todayKL } from '../util';
import { ORDER_SCHEMA, orderPrompt, RECEIPT_SCHEMA, reconcile, reconcileOrder, systemPrompt } from '../receipt';

export const parse = new Hono<AppEnv>();

// Tried in order. A model that is missing, rate-limited or overloaded falls through to the next.
const DEFAULT_MODELS = ['gemini-3.8-flash', 'gemini-3.6-flash', 'gemini-3.5-flash-lite', 'gemini-3.1-flash-lite'];
const FALLTHROUGH = new Set([404, 429, 500, 503]);
const TOTAL_MS = 12_000; // the app waits 15 seconds, so an answer after this is wasted
const PER_MODEL_MS = 8_000;
const MIN_TRY_MS = 1_500; // not worth starting another model with less time left

type Reply = { candidates?: { content?: { parts?: { text?: string }[] }; finishReason?: string }[] };

/** The JSON object in a model's reply, or null when it was cut off or is not usable. */
function readReply(body: unknown): Record<string, unknown> | null {
  try {
    const first = (body as Reply).candidates?.[0];
    const json = JSON.parse(first?.content?.parts?.map((p) => p.text ?? '').join('') ?? '');
    return typeof json === 'object' && json !== null && !Array.isArray(json) ? (json as Record<string, unknown>) : null;
  } catch {
    return null;
  }
}

async function callGemini(env: AppEnv['Bindings'], model: string, system: string, schema: object, text: string, ms: number): Promise<{ status: number; body: unknown }> {
  const base = env.GEMINI_BASE_URL ?? 'https://generativelanguage.googleapis.com';
  const ctrl = new AbortController();
  const timer = setTimeout(() => ctrl.abort(), ms);
  try {
    const res = await fetch(`${base}/v1beta/models/${encodeURIComponent(model)}:generateContent`, {
      method: 'POST',
      signal: ctrl.signal,
      headers: { 'content-type': 'application/json', 'x-goog-api-key': env.GEMINI_API_KEY ?? '' },
      body: JSON.stringify({
        systemInstruction: { parts: [{ text: system }] },
        contents: [{ role: 'user', parts: [{ text: `<receipt_text>\n${text}\n</receipt_text>` }] }],
        generationConfig: { temperature: 0, maxOutputTokens: 8192, responseMimeType: 'application/json', responseSchema: schema },
      }),
    });
    let body: unknown = null;
    try {
      body = await res.json();
    } catch {
      /* non-JSON error page */
    }
    return { status: res.status, body };
  } finally {
    clearTimeout(timer);
  }
}

parse.post('/', async (c) => {
  if (!c.env.GEMINI_API_KEY) throw new HttpError(503, 'not_configured', 'Receipt parsing is not set up on the server');
  const body = await readJson(c);
  if (typeof body.text !== 'string') throw bad('text must be the OCR text of the receipt');
  const text = body.text.trim();
  if (text.length < 10) throw bad('text is too short to be a receipt');
  if (text.length > 8000) throw bad('text is too long (8000 characters maximum)');

  const cats = await c.env.DB.prepare("SELECT id, name FROM categories WHERE kind = 'spend' ORDER BY sort_order").all<{ id: number; name: string }>();
  const names = cats.results.map((r) => r.name);
  const order = body.kind === 'order'; // a screenshot of an order or payment page instead of a paper receipt
  const system = order ? orderPrompt(names) : systemPrompt(names);

  const models = c.env.GEMINI_MODEL ? [c.env.GEMINI_MODEL] : DEFAULT_MODELS;
  let used = '';
  let raw: Record<string, unknown> | null = null;
  let unusable = false;
  let lastStatus = 0;
  let lastDetail = '';
  const deadline = Date.now() + TOTAL_MS;
  for (const model of models) {
    const left = deadline - Date.now();
    if (left < MIN_TRY_MS) break;
    let r;
    try {
      r = await callGemini(c.env, model, system, order ? ORDER_SCHEMA : RECEIPT_SCHEMA, text, Math.min(left, PER_MODEL_MS));
    } catch {
      lastStatus = 504; // timeout or network error: try the next model
      continue;
    }
    lastStatus = r.status;
    lastDetail = JSON.stringify((r.body as { error?: unknown } | null)?.error ?? '').slice(0, 300);
    if (r.status === 200) {
      raw = readReply(r.body);
      if (raw) {
        used = model;
        break;
      }
      unusable = true; // cut off or not JSON: another model may manage it
      continue;
    }
    if (!FALLTHROUGH.has(r.status)) break; // bad key or bad request: another model will not help
  }
  if (!raw && unusable) throw new HttpError(502, 'parse_failed', 'The receipt reader gave an unusable answer. Enter it by hand or try again.');
  if (!raw) {
    const code = lastStatus === 429 ? 'rate_limited' : 'parse_unavailable';
    console.error('gemini failed, last status', lastStatus, lastDetail);
    throw new HttpError(lastStatus === 429 ? 429 : 502, code, 'Could not read the receipt right now. Enter it by hand or try again.');
  }


  const result = order ? reconcileOrder(raw, todayKL()) : reconcile(raw, todayKL());

  // Category: the model's guess. The phone knows which category you use for each shop, and its choice wins.
  let category_id: number | null = null;
  let category_source: 'ai' | null = null;
  if (result.category_hint) {
    const hit = cats.results.find((r) => r.name.toLowerCase() === result.category_hint!.toLowerCase());
    if (hit) {
      category_id = hit.id;
      category_source = 'ai';
    }
  }

  return c.json({ ...result, category_id, category_source, model: used });
});


