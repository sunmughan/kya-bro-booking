// Kya Bro backend on Cloudflare Workers (free tier, no billing).
// Replaces 4 of the 2nd-gen Cloud Functions in functions/index.js, which
// cannot deploy on the free Spark plan. The other 8 functions are being
// rewritten to 1st-gen (v1) Cloud Functions by a separate agent.
//
// Endpoints (all JSON unless noted):
//   POST /createRazorpayOrder   {bookingId}            -> {result: {orderId, keyId, amount}}
//   POST /createFeaturedOrder   {creatorId, planId}    -> {result: {orderId, keyId, amount}}
//   POST /createListingFeeOrder {creatorId}            -> {result: {orderId, keyId, amount}}
//   POST /verifyListingFeePayment {creatorId, paymentId, orderId, signature} -> {result: {verified}}
//   POST /submitCampaignRating  {campaignId, stars}    -> {result: {rated}}
//   POST /refreshCreatorStats   {}                     -> {result: {status, ...}}
//   POST /instagramConnectUrl   {creatorUid}           -> {result: {url}}
//   POST /refreshCreatorInstagramStats {creatorUid}     -> {result: {status, ...}}
//   POST /facebookConnectUrl    {creatorUid}           -> {result: {url}}
//   POST /refreshCreatorFacebookStats {creatorUid}      -> {result: {status, ...}}
//   GET  /instagramOAuthCallback?code=&state=          -> HTML result page
//
// Auth: every POST requires `Authorization: Bearer <Firebase ID token>`,
// verified firsthand here (RS256 vs Google's JWKS). Missing/invalid/expired
// token -> 401. The GET callback has no token; it validates the CSRF state
// stored in Firestore, exactly like the old function.
// Errors are JSON {error: {code, message}} with the same code strings and
// messages the old callable functions used (invalid-argument 400,
// not-found 404, failed-precondition 400, unauthenticated 401, internal 500).

import {verifyIdToken} from './auth.js';
import {createDb} from './firestore.js';
import {
  createRazorpayOrder,
  createFeaturedOrder,
  createListingFeeOrder,
  verifyListingFeePayment,
} from './razorpay.js';
import {submitCampaignRating} from './ratings.js';
import {
  refreshCreatorStats,
  refreshCreatorInstagramStats,
  instagramConnectUrl,
  facebookConnectUrl,
  refreshCreatorFacebookStats,
  instagramOAuthCallback,
} from './instagram.js';

function err(status, code, message) {
  return Response.json({error: {code, message}}, {status});
}

export default {
  async fetch(request, env, _ctx) {
    try {
      const url = new URL(request.url);
      const path = url.pathname.replace(/\/$/, '') || '/';

      if (request.method === 'GET' && path === '/instagramOAuthCallback') {
        return instagramOAuthCallback(env, createDb(env), url);
      }

      const posts = {
        '/createRazorpayOrder': createRazorpayOrder,
        '/createFeaturedOrder': createFeaturedOrder,
        '/createListingFeeOrder': createListingFeeOrder,
        '/verifyListingFeePayment': verifyListingFeePayment,
        '/submitCampaignRating': submitCampaignRating,
        '/refreshCreatorStats': refreshCreatorStats,
        '/instagramConnectUrl': instagramConnectUrl,
        '/refreshCreatorInstagramStats': refreshCreatorInstagramStats,
        '/facebookConnectUrl': facebookConnectUrl,
        '/refreshCreatorFacebookStats': refreshCreatorFacebookStats,
      };
      const handler = request.method === 'POST' ? posts[path] : undefined;
      if (!handler) {
        return err(404, 'not-found', 'Not found.');
      }

      // Auth first: no Firestore or Razorpay call happens unauthenticated.
      const auth = request.headers.get('Authorization') || '';
      const match = /^Bearer (.+)$/.exec(auth);
      let uid;
      try {
        ({sub: uid} = await verifyIdToken(match && match[1]));
      } catch (_) {
        return err(
          401,
          'unauthenticated',
          'Missing or invalid Firebase ID token.',
        );
      }

      // The app posts {'data': {...}} (Cloud Functions callable
      // convention); handlers read the fields directly. Unwrap once
      // here so every handler sees the plain fields. A raw body with
      // no 'data' key (smoke tests, curl) passes through unchanged.
      const raw = await request.json().catch(() => ({}));
      const body =
        raw != null && typeof raw === 'object' && 'data' in raw
          ? raw.data ?? {}
          : raw;
      // Handlers take (env, db, body, uid); the older ones ignore uid.
      return handler(env, createDb(env), body, uid);
    } catch (e) {
      console.error('worker error', e);
      return err(500, 'internal', 'Internal error.');
    }
  },
};
