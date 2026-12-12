// Local-only smoke test. No deploy, no real secrets, no network: every
// outbound fetch the Worker makes (Google JWKS, OAuth2 token exchange,
// Firestore REST, Razorpay, Graph API) is answered by the stub below.
// Run: node test/smoke.mjs   (exit 0 = all checks passed)

import assert from 'node:assert/strict';
import {generateKeyPairSync, sign as nodeSign} from 'node:crypto';
import worker from '../src/index.js';

// ---- Test RSA key: signs the fake ID tokens AND the fake service account.
const {publicKey, privateKey} = generateKeyPairSync('rsa', {
  modulusLength: 2048,
});
const publicJwk = {
  ...publicKey.export({format: 'jwk'}),
  kid: 'test-kid-1',
  alg: 'RS256',
  use: 'sig',
};
const saPem = privateKey.export({type: 'pkcs8', format: 'pem'});
const SA_JSON = JSON.stringify({
  type: 'service_account',
  project_id: 'kya-bro-booking',
  private_key_id: 'sa-key-1',
  private_key: saPem,
  client_email: 'test@kya-bro-booking.iam.gserviceaccount.com',
  client_id: '123',
});

const ENV = {
  FIREBASE_SERVICE_ACCOUNT: SA_JSON,
  RAZORPAY_SECRET: 'dummy-secret',
  META_APP_SECRET: 'dummy-meta',
};

// ---- Stubbed fetch: records calls, answers from canned data.
const calls = [];
const patches = {}; // 'collection/docId' -> last PATCH body fields (decoded)
const FS = 'https://firestore.googleapis.com/v1/projects/kya-bro-booking/databases/(default)/documents';

function fsDoc(collection, docId, fields) {
  return {
    name: `${FS}/${collection}/${docId}`,
    fields: Object.fromEntries(
      Object.entries(fields).map(([k, v]) => [
        k,
        typeof v === 'number'
          ? Number.isInteger(v)
            ? {integerValue: String(v)}
            : {doubleValue: v}
          : typeof v === 'boolean'
            ? {booleanValue: v}
            : v === null
              ? {nullValue: null}
              : {stringValue: v},
      ]),
    ),
  };
}

function decodeFields(fields) {
  return Object.fromEntries(
    Object.entries(fields || {}).map(([k, v]) => [
      k,
      v.stringValue ?? (v.integerValue !== undefined ? Number(v.integerValue) : v.doubleValue ?? v.booleanValue ?? null),
    ]),
  );
}

