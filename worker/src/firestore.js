// Firestore access over the REST API, with an OAuth2 access token minted
// from a service-account JWT. Pure fetch + WebCrypto; no firebase-admin.
// The service-account JSON comes from the FIREBASE_SERVICE_ACCOUNT Worker
// secret (set via `wrangler secret put`, never committed).

const PROJECT_ID = 'kya-bro-booking';
const BASE =
  `https://firestore.googleapis.com/v1/projects/${PROJECT_ID}/databases/(default)/documents`;
const TOKEN_URL = 'https://oauth2.googleapis.com/token';
const SCOPE = 'https://www.googleapis.com/auth/datastore';

let cachedToken = null; // {accessToken, expMs}

function b64urlEncode(bytes) {
  let bin = '';
  const arr = bytes instanceof Uint8Array ? bytes : new Uint8Array(bytes);
  for (let i = 0; i < arr.length; i++) bin += String.fromCharCode(arr[i]);
  return btoa(bin).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

function b64urlEncodeJson(obj) {
  return b64urlEncode(new TextEncoder().encode(JSON.stringify(obj)));
}

function pemToBytes(pem) {
  const b64 = pem
    .replace(/-----BEGIN PRIVATE KEY-----/, '')
    .replace(/-----END PRIVATE KEY-----/, '')
    .replace(/\s+/g, '');
  const bin = atob(b64);
  return Uint8Array.from(bin, (c) => c.charCodeAt(0));
}

async function mintAccessToken(env) {
  if (cachedToken && Date.now() < cachedToken.expMs - 60 * 1000) {
    return cachedToken.accessToken;
  }
  const sa = JSON.parse(env.FIREBASE_SERVICE_ACCOUNT);
  const now = Math.floor(Date.now() / 1000);
  const header = {alg: 'RS256', typ: 'JWT', kid: sa.private_key_id};
  const claims = {
    iss: sa.client_email,
    scope: SCOPE,
    aud: TOKEN_URL,
    iat: now,
    exp: now + 3600,
  };
  const key = await crypto.subtle.importKey(
    'pkcs8',
    pemToBytes(sa.private_key),
    {name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256'},
    false,
    ['sign'],
  );
  const unsigned = `${b64urlEncodeJson(header)}.${b64urlEncodeJson(claims)}`;
  const sig = await crypto.subtle.sign(
    {name: 'RSASSA-PKCS1-v1_5'},
    key,
    new TextEncoder().encode(unsigned),
  );
  const res = await fetch(TOKEN_URL, {
    method: 'POST',
    headers: {'Content-Type': 'application/x-www-form-urlencoded'},
    body: new URLSearchParams({
      grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer',
      assertion: `${unsigned}.${b64urlEncode(sig)}`,
    }),
  });
  const j = await res.json().catch(() => ({}));
  if (!res.ok || !j.access_token) {
    throw new Error('Service-account token exchange failed');
  }
  cachedToken = {
    accessToken: j.access_token,
    expMs: Date.now() + (Number(j.expires_in) || 3600) * 1000,
  };
  return cachedToken.accessToken;
}

// ---- Firestore value encoding (plain JS <-> REST field values) ----
// Timestamps round-trip as ISO strings, matching what the old code stored
// (updatedAt / expiresAt were ISO strings, never Timestamp objects).

function encodeValue(v) {
  if (v === null || v === undefined) return {nullValue: null};
  if (typeof v === 'string') return {stringValue: v};
  if (typeof v === 'boolean') return {booleanValue: v};
  if (typeof v === 'number') {
    return Number.isInteger(v)
      ? {integerValue: String(v)}
      : {doubleValue: v};
  }
  if (v instanceof Date) return {timestampValue: v.toISOString()};
  if (Array.isArray(v)) {
    return {arrayValue: {values: v.map(encodeValue)}};
  }
  return {
    mapValue: {
      fields: Object.fromEntries(
        Object.entries(v).map(([k, val]) => [k, encodeValue(val)]),
      ),
    },
  };
}

function decodeValue(v) {
  if (!v || typeof v !== 'object') return null;
  if ('stringValue' in v) return v.stringValue;
  if ('integerValue' in v) return Number(v.integerValue);
  if ('doubleValue' in v) return v.doubleValue;
  if ('booleanValue' in v) return v.booleanValue;
  if ('nullValue' in v) return null;
  if ('timestampValue' in v) return new Date(v.timestampValue).toISOString();
  if ('mapValue' in v) {
    return Object.fromEntries(
      Object.entries(v.mapValue.fields || {}).map(([k, val]) => [
        k,
        decodeValue(val),
      ]),
    );
  }
  if ('arrayValue' in v) return (v.arrayValue.values || []).map(decodeValue);
  return null;
}

function decodeDoc(j) {
  if (!j || !j.fields) return {};
  return Object.fromEntries(
    Object.entries(j.fields).map(([k, v]) => [k, decodeValue(v)]),
  );
}

function encodeFields(obj) {
  return Object.fromEntries(
    Object.entries(obj).map(([k, v]) => [k, encodeValue(v)]),
  );
}

// ---- Client: getDoc returns the decoded object, or null when missing.
// patchDoc merges the given fields; setDoc replaces the whole document
// (PATCH with no update mask, per the Firestore REST docs).
export function createDb(env) {
  async function authed(path, opts = {}) {
    const token = await mintAccessToken(env);
    const res = await fetch(`${BASE}${path}`, {
      ...opts,
      headers: {
        Authorization: `Bearer ${token}`,
        'Content-Type': 'application/json',
        ...(opts.headers || {}),
      },
    });
    return res;
  }

  return {
    async getDoc(collection, docId) {
      const res = await authed(
        `/${encodeURIComponent(collection)}/${encodeURIComponent(docId)}`,
      );
      if (res.status === 404) return null;
      if (!res.ok) throw new Error(`Firestore read failed: HTTP ${res.status}`);
      return decodeDoc(await res.json());
    },

    async patchDoc(collection, docId, fields) {
      const mask = Object.keys(fields)
        .map((k) => `updateMask.fieldPaths=${encodeURIComponent(k)}`)
        .join('&');
      const res = await authed(
        `/${encodeURIComponent(collection)}/${encodeURIComponent(docId)}?${mask}`,
        {method: 'PATCH', body: JSON.stringify({fields: encodeFields(fields)})},
      );
      if (!res.ok) {
        throw new Error(`Firestore write failed: HTTP ${res.status}`);
      }
    },

    async setDoc(collection, docId, fields) {
      const res = await authed(
        `/${encodeURIComponent(collection)}/${encodeURIComponent(docId)}`,
        {method: 'PATCH', body: JSON.stringify({fields: encodeFields(fields)})},
      );
      if (!res.ok) {
        throw new Error(`Firestore write failed: HTTP ${res.status}`);
      }
    },

    async deleteDoc(collection, docId) {
      const res = await authed(
        `/${encodeURIComponent(collection)}/${encodeURIComponent(docId)}`,
        {method: 'DELETE'},
      );
      if (!res.ok && res.status !== 404) {
        throw new Error(`Firestore delete failed: HTTP ${res.status}`);
      }
    },
  };
}
