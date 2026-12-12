// Firebase ID token verification, done firsthand in the Worker.
// RS256 signature against Google's JWKS, aud + iss + exp enforced.
// Pure WebCrypto + fetch; no firebase-admin (it cannot run in Workers).

const PROJECT_ID = 'kya-bro-booking';
const ISSUER = `https://securetoken.google.com/${PROJECT_ID}`;
const JWKS_URL =
  'https://www.googleapis.com/service_accounts/v1/jwk/securetoken@system.gserviceaccount.com';

let jwksCache = null; // {keys, fetchedAtMs}

function b64urlDecodeToString(s) {
  const b64 = s.replace(/-/g, '+').replace(/_/g, '/');
  const bin = atob(b64 + '='.repeat((4 - (b64.length % 4)) % 4));
  return new TextDecoder().decode(
    Uint8Array.from(bin, (c) => c.charCodeAt(0)),
  );
}

function b64urlToBytes(s) {
  const b64 = s.replace(/-/g, '+').replace(/_/g, '/');
  const bin = atob(b64 + '='.repeat((4 - (b64.length % 4)) % 4));
  return Uint8Array.from(bin, (c) => c.charCodeAt(0));
}

async function getJwks() {
  if (jwksCache && Date.now() - jwksCache.fetchedAtMs < 60 * 60 * 1000) {
    return jwksCache.keys;
  }
  const res = await fetch(JWKS_URL);
  if (!res.ok) throw new Error(`JWKS fetch failed: HTTP ${res.status}`);
  const jwks = await res.json();
  jwksCache = {keys: jwks.keys || [], fetchedAtMs: Date.now()};
  return jwksCache.keys;
}

// Returns the decoded payload ({sub: uid, ...}) or throws Error('unauthorized').
export async function verifyIdToken(token) {
  if (!token || typeof token !== 'string') throw new Error('unauthorized');
  const parts = token.split('.');
  if (parts.length !== 3) throw new Error('unauthorized');
  let header;
  let payload;
  try {
    header = JSON.parse(b64urlDecodeToString(parts[0]));
    payload = JSON.parse(b64urlDecodeToString(parts[1]));
  } catch (_) {
    throw new Error('unauthorized');
  }
  if (header.alg !== 'RS256' || !header.kid) throw new Error('unauthorized');
  const keys = await getJwks();
  const jwk = keys.find((k) => k.kid === header.kid);
  if (!jwk) throw new Error('unauthorized');
  const key = await crypto.subtle.importKey(
    'jwk',
    jwk,
    {name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256'},
    false,
    ['verify'],
  );
  const ok = await crypto.subtle.verify(
    {name: 'RSASSA-PKCS1-v1_5'},
    key,
    b64urlToBytes(parts[2]),
    new TextEncoder().encode(`${parts[0]}.${parts[1]}`),
  );
  if (!ok) throw new Error('unauthorized');
  const now = Math.floor(Date.now() / 1000);
  if (
    !payload.sub ||
    payload.aud !== PROJECT_ID ||
    payload.iss !== ISSUER ||
    typeof payload.exp !== 'number' ||
    payload.exp <= now
  ) {
    throw new Error('unauthorized');
  }
  return payload;
}