globalThis.fetch = async (url, opts = {}) => {
  const u = new URL(url);
  const method = opts.method || 'GET';
  calls.push({method, url});
  const json = (status, body) =>
    new Response(JSON.stringify(body), {status, headers: {'Content-Type': 'application/json'}});
  const text = (status, body) =>
    new Response(body, {status, headers: {'Content-Type': 'text/plain'}});

  if (u.hostname === 'www.googleapis.com') return json(200, {keys: [publicJwk]});
  if (u.hostname === 'oauth2.googleapis.com') {
    return json(200, {access_token: 'fake-at', expires_in: 3600, token_type: 'Bearer'});
  }
  if (u.hostname === 'firestore.googleapis.com') {
    const m = u.pathname.match(/\/documents\/(.+)$/);
    const docPath = m ? decodeURIComponent(m[1]) : '';
    if (method === 'GET') {
      if (docPath === 'content/settings') {
        return json(200, fsDoc('content', 'settings', {
          razorpayKeyId: 'rzp_test_abc',
          metaAppId: 'app123',
          instagramCallbackUrl: 'https://x.workers.dev/instagramOAuthCallback',
        }));
      }
      if (docPath === 'bookings/b1') return json(200, fsDoc('bookings', 'b1', {totalPrice: 500}));
      if (docPath === 'featuredPlans/p1') return json(200, fsDoc('featuredPlans', 'p1', {price: 999, days: 30}));
      if (docPath === 'content/instagramConnection') {
        return json(200, fsDoc('content', 'instagramConnection', {pendingState: 'state-abc'}));
      }
      if (docPath === 'creatorInstagramTokens/uid-1') {
        return json(200, fsDoc('creatorInstagramTokens', 'uid-1', {
          token: 'creator-tok',
          igUserId: 'ig1',
          username: 'creator_one',
          expiresAt: new Date(Date.now() + 30 * 24 * 60 * 60 * 1000).toISOString(),
        }));
      }
      if (docPath === 'instagramPendingStates/state-creator') {
        return json(200, fsDoc('instagramPendingStates', 'state-creator', {
          creatorUid: 'creator-1',
          createdAt: new Date().toISOString(),
        }));
      }
      return json(404, {error: {code: 404, message: 'Not found'}});
    }
    if (method === 'DELETE') {
      return json(200, {});
    }
    if (method === 'PATCH') {
      const body = JSON.parse(opts.body);
      patches[docPath] = decodeFields(body.fields);
      return json(200, {name: `${FS}/${docPath}`, fields: body.fields});
    }
    return text(405, 'method not allowed');
  }
  if (u.hostname === 'api.razorpay.com') {
    const auth = (opts.headers || {}).Authorization || '';
    assert.equal(auth, 'Basic ' + Buffer.from('rzp_test_abc:dummy-secret').toString('base64'));
    const body = JSON.parse(opts.body);
    calls.push({method: 'RAZORPAY_BODY', url: JSON.stringify(body)});
    return json(200, {id: 'order_test123'});
  }
  if (u.hostname === 'graph.facebook.com') {
    if (u.pathname.endsWith('/oauth/access_token') && method === 'POST') {
      return json(200, {access_token: 'short-lived', token_type: 'bearer', expires_in: 3600});
    }
    if (u.pathname.endsWith('/oauth/access_token')) {
      return json(200, {access_token: 'long-lived', token_type: 'bearer', expires_in: 5184000});
    }
    if (u.pathname.endsWith('/me/accounts')) {
      return json(200, {data: [{id: 'page1', name: 'P', instagram_business_account: {id: 'ig1', username: '_kya_bro_'}}]});
    }
    if (u.pathname.endsWith('/ig1/insights')) {
      return json(200, {data: [
        {name: 'reach', period: 'day', values: [{value: 100, end_time: '2026-12-11T00:00:00+0000'}, {value: 200, end_time: '2026-12-12T00:00:00+0000'}]},
        {name: 'impressions', period: 'day', values: [{value: 1000, end_time: '2026-12-11T00:00:00+0000'}, {value: 2000, end_time: '2026-12-12T00:00:00+0000'}]},
      ]});
    }
    if (u.pathname.endsWith('/ig1')) {
      return json(200, {id: 'ig1', username: 'creator_one', followers_count: 5000, media_count: 120});
    }
    return text(404, 'not found');
  }
  if (u.hostname === 'graph.instagram.com') {
    assert.equal((opts.headers || {}).Authorization, 'Bearer legacy-tok');
    return json(200, {id: 'ig1', username: '_kya_bro_', followers_count: 1234, media_count: 56});
  }
  return text(404, `unstubbed ${url}`);
};

// ---- Fake Firebase ID token (RS256, signed by the test key).
function b64url(objOrBytes) {
  const buf = Buffer.isBuffer(objOrBytes)
    ? objOrBytes
    : Buffer.from(JSON.stringify(objOrBytes));
  return buf.toString('base64url');
}
function makeIdToken(overrides = {}) {
  const header = {alg: 'RS256', typ: 'JWT', kid: 'test-kid-1'};
  const now = Math.floor(Date.now() / 1000);
  const payload = {
    sub: 'uid-1',
    aud: 'kya-bro-booking',
    iss: 'https://securetoken.google.com/kya-bro-booking',
    iat: now,
    exp: now + 3600,
    ...overrides,
  };
  const unsigned = `${b64url(header)}.${b64url(payload)}`;
  const sig = nodeSign('sha256', Buffer.from(unsigned), privateKey);
  return `${unsigned}.${b64url(sig)}`;
}

async function call(path, {method = 'GET', token = null, body = null, env = ENV} = {}) {
  const headers = {};
  if (token) headers.Authorization = `Bearer ${token}`;
  const req = new Request(`https://worker.test${path}`, {
    method,
    headers,
    body: body === null ? null : JSON.stringify(body),
  });
  const res = await worker.fetch(req, env);
  const text = await res.text();
  let parsed = null;
  try { parsed = JSON.parse(text); } catch {}
  return {status: res.status, text, json: parsed};
}

let n = 0;
function check(name, cond) {
  n++;
  assert.ok(cond, name);
  console.log(`ok ${n} - ${name}`);
}

const goodToken = makeIdToken();

