# Kya Bro backend — Cloudflare Worker

Replaces 4 of the 2nd-gen Cloud Functions in `../functions/index.js`, which
cannot deploy on the free Spark plan (and the Blaze plan is forbidden: zero
billing, zero money). The other 8 functions are rewritten to 1st-gen (v1)
Cloud Functions separately; this Worker is the non-Google half.

| Endpoint | What it does |
| --- | --- |
| `POST /createRazorpayOrder` | Razorpay order for a booking; price read from Firestore |
| `POST /createFeaturedOrder` | Razorpay order for a Featured plan; price read from Firestore |
| `POST /refreshCreatorStats` | Instagram Graph stats refresh; never invents numbers |
| `GET /instagramOAuthCallback` | Meta OAuth redirect; exchanges the code server-side, stores the long-lived token |

All POSTs require `Authorization: Bearer <Firebase ID token>` (verified
firsthand in the Worker against Google's JWKS). Errors are JSON
`{error: {code, message}}` with the same code strings and messages the old
callable functions used. The apps must call these REST endpoints with a fresh
ID token instead of the old `FirebaseFunctions.httpsCallable` calls.

## Owner steps (do once, in this order)

### 1. Firebase service-account key (lets the Worker talk to Firestore)

1. Firebase console → project **kya-bro-booking** → Project settings →
   **Service accounts** → **Generate new private key** → Download the JSON.
   (Any service account with Firestore access works; the default App Engine
   service account is fine.)
2. Keep that file on your own machine only. Never commit it, never paste it
   in chat.

### 2. Install wrangler and log in to Cloudflare (free account, no card)

```sh
cd kya-bro-booking/worker
npm install
npx wrangler login
```

`wrangler login` opens a browser window; sign in with your Cloudflare
account (create one free if needed — no card is asked for).

### 3. Set the secrets (typed in your own terminal, never in chat)

```sh
npx wrangler secret put FIREBASE_SERVICE_ACCOUNT
# paste the WHOLE service-account JSON file content, then Enter

npx wrangler secret put RAZORPAY_SECRET
# the Razorpay live secret (same value as the old RAZORPAY_SECRET function secret)

npx wrangler secret put META_APP_SECRET
# the Meta app secret (same value as the old META_APP_SECRET function secret)

# Optional, legacy fallback only — skip if the creator uses Connect Instagram:
npx wrangler secret put INSTAGRAM_ACCESS_TOKEN
```

Nothing secret lives in `wrangler.toml` or in code. The Razorpay **Key ID**
is not a secret: it stays in the `content/settings` Firestore document, set
in the admin app Payments tab, exactly as before.

### 4. Deploy

```sh
npx wrangler deploy
```

Note the Worker URL it prints, e.g.
`https://kya-bro-backend.<your-subdomain>.workers.dev`.

### 5. Point Instagram at the Worker URL

1. In the Meta app, add the Worker callback URL as a Valid OAuth Redirect
   URI: `https://kya-bro-backend.<your-subdomain>.workers.dev/instagramOAuthCallback`
2. In the admin app Instagram setup, replace the old
   `instagramOAuthCallback` function URL with that same Worker URL (and keep
   the Meta App ID as-is).
3. The creator taps Connect Instagram again once, to confirm the new
   callback works end to end.

### 6. Point the apps at the Worker

Replace the 4 old callable calls with `POST` fetches to the Worker URL,
sending the signed-in user's ID token in the `Authorization: Bearer ...`
header and the same request body as before (`{bookingId}`,
`{creatorId, planId}`, `{}`). Success and error shapes are unchanged
(`{orderId, keyId, amount}`, `{status, ...}`, and
`{error: {code, message}}`).

## Local check (no deploy, no secrets)

```sh
npm install
for f in src/*.js; do node --check "$f"; done
node test/smoke.mjs   # stubbed-fetch end-to-end checks of every handler
```

## Notes / things to verify on first deploy

- `firestore.js` uses `PATCH` with no update mask for full-document sets
  (`adminSecrets/instagram`), which the Firestore REST docs say replaces the
  document, and `PATCH` with an update mask for merges. If the first real
  Connect Instagram run leaves stale fields in `adminSecrets/instagram`,
  that assumption is wrong and the set path needs a delete-then-write.
- The `Razorpay secret is not configured` error string still names the old
  `firebase functions:secrets:set` command on purpose (same error strings as
  the old code); the correct Worker command is
  `wrangler secret put RAZORPAY_SECRET` (step 3 above).
- The 8 functions NOT in this Worker (`verifyRazorpayPayment`,
  `verifyFeaturedPayment`, `getInstagramConnectUrl`, `disconnectInstagram`,
  `sendTestMail`, `onBookingCreated`, `onNotificationCreated`,
  `checkCampaignDelays`) stay with the v1 rewrite. Until that ships and the
  apps are pointed at the new endpoints, payment verification and the
  Connect button URL still come from the old functions.
