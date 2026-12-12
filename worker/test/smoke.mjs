// Local-only smoke test. No deploy, no real secrets, no network: every
// outbound fetch the Worker makes (Google JWKS, OAuth2 token exchange,
// Firestore REST, Razorpay, Graph API) is answered by the stub below.
// Run: node test/smoke.mjs   (exit 0 = all checks passed)

import assert from 'node:assert/strict';
import {createHmac, generateKeyPairSync, sign as nodeSign} from 'node:crypto';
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
  const decode = (v) => {
    if (v == null || typeof v !== 'object') return v;
    if ('stringValue' in v) return v.stringValue;
    if ('integerValue' in v) return Number(v.integerValue);
    if ('doubleValue' in v) return v.doubleValue;
    if ('booleanValue' in v) return v.booleanValue;
    if ('nullValue' in v) return null;
    if ('arrayValue' in v) return (v.arrayValue.values || []).map(decode);
    if ('mapValue' in v) return decodeFields(v.mapValue.fields || {});
    return null;
  };
  return Object.fromEntries(
    Object.entries(fields || {}).map(([k, v]) => [k, decode(v)]),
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
          listingFeeInr: 499,
          metaAppId: 'app123',
          instagramCallbackUrl: 'https://x.workers.dev/instagramOAuthCallback',
        }));
      }
      if (docPath === 'bookings/b1') return json(200, fsDoc('bookings', 'b1', {totalPrice: 500}));
      if (docPath === 'creators/uid-1') return json(200, fsDoc('creators', 'uid-1', {listingPaid: false}));
      if (docPath === 'creators/creator-1') return json(200, fsDoc('creators', 'creator-1', {ratingCount: 2, ratingAvg: 4}));
      if (docPath === 'campaigns/c1') return json(200, fsDoc('campaigns', 'c1', {clientUid: 'uid-1', creatorId: 'creator-1', status: 'delivered'}));
      if (docPath === 'campaigns/c2') return json(200, fsDoc('campaigns', 'c2', {clientUid: 'uid-1', creatorId: 'creator-1', status: 'delivered', rating: 5}));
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
      if (docPath === 'creatorFacebookTokens/uid-1') {
        return json(200, fsDoc('creatorFacebookTokens', 'uid-1', {
          token: 'fb-page-tok',
          pageId: 'page1',
          pageName: 'P',
          expiresAt: null,
        }));
      }
      if (docPath === 'facebookPendingStates/state-fb') {
        return json(200, fsDoc('facebookPendingStates', 'state-fb', {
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
      return json(200, {data: [{id: 'page1', name: 'P', access_token: 'page-token', instagram_business_account: {id: 'ig1', username: '_kya_bro_'}}]});
    }
    if (u.pathname.endsWith('/ig1/insights')) {
      return json(200, {data: [
        {name: 'reach', period: 'day', values: [{value: 100, end_time: '2026-12-11T00:00:00+0000'}, {value: 200, end_time: '2026-12-12T00:00:00+0000'}]},
        {name: 'impressions', period: 'day', values: [{value: 1000, end_time: '2026-12-11T00:00:00+0000'}, {value: 2000, end_time: '2026-12-12T00:00:00+0000'}]},
        {name: 'profile_views', period: 'day', values: [{value: 50, end_time: '2026-12-11T00:00:00+0000'}, {value: 100, end_time: '2026-12-12T00:00:00+0000'}]},
        {name: 'follower_count', period: 'day', values: [{value: 5000, end_time: '2026-12-11T00:00:00+0000'}, {value: 5300, end_time: '2026-12-12T00:00:00+0000'}]},
      ]});
    }
    if (u.pathname.endsWith('/ig1/media')) {
      return json(200, {data: [
        {id: 'm1', media_type: 'REEL', timestamp: '2026-12-11T00:00:00+0000', like_count: 10, comments_count: 2},
        {id: 'm2', media_type: 'IMAGE', timestamp: '2026-12-10T00:00:00+0000', like_count: 5, comments_count: 1},
      ]});
    }
    if (u.pathname.endsWith('/m1/insights')) {
      return json(200, {data: [
        {name: 'impressions', values: [{value: 500}]},
        {name: 'reach', values: [{value: 400}]},
        {name: 'likes', values: [{value: 10}]},
        {name: 'comments', values: [{value: 2}]},
        {name: 'saved', values: [{value: 3}]},
        {name: 'shares', values: [{value: 4}]},
        {name: 'video_views', values: [{value: 600}]},
        {name: 'plays', values: [{value: 700}]},
        {name: 'total_interactions', values: [{value: 19}]},
      ]});
    }
    if (u.pathname.endsWith('/m2/insights')) {
      return json(200, {data: [
        {name: 'impressions', values: [{value: 300}]},
        {name: 'reach', values: [{value: 200}]},
        {name: 'likes', values: [{value: 5}]},
        {name: 'comments', values: [{value: 1}]},
        {name: 'saved', values: [{value: 2}]},
        {name: 'shares', values: [{value: 1}]},
        {name: 'total_interactions', values: [{value: 9}]},
      ]});
    }
    if (u.pathname.endsWith('/page1/insights')) {
      return json(200, {data: [
        {name: 'page_media_view', period: 'day', values: [{value: 1000, end_time: '2026-12-11T00:00:00+0000'}, {value: 2000, end_time: '2026-12-12T00:00:00+0000'}]},
        {name: 'page_total_media_view_unique', period: 'day', values: [{value: 400, end_time: '2026-12-11T00:00:00+0000'}, {value: 600, end_time: '2026-12-12T00:00:00+0000'}]},
        {name: 'page_follows', period: 'day', values: [{value: 800, end_time: '2026-12-11T00:00:00+0000'}, {value: 850, end_time: '2026-12-12T00:00:00+0000'}]},
        {name: 'page_views_total', period: 'day', values: [{value: 30, end_time: '2026-12-11T00:00:00+0000'}, {value: 70, end_time: '2026-12-12T00:00:00+0000'}]},
        {name: 'page_post_engagements', period: 'day', values: [{value: 10, end_time: '2026-12-11T00:00:00+0000'}, {value: 20, end_time: '2026-12-12T00:00:00+0000'}]},
      ]});
    }
    if (u.pathname.endsWith('/page1/posts')) {
      return json(200, {data: [
        {id: 'page1_post1', created_time: '2026-12-11T00:00:00+0000', shares: {count: 3}, likes: {summary: {total_count: 20}}, comments: {summary: {total_count: 5}}, reactions: {summary: {total_count: 25}}},
        {id: 'page1_post2', created_time: '2026-12-10T00:00:00+0000', shares: {count: 2}, likes: {summary: {total_count: 10}}, comments: {summary: {total_count: 3}}, reactions: {summary: {total_count: 12}}},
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
check('booking order -> 200 {result: {orderId, keyId, amount: 500}}', r.status === 200 && r.json.result.orderId === 'order_test123' && r.json.result.keyId === 'rzp_test_abc' && r.json.result.amount === 500);
check('booking patched with razorpayOrderId + pending_payment', patches['bookings/b1'] && patches['bookings/b1'].razorpayOrderId === 'order_test123' && patches['bookings/b1'].paymentStatus === 'pending_payment');
const rzBody = JSON.parse(calls.find((c) => c.method === 'RAZORPAY_BODY').url);
check('Razorpay got amount 50000 paise, receipt b1', rzBody.amount === 50000 && rzBody.currency === 'INR' && rzBody.receipt === 'b1' && rzBody.notes.bookingId === 'b1');

// featured: plan not found, then happy path
r = await call('/createFeaturedOrder', {method: 'POST', token: goodToken, body: {creatorId: 'c1', planId: 'nope'}});
check('unknown plan -> 404 Featured plan not found.', r.status === 404 && r.json.error.message === 'Featured plan not found.');
r = await call('/createFeaturedOrder', {method: 'POST', token: goodToken, body: {creatorId: 'c1', planId: 'p1'}});
check('featured order -> 200 {result: amount 999}', r.status === 200 && r.json.result.orderId === 'order_test123' && r.json.result.amount === 999);
const rzBody2 = JSON.parse(calls.filter((c) => c.method === 'RAZORPAY_BODY').at(-1).url);
check('featured receipt is featured_c1_p1', rzBody2.receipt === 'featured_c1_p1' && rzBody2.notes.kind === 'featured');

// listing fee: someone else cannot pay your fee; the app's {'data': ...}
// envelope unwraps; the fee comes from content/settings, never the client.
r = await call('/createListingFeeOrder', {method: 'POST', token: makeIdToken({sub: 'someone-else'}), body: {creatorId: 'uid-1'}});
check('listing fee for another uid -> 403', r.status === 403 && r.json.error.code === 'permission-denied');
r = await call('/createListingFeeOrder', {method: 'POST', token: goodToken, body: {data: {creatorId: 'uid-1'}}});
check('listing fee via app envelope -> 200 {result: amount 499}', r.status === 200 && r.json.result.orderId === 'order_test123' && r.json.result.amount === 499);
const rzBody3 = JSON.parse(calls.filter((c) => c.method === 'RAZORPAY_BODY').at(-1).url);
check('listing fee Razorpay got 49900 paise, receipt listing_uid-1', rzBody3.amount === 49900 && rzBody3.receipt === 'listing_uid-1' && rzBody3.notes.kind === 'listingFee');

// listing fee verify: no secret -> failed-precondition; bad signature ->
// verified false and nothing written; good HMAC -> verified true, creator
// marked paid, receipt written.
const goodSig = createHmac('sha256', 'dummy-secret').update('order_test123|pay_123').digest('hex');
r = await call('/verifyListingFeePayment', {method: 'POST', token: goodToken, body: {creatorId: 'uid-1', paymentId: 'pay_123', orderId: 'order_test123', signature: goodSig}, env: {...ENV, RAZORPAY_SECRET: undefined}});
check('listing verify with no secret -> 400 failed-precondition', r.status === 400 && r.json.error.code === 'failed-precondition');
r = await call('/verifyListingFeePayment', {method: 'POST', token: goodToken, body: {creatorId: 'uid-1', paymentId: 'pay_123', orderId: 'order_test123', signature: '00'.repeat(32)}});
check('listing verify bad signature -> verified false', r.status === 200 && r.json.result.verified === false);
check('bad signature wrote nothing to the creator', !patches['creators/uid-1']);
r = await call('/verifyListingFeePayment', {method: 'POST', token: goodToken, body: {creatorId: 'uid-1', paymentId: 'pay_123', orderId: 'order_test123', signature: goodSig}});
check('listing verify good signature -> verified true', r.status === 200 && r.json.result.verified === true);
check('listing verify marked creator paid', patches['creators/uid-1'] && patches['creators/uid-1'].listingPaid === true);
check('listing fee receipt written', patches['listingFees/uid-1_order_test123'] && patches['listingFees/uid-1_order_test123'].paymentId === 'pay_123');

// ratings: only the campaign's client can rate, only once, only delivered.
r = await call('/submitCampaignRating', {method: 'POST', token: makeIdToken({sub: 'someone-else'}), body: {campaignId: 'c1', stars: 5}});
check('rating by non-client -> 403', r.status === 403 && r.json.error.code === 'permission-denied');
r = await call('/submitCampaignRating', {method: 'POST', token: goodToken, body: {campaignId: 'c2', stars: 5}});
check('rating an already-rated campaign -> 400', r.status === 400 && r.json.error.code === 'failed-precondition');
r = await call('/submitCampaignRating', {method: 'POST', token: goodToken, body: {campaignId: 'c1', stars: 5}});
check('rating -> 200 {result: {rated: true}}', r.status === 200 && r.json.result.rated === true);
check('rating written on campaign', patches['campaigns/c1'] && patches['campaigns/c1'].rating === 5);
check('creator aggregate updated: count 3, avg (4*2+5)/3', patches['creators/creator-1'] && patches['creators/creator-1'].ratingCount === 3 && Math.abs(patches['creators/creator-1'].ratingAvg - 13 / 3) < 1e-9);

// refresh: no connection, no legacy token -> needs_token, nothing written
const statsPatchesBefore = Object.keys(patches).filter((k) => k === 'content/stats').length;
r = await call('/refreshCreatorStats', {method: 'POST', token: goodToken, body: {}});
check('refresh with no token -> needs_token', r.status === 200 && r.json.result.status === 'needs_token');
check('needs_token wrote no stats', Object.keys(patches).filter((k) => k === 'content/stats').length === statsPatchesBefore);

// refresh: legacy token path writes real Graph numbers
r = await call('/refreshCreatorStats', {method: 'POST', token: goodToken, body: {}, env: {...ENV, INSTAGRAM_ACCESS_TOKEN: 'legacy-tok'}});
check('legacy refresh -> ok 1234/56', r.status === 200 && r.json.result.status === 'ok' && r.json.result.followersCount === 1234 && r.json.result.mediaCount === 56);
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
check('creator refresh -> full metrics: growth 300, profile views 150, media sums', r.status === 200 && r.json.result.followersGrowth30d === 300 && r.json.result.profileViews30d === 150 && r.json.result.likes30d === 15 && r.json.result.comments30d === 3 && r.json.result.saves30d === 5 && r.json.result.shares30d === 5 && r.json.result.plays30d === 1300 && r.json.result.mediaCount30d === 2);
check('creator doc patched with verified numbers', patches['creators/uid-1'] && patches['creators/uid-1'].verifiedMonthViews === 3000 && patches['creators/uid-1'].verifiedFollowers === 5000 && patches['creators/uid-1'].verifiedMonthViewsSource === 'instagram_graph' && patches['creators/uid-1'].instagramFollowersGrowth30d === 300 && patches['creators/uid-1'].instagramLikes30d === 15 && patches['creators/uid-1'].instagramPlays30d === 1300);
check('creator doc daily series has 2 days, followers 5000 -> 5300', Array.isArray(patches['creators/uid-1'].instagramDaily) && patches['creators/uid-1'].instagramDaily.length === 2 && patches['creators/uid-1'].instagramDaily[0].followers === 5000 && patches['creators/uid-1'].instagramDaily[1].followers === 5300 && patches['creators/uid-1'].instagramDaily[1].views === 2000);

// per-creator callback: pending state -> token stored per creator + creator doc patched
r = await call('/instagramOAuthCallback?code=code123&state=state-creator');
check('creator callback -> Instagram connected page', r.status === 200 && r.text.includes('Instagram connected') && r.text.includes('@_kya_bro_'));
check('creator token stored per creator', patches['creatorInstagramTokens/creator-1'] && patches['creatorInstagramTokens/creator-1'].token === 'long-lived' && patches['creatorInstagramTokens/creator-1'].igUserId === 'ig1');
check('creator doc marked connected', patches['creators/creator-1'] && patches['creators/creator-1'].instagramConnected === true && patches['creators/creator-1'].instagramUsername === '_kya_bro_');

// per-creator Facebook Page connect URL: another creator -> 403, own uid -> 200
r = await call('/facebookConnectUrl', {method: 'POST', token: goodToken, body: {data: {creatorUid: 'someone-else'}}});
check('fb connect url for another creator -> 403', r.status === 403);
r = await call('/facebookConnectUrl', {method: 'POST', token: goodToken, body: {data: {creatorUid: 'uid-1'}}});
check('fb connect url for own uid -> 200 facebook oauth url with read_insights scope', r.status === 200 && typeof r.json.result.url === 'string' && r.json.result.url.includes('facebook.com/v21.0/dialog/oauth') && r.json.result.url.includes('read_insights'));
const fbPendingKey = Object.keys(patches).find((k) => k.startsWith('facebookPendingStates/'));
check('fb connect url stored pending state for uid-1', fbPendingKey !== undefined && patches[fbPendingKey].creatorUid === 'uid-1');

// per-creator Facebook refresh: another creator -> 403, no token -> needs_token, happy path -> verified numbers
r = await call('/refreshCreatorFacebookStats', {method: 'POST', token: goodToken, body: {data: {creatorUid: 'someone-else'}}});
check('fb refresh for another creator -> 403', r.status === 403);
r = await call('/refreshCreatorFacebookStats', {method: 'POST', token: makeIdToken({sub: 'no-token-uid'}), body: {data: {creatorUid: 'no-token-uid'}}});
check('fb refresh with no token -> needs_token', r.status === 200 && r.json.result.status === 'needs_token');
r = await call('/refreshCreatorFacebookStats', {method: 'POST', token: goodToken, body: {data: {creatorUid: 'uid-1'}}});
check('fb refresh -> ok views 3000 reach 1000 followers 850 growth 50', r.status === 200 && r.json.result.status === 'ok' && r.json.result.views30d === 3000 && r.json.result.reach30d === 1000 && r.json.result.followers === 850 && r.json.result.followersGrowth30d === 50 && r.json.result.likes30d === 30 && r.json.result.comments30d === 8 && r.json.result.shares30d === 5 && r.json.result.reactions30d === 37);
check('creator doc patched with facebook numbers', patches['creators/uid-1'] && patches['creators/uid-1'].facebookViews30d === 3000 && patches['creators/uid-1'].facebookFollowers === 850 && patches['creators/uid-1'].facebookFollowersGrowth30d === 50 && patches['creators/uid-1'].facebookShares30d === 5 && Array.isArray(patches['creators/uid-1'].facebookDaily) && patches['creators/uid-1'].facebookDaily.length === 2 && patches['creators/uid-1'].facebookDaily[1].followers === 850);

// per-creator Facebook callback: pending state -> Page token stored per creator + creator doc patched
r = await call('/instagramOAuthCallback?code=code123&state=state-fb');
check('fb callback -> Facebook Page connected page', r.status === 200 && r.text.includes('Facebook Page connected') && r.text.includes('P'));
check('fb page token stored per creator', patches['creatorFacebookTokens/creator-1'] && patches['creatorFacebookTokens/creator-1'].token === 'page-token' && patches['creatorFacebookTokens/creator-1'].pageId === 'page1');
check('creator doc marked facebook connected', patches['creators/creator-1'] && patches['creators/creator-1'].facebookConnected === true && patches['creators/creator-1'].facebookPageName === 'P');

// unknown route -> 404
r = await call('/nope', {method: 'GET', token: goodToken});
check('unknown route -> 404', r.status === 404);

console.log(`\nAll ${n} smoke checks passed.`);