// (a) missing token -> 401
let r = await call('/createRazorpayOrder', {method: 'POST', body: {bookingId: 'b1'}});
check('missing token returns 401 unauthenticated', r.status === 401 && r.json.error.code === 'unauthenticated');

// (b) bad token -> 401
r = await call('/createRazorpayOrder', {method: 'POST', token: 'garbage', body: {bookingId: 'b1'}});
check('garbage token returns 401', r.status === 401);

// wrong audience, correctly signed -> 401
r = await call('/createRazorpayOrder', {method: 'POST', token: makeIdToken({aud: 'other-project'}), body: {bookingId: 'b1'}});
check('wrong-aud token returns 401', r.status === 401);

// expired token -> 401
r = await call('/createRazorpayOrder', {method: 'POST', token: makeIdToken({exp: Math.floor(Date.now() / 1000) - 10}), body: {bookingId: 'b1'}});
check('expired token returns 401', r.status === 401);

// (c) bookingId missing -> same string as the old code
r = await call('/createRazorpayOrder', {method: 'POST', token: goodToken, body: {}});
check('no bookingId -> 400 bookingId is required.', r.status === 400 && r.json.error.message === 'bookingId is required.');

// booking not found -> same string as the old code
r = await call('/createRazorpayOrder', {method: 'POST', token: goodToken, body: {bookingId: 'missing'}});
check('unknown booking -> 404 Booking not found.', r.status === 404 && r.json.error.message === 'Booking not found.');

// happy path: order created, booking updated, Razorpay got paise + receipt
r = await call('/createRazorpayOrder', {method: 'POST', token: goodToken, body: {bookingId: 'b1'}});
check('booking order -> 200 {orderId, keyId, amount: 500}', r.status === 200 && r.json.orderId === 'order_test123' && r.json.keyId === 'rzp_test_abc' && r.json.amount === 500);
check('booking patched with razorpayOrderId + pending_payment', patches['bookings/b1'] && patches['bookings/b1'].razorpayOrderId === 'order_test123' && patches['bookings/b1'].paymentStatus === 'pending_payment');
const rzBody = JSON.parse(calls.find((c) => c.method === 'RAZORPAY_BODY').url);
check('Razorpay got amount 50000 paise, receipt b1', rzBody.amount === 50000 && rzBody.currency === 'INR' && rzBody.receipt === 'b1' && rzBody.notes.bookingId === 'b1');

// featured: plan not found, then happy path
r = await call('/createFeaturedOrder', {method: 'POST', token: goodToken, body: {creatorId: 'c1', planId: 'nope'}});
check('unknown plan -> 404 Featured plan not found.', r.status === 404 && r.json.error.message === 'Featured plan not found.');
r = await call('/createFeaturedOrder', {method: 'POST', token: goodToken, body: {creatorId: 'c1', planId: 'p1'}});
check('featured order -> 200 amount 999', r.status === 200 && r.json.orderId === 'order_test123' && r.json.amount === 999);
const rzBody2 = JSON.parse(calls.filter((c) => c.method === 'RAZORPAY_BODY').at(-1).url);
check('featured receipt is featured_c1_p1', rzBody2.receipt === 'featured_c1_p1' && rzBody2.notes.kind === 'featured');

// refresh: no connection, no legacy token -> needs_token, nothing written
const statsPatchesBefore = Object.keys(patches).filter((k) => k === 'content/stats').length;
r = await call('/refreshCreatorStats', {method: 'POST', token: goodToken, body: {}});
check('refresh with no token -> needs_token', r.status === 200 && r.json.status === 'needs_token');
check('needs_token wrote no stats', Object.keys(patches).filter((k) => k === 'content/stats').length === statsPatchesBefore);

// refresh: legacy token path writes real Graph numbers
r = await call('/refreshCreatorStats', {method: 'POST', token: goodToken, body: {}, env: {...ENV, INSTAGRAM_ACCESS_TOKEN: 'legacy-tok'}});
check('legacy refresh -> ok 1234/56', r.status === 200 && r.json.status === 'ok' && r.json.followersCount === 1234 && r.json.mediaCount === 56);
check('stats written with source instagram_graph', patches['content/stats'] && patches['content/stats'].followersCount === 1234 && patches['content/stats'].source === 'instagram_graph');

// callback: no code -> info page, no token exchange
r = await call('/instagramOAuthCallback');
check('callback with no code -> info page', r.status === 200 && r.text.includes('only the login callback'));

