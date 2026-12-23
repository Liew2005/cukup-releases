import type { D1Database } from '@cloudflare/workers-types';

export interface Env {
  DB: D1Database;
  PHOTOS?: D1Database; // receipt photos, in a database of their own so they can never fill up the one with your entries
  JWT_SECRET: string;
  APP_PASSWORD_HASH: string;
  TOTP_SECRET?: string; // base32; when set, login also needs the 6-digit code from the authenticator app
  GEMINI_API_KEY?: string;
  GEMINI_MODEL?: string; // optional override, otherwise a fallback list is tried
  GEMINI_BASE_URL?: string; // tests only
  GITHUB_TOKEN?: string; // read-only token for the private repo that holds the app builds
  RELEASES_REPO?: string; // owner/name of that repo
}

export type AppEnv = { Bindings: Env };

export class HttpError extends Error {
  constructor(
    public status: 400 | 401 | 403 | 404 | 429 | 500 | 502 | 503,
    public code: string,
    message?: string,
  ) {
    super(message ?? code);
  }
}
