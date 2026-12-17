import { Hono } from 'hono';
import { HttpError, type AppEnv, type Env } from '../types';

/**
 * App updates, only for a signed-in phone. Builds live in a private GitHub repo (RELEASES_REPO); this route reads
 * them with a read-only token (GITHUB_TOKEN secret) and hands them on, so nobody without your password can download
 * the app.
 *   GET /update/latest  the newest release's version.json, with its apk link pointing back here
 *   GET /update/apk     the newest release's cukup.apk, streamed
 */
export const update = new Hono<AppEnv>();

type Asset = { name: string; url: string };
type Release = { assets?: Asset[] };

const gh = (env: Env, accept = 'application/vnd.github+json') => ({
  Authorization: `Bearer ${env.GITHUB_TOKEN}`,
  Accept: accept,
  'User-Agent': 'cukup-worker',
  'X-GitHub-Api-Version': '2022-11-28',
});

async function latest(env: Env): Promise<Release> {
  if (!env.GITHUB_TOKEN || !env.RELEASES_REPO) throw new HttpError(503, 'updates_off', 'Updates are not set up on this server.');
  const r = await fetch(`https://api.github.com/repos/${env.RELEASES_REPO}/releases/latest`, { headers: gh(env) });
  if (r.status === 404) throw new HttpError(404, 'no_release', 'No release yet.');
  if (!r.ok) throw new HttpError(502, 'github', 'Could not reach the release list.');
  return (await r.json()) as Release;
}

/** Downloads one file of the release. GitHub answers with a redirect to signed storage, fetched without the token. */
async function asset(env: Env, rel: Release, name: string): Promise<Response> {
  const a = rel.assets?.find((x) => x.name === name);
  if (!a) throw new HttpError(404, 'no_asset', `The release has no ${name}.`);
  const first = await fetch(a.url, { headers: gh(env, 'application/octet-stream'), redirect: 'manual' });
  const to = first.status >= 300 && first.status < 400 ? first.headers.get('location') : null;
  const r = to ? await fetch(to) : first;
  if (!r.ok || !r.body) throw new HttpError(502, 'github', `Could not download ${name}.`);
  return r;
}

update.get('/latest', async (c) => {
  const rel = await latest(c.env);
  const text = (await (await asset(c.env, rel, 'version.json')).text()).replace(/^\uFEFF/, '');
  let info: Record<string, unknown>;
  try {
    info = JSON.parse(text) as Record<string, unknown>;
  } catch {
    throw new HttpError(502, 'bad_feed', 'The release has an unreadable version.json.');
  }
  info.apk = new URL('/update/apk', c.req.url).toString(); // download through this server, with the same sign-in
  c.header('Cache-Control', 'private, no-store');
  return c.json(info);
});

update.get('/apk', async (c) => {
  const r = await asset(c.env, await latest(c.env), 'cukup.apk');
  const headers = new Headers({ 'Content-Type': 'application/vnd.android.package-archive', 'Cache-Control': 'private, no-store' });
  const size = r.headers.get('content-length');
  if (size) headers.set('Content-Length', size);
  return new Response(r.body, { headers });
});