// callback: error from Meta -> not-connected page + status write
r = await call('/instagramOAuthCallback?error=access_denied&error_description=user+denied');
check('callback error -> not connected page', r.status === 200 && r.text.includes('Instagram not connected'));
check('callback error marks status disconnected', patches['content/instagramConnection'] && patches['content/instagramConnection'].connected === false);

// callback: state mismatch -> verification page
r = await call('/instagramOAuthCallback?code=code123&state=wrong-state');
check('callback bad state -> could not be verified', r.status === 200 && r.text.includes('could not be verified'));

// callback: full success path (code -> short -> long -> Pages -> store)
r = await call('/instagramOAuthCallback?code=code123&state=state-abc');
check('callback success -> Instagram connected page', r.status === 200 && r.text.includes('Instagram connected') && r.text.includes('@_kya_bro_'));
check('long-lived token stored in adminSecrets/instagram', patches['adminSecrets/instagram'] && patches['adminSecrets/instagram'].token === 'long-lived' && patches['adminSecrets/instagram'].igUserId === 'ig1' && patches['adminSecrets/instagram'].source === 'facebook_login');
check('status marked connected with username', patches['content/instagramConnection'] && patches['content/instagramConnection'].connected === true && patches['content/instagramConnection'].username === '_kya_bro_');

// per-creator Instagram connect URL: another creator -> 403, own uid -> 200
r = await call('/instagramConnectUrl', {method: 'POST', token: goodToken, body: {data: {creatorUid: 'someone-else'}}});
check('connect url for another creator -> 403', r.status === 403);
r = await call('/instagramConnectUrl', {method: 'POST', token: goodToken, body: {data: {creatorUid: 'uid-1'}}});
check('connect url for own uid -> 200 facebook oauth url with insights scope', r.status === 200 && typeof r.json.result.url === 'string' && r.json.result.url.includes('facebook.com/v21.0/dialog/oauth') && r.json.result.url.includes('instagram_manage_insights'));
const pendingKey = Object.keys(patches).find((k) => k.startsWith('instagramPendingStates/'));
check('connect url stored pending state for uid-1', pendingKey !== undefined && patches[pendingKey].creatorUid === 'uid-1');

// per-creator refresh: another creator -> 403, no token -> needs_token, happy path -> verified numbers
r = await call('/refreshCreatorInstagramStats', {method: 'POST', token: goodToken, body: {data: {creatorUid: 'someone-else'}}});
check('creator refresh for another creator -> 403', r.status === 403);
r = await call('/refreshCreatorInstagramStats', {method: 'POST', token: makeIdToken({sub: 'no-token-uid'}), body: {data: {creatorUid: 'no-token-uid'}}});
check('creator refresh with no token -> needs_token', r.status === 200 && r.json.result.status === 'needs_token');
r = await call('/refreshCreatorInstagramStats', {method: 'POST', token: goodToken, body: {data: {creatorUid: 'uid-1'}}});
check('creator refresh -> ok monthlyViews 3000 reach 300', r.status === 200 && r.json.result.status === 'ok' && r.json.result.monthlyViews === 3000 && r.json.result.monthlyReach === 300 && r.json.result.followersCount === 5000);
check('creator doc patched with verified numbers', patches['creators/uid-1'] && patches['creators/uid-1'].verifiedMonthViews === 3000 && patches['creators/uid-1'].verifiedFollowers === 5000 && patches['creators/uid-1'].verifiedMonthViewsSource === 'instagram_graph');

// per-creator callback: pending state -> token stored per creator + creator doc patched
r = await call('/instagramOAuthCallback?code=code123&state=state-creator');
check('creator callback -> Instagram connected page', r.status === 200 && r.text.includes('Instagram connected') && r.text.includes('@_kya_bro_'));
check('creator token stored per creator', patches['creatorInstagramTokens/creator-1'] && patches['creatorInstagramTokens/creator-1'].token === 'long-lived' && patches['creatorInstagramTokens/creator-1'].igUserId === 'ig1');
check('creator doc marked connected', patches['creators/creator-1'] && patches['creators/creator-1'].instagramConnected === true && patches['creators/creator-1'].instagramUsername === '_kya_bro_');

// unknown route -> 404
r = await call('/nope', {method: 'GET', token: goodToken});
check('unknown route -> 404', r.status === 404);

console.log(`\nAll ${n} smoke checks passed.`);
