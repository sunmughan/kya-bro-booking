# हमर Creators

Book Himanshu Sarwa ("Kya Bro", @_kya_bro_, Durg-Bhilai) to make a video.
ONE single app, one APK, one package (`tech.codeair.kya_bro_booking`),
one entry point (`lib/main.dart`) — it holds all three roles: Public,
Creator, and Super Admin (owner only). The old separate admin APK
(`lib/main_admin.dart`) is gone; its nine sections live in the Admin tab
of this same app (see below).

| App | Entry point | Build |
|---|---|---|
| हमर Creators (all roles) | `lib/main.dart` | `flutter build apk` / `flutter build appbundle` |

## One app, three roles — RBAC + impersonation

- **Public (default):** browse creators, view public profiles with
  verified analytics, book slots, pay, chat. No login needed to browse
  or view a booking.
- **Creator:** register, verify (email / Google / Facebook), manage own
  profile, connect Instagram / Facebook / YouTube, own bookings +
  growth analytics in the dashboard, chat. A creator adds their OWN
  UPI ID in their profile (registration + profile edit, validated);
  booking payments go directly to that UPI, never through the platform.
- **Super Admin (owner only):** all nine admin sections plus everything
  creators and public can do. Super Admin = the uid listed in the
  `config/superAdmins` Firestore doc (created once by the owner in the
  Firebase console). It is NEVER a client-settable field on a user doc.
- **Enforced server-side in `firestore.rules` (role + ownership), never
  by hiding buttons:** a creator cannot read or write another creator's
  doc or bookings even by hand-crafting requests; a public user cannot
  reach admin collections; private contact (WhatsApp, email) lives in
  `creators/<uid>/private/contact`, readable only by the owner and the
  Super Admin. Each user sees only their own data.
- **Impersonation (Super Admin only):** \"View as this user\" on any
  creator or public account (Bookings and Creators tabs) opens that
  account exactly as that role sees it, with a red banner (\"Viewing as
  X — every action is audited\") and an Exit back to the Admin tab.
  Every impersonation start/end and every action taken while
  impersonating is written to the `impersonationAudit` collection
  (who, whom, when, what). No tokens or credentials ever change hands.
- **Creator daily schedule + daily log:** the dashboard shows today —
  who booked, for what (Ads / Shoots / Videos — the creator sets their
  own services, kept simple), which hours are booked with whom. While
  the creator is out on a shoot, that time cannot be booked by anyone
  else; after they return, other hours are bookable. The daily log
  lists every booking of the day with its status: payment done or
  pending, shoot done or not, postponed or moved ahead.
- **Per-creator slots:** slot documents are scoped per creator
  (`<creatorId>_YYYY-MM-DD_HHmm`), so one creator's booking never
  blocks another creator's same hour.
- **Urgent booking:** a public user can take an already-booked slot as
  an urgent booking at 3X the base price; the existing booking moves
  to postponed and its client is notified.
- **UPI honesty:** a UPI intent deep link (`upi://pay`) has NO webhook,
  so payment success/failure cannot be captured by webhook on a
  direct UPI payment. The app watches the return to the app (marks
  `upiStatus: returned`) and the CREATOR confirms receipt — that
  confirmation is the only thing that flips a booking to paid. True
  webhook-confirmed payments would need Razorpay UPI (money lands in
  the platform account first, then a Route transfer to the creator);
  that switch is NOT made silently — it is the owner's call.

Stack: Flutter 3.35.4 (stable), Dart 3.9, Firebase (`firebase_core` +
`cloud_firestore`), Razorpay (`razorpay_flutter`), device calendar
(`device_calendar`), `url_launcher`. Android + iOS from the same code.
No preview banner, no AI badge, no AI-made marking anywhere in the app.

## What was built — public app (screens)

1. **Profile** — display name, creator name, handle, city, content style,
   followers line (from the stats pipeline, labelled by source), bio,
   "Book Kya Bro" button, direct-call button. Phone and email show only
   when the owner has set them in the admin app; unset means they are
   hidden, never a guessed value.
2. **Viral showcase** — recent viral video card (title, note, tap to open
   the video URL). Empty until the owner sets it in the admin app.
3. **Engagement** — this week + this month: views, likes, comments, shares.
   Empty until the owner sets real numbers in the admin app.
4. **Booking form** — type chips (Story / Video / Post / Carousel), story
   count selector (Story only), weekly/monthly package chips, video
   duration chips **30s / 45s / 60s ONLY** (no other duration option
   exists anywhere), name, business/purpose, day + time slot
   picker, delivery-needed-by picker, transparent price breakdown.
5. **Confirmation summary** — booking id, all booking fields, urgency
   tier + multiplier + formula, base/total (or TBD), payment status,
   "Pay via UPI" (direct to the creator's UPI ID, QR + UPI app deep
   link; when the creator has not set a UPI ID, "Pay now (Razorpay)"
   instead) and "Add to my phone calendar" buttons, and the
   email note below.

## What was built — Super Admin section (Admin tab, owner only)

- **Dashboard** — week/month booking counts, pending/confirmed/done
  counts, "Load starter profile content" (identity/contact only).
- **Plans & Pricing** — add/edit/delete plans (Weekly, Monthly, Story
  packs, Video 30/45/60); price left empty = TBD in the public app; the
  next-day urgency multiplier setting (owner sets 1.25–1.30, default
  1.25; values outside the range are rejected in the UI and clamped in
  code). **Profile-listing fee:** the owner sets the fee in INR here
  (0 = no fee); creators pay it once via Razorpay to the platform
  account and their listing is marked paid only after server-side
  signature verification (see "Razorpay" below).
- **Payments** — Razorpay setup: enter the Key ID here and it is saved
  into Firebase (`content/settings`); the booking app reads it from
  Firebase at runtime. The secret is never entered here (see "Razorpay"
  below). Per-booking payment list with Mark paid / Mark failed.
- **Bookings** — list with detail dialog; Confirm / Done / back-to-New,
  plus Mark paid / Mark failed for payments. Postpone / Move to another
  time frees the slot. "View as client" opens the client's bookings
  exactly as the client sees them (impersonation, audited).
- **Content** — profile text, viral pick + viral videos list, week/month
  engagement numbers, and real-time stats refresh (Instagram live fetch
  or manual owner entry, always labelled by source).
- **Slots** — pick a creator, pick a day, block/unblock the whole day,
  free/block a slot. Slots are per-creator (see above).
- **SMTP** — SMTP configuration screen (account sunmughan@gmail.com):
  host, port, user, sender, owner email, test recipient. The password
  field is used only for the test send tapped right after typing it and
  is never stored anywhere. Booking mail uses the SMTP_PASS function
  secret (see "SMTP email" below).
- **Campaigns** — every booking as a project with status, timeline,
  deliverables checklist, chat thread, mark delivered, post a new
  delivery date after a delay, rate the client view.
- **Creators** — creator documents (identity, UPI, payout, engagement),
  seed Kya Bro, Featured plans and purchases. "View as <name>" opens
  the creator's dashboard exactly as the creator sees it
  (impersonation, audited). Listing-fee paid / unpaid can be set here
  manually by the owner.

## Marketplace (multi-creator)

The app is a 4-tab shell: Browse, Campaigns, Chat, More — plus a 5th
Admin tab visible only to the Super Admin.

- **Browse creators** — search, category chips, ranked list, Featured
  cards first with the badge. Creators come from Firestore only; an
  empty collection shows an empty state, never invented creators.
- **Creator profile** — cover, bio, rating and reviews from real
  delivered campaigns, viral video, week/month engagement, services
  and packages, Book button, Call button (only when the owner set a
  phone), Follow button.
- **Booking** — same form as above, but for the chosen creator. The
  booking and its campaign are created in one Firestore transaction
  with the same id, so they never exist apart.
- **Pay by UPI (to the creator directly)** — the creator's own UPI ID
  from their creator document. The app builds a real `upi://pay` URI
  (amount to 2 decimals), draws a real QR from it, and opens the UPI
  app by deep link. Honest limit: plain UPI has no webhook, so there
  is no automatic success/failure signal. Status is initiated, then
  returned (user came back, result unknown), then awaiting creator
  confirmation. Only the creator confirming receipt in their dashboard
  (or the owner marking it paid in the Admin tab) flips the booking to
  paid. Razorpay stays the verified-status path: only a server-verified
  signature flips a booking to paid automatically. A UPI payment is
  never shown as successful until the creator confirms it.
- **Campaigns** — all client projects with status chips (In progress,
  Waiting on creator, Waiting on client, Delivered, Delayed). Display
  status is computed: anything past its delivery time that is not
  delivered shows Delayed. Detail shows the timeline, deliverables,
  rating (once, after delivery), and a Message creator button.
- **Chat** — one thread per campaign, client and creator. Sending
  writes a real message and an inbox notification for the other side.
  Threads are marked seen on open, which clears unread state.
- **Notifications (FCM, free tier)** — every inbox item carries
  `{screen, refId}`; tapping it opens the app straight to that
  screen. The `onNotificationCreated` Cloud Function pushes every new
  inbox item to all registered devices of the same role. Delay alerts:
  the hourly `checkCampaignDelays` function writes a delay alert the
  first time a campaign goes overdue, then a follow-up reminder every
  24h while it stays overdue. Posting a new delivery date clears the
  alert cycle.
- **Ranking (public)** — computed live from delivered campaigns only:
  completed bookings first, then average rating, then on-time rate.
  Featured never enters the score; it only buys a badge and browse
  position. Period filter: this month (30 days), this week (7 days),
  all time.
- **Featured (paid)** — owner-set plans in the admin app (name, days,
  price). Buying goes through the server: `createFeaturedOrder`
  prices from the Firestore plan, `verifyFeaturedPayment` verifies the
  Razorpay signature and only then sets `featuredUntil` on the creator
  document and records the purchase.

Collections: `creators`, `campaigns` (+ `messages` subcollection),
`notifications`, `devices` (FCM token registry, role client/creator),
`featuredPlans`, `featuredPurchases`. Rules in `firestore.rules`
cover all of them.

## Firestore is the source of truth (no hardcoded display content)

Widgets never contain display content. Every value on screen comes from
Firestore; a missing/empty document renders an honest TBD /
"updated by owner" state, never an invented number. After the owner
fills a value in the admin app, the public app shows it with no code
change.

```
content/profile            { displayName, creatorName, handle, city,
                             contentStyle, followersText, phone, email, bio }
content/viral              { title, videoUrl, note }
content/engagement         { weekViews, weekLikes, weekComments, weekShares,
                             monthViews, monthLikes, monthComments, monthShares }
content/stats              { followersCount, mediaCount, profileUrl, source,
                             updatedAt, lastError }
                             source: instagram_graph | manual
content/smtp               { host, port, user, from, ownerEmail, testRecipient }
                             NON-SECRET fields only. No password is ever stored here.
content/settings           { nextDayMultiplier, razorpayKeyId }
                             nextDayMultiplier: 1.25–1.30, default 1.25
                             razorpayKeyId: owner-entered in admin Payments tab;
                             booking app reads it from Firebase at runtime
viralPicks/<autoId>        { title, videoUrl, note, source, fetchedAt }
                             newest first; public app shows the top 3
plans/<planId>             { name, kind, basePrice, durationSeconds, storyCount }
                             kind: weekly | monthly | storyPack | video
                             basePrice null = TBD. Video durations: 30/45/60 only.
slots/<YYYY-MM-DD_HHmm>    { date, startTime, endTime, status, bookingId? }
                             status: free | held | booked | blocked
blockedDays/<YYYY-MM-DD>   { reason }
bookings/<autoId>          { name, purpose, type, storyCount?, durationSeconds?,
                             packageKind?, slotId, slotDate, slotStart, slotEnd,
                             deliveryDue, urgencyTier, multiplier, basePrice,
                             totalPrice?, paymentStatus, status, createdAt }
                             status: new | confirmed | done
                             paymentStatus: pending_payment | paid | failed
                             failed is set only by server signature
                             verification; a dismissed checkout stays
                             pending_payment so the booker can retry
                             razorpayOrderId, razorpayPaymentId,
                             razorpaySignature, paymentVerification?
                             emailStatus: sent_to_owner |
                             skipped_no_owner_email |
                             skipped_smtp_not_configured
```

Starter content: the admin Dashboard button writes profile identity and
settings only. Followers, phone, email, engagement numbers and prices
are deliberately NOT seeded, so the public app never shows an
unconfirmed number as fact. The owner fills them in the admin app (or
the stats refresh function writes real values).

## In-app booking calendar — visible occupancy (two guards)

- **UI guard:** the slot picker reads the live `slots` ledger for the
  chosen day plus `blockedDays`. Booked/blocked times render greyed and
  are not selectable (`onSelected: null`); a blocked day greys the whole
  day. Default day times are 09:00–18:00 hourly; a time with no slot
  document is treated as free until booked.
- **Server-side guard:** the booking write runs in a single Firestore
  transaction (`FirestoreService.bookSlotTransaction`): it re-reads the
  slot document inside the transaction and throws
  `Slot already booked` if the status is not `free`, even if the UI
  were bypassed. UI disabling alone is never the only guard.

## Calendar architecture — two layers, split on purpose

1. **Firestore slot ledger = shared availability (real time).** A slot
   is held/booked in Firestore first. This is what every booker sees,
   and it is what prevents double-booking. Free to run on Firestore's
   free tier at this scale; no server cost beyond Firebase itself.
2. **Device calendar = personal copy (free, no server cost).** After a
   booking is saved, the booker can tap "Add to my phone calendar".
   That writes one event to the phone's own calendar — Android Calendar
   Provider / iOS EventKit via `device_calendar`, after permission.
   It is a personal reminder only: it does NOT block the slot for other
   bookers and is never read back as availability.

So the answer to "can the phone's own calendar be used in real time to
keep it totally free": the phone calendar is free and is used, but it
cannot be the shared real-time availability — only the Firestore ledger
can, because one phone's calendar is invisible to other bookers.

## Urgency / priority pricing (precedence order, never ambiguous)

Multipliers apply to the owner-set base price. T = hours from booking
order to required delivery.

| # | Condition | Tier | Multiplier |
|---|---|---|---|
| 1 | T <= 12h | Within 12 hours (shoot + ready) | 2.0x (wins over everything, even next calendar day) |
| 2 | T <= 24h | Within 24 hours | 1.5x |
| 3 | Delivery date = next calendar day after order date | Next day delivery | Admin-set 1.25x–1.30x (default 1.25x) |
| 4 | Otherwise | Normal | 1.0x (covers 2+ calendar days out, including within 3 days and longer) |

Shown transparently at booking time: tier name, multiplier, and the
formula `base price x multiplier = total`. While the base price is
unset, the multiplier and formula are shown and the total reads
"TBD until a base price is set" — a base price is never invented to
make the math look complete. Logic lives in `lib/urgency.dart` and is
unit-tested in `test/urgency_test.dart` (6 tests, all passing).

Separate from the delivery tiers above: an **urgent booking** is when
a public user takes a slot that is already booked. It costs **3X the
base price** (`urgentMultiplier = 3.0`, `test/roles_test.dart`), the
existing booking moves to postponed, and the displaced client is
notified. A booked slot the booker does NOT mark urgent stays blocked
("already booked").

## Razorpay — full flow, key ID from Firebase, secret server-side only

Flow: booker taps "Pay now" -> the app asks the `createRazorpayOrder`
Worker endpoint for a server-side order -> checkout opens with that
order id -> on success the app asks the `verifyRazorpayPayment`
endpoint to verify the signature -> only a server-verified payment
flips `paymentStatus` to `paid`; a failed verification flips it to
`failed`; a dismissed checkout stays `pending_payment` so the booker
can retry. A payment is never marked paid from the client alone. The
Cloudflare Worker (`worker/`, free tier) is the live server path; the
Cloud Functions callables in `functions/index.js` are the dormant
mirror for the same checks.

Key storage, exactly as the owner confirmed it:

- **Key ID:** entered in the admin app Payments tab, saved into the
  `content/settings` Firestore document, and read by the booking app
  from Firebase at runtime. No rebuild is needed after changing it.
  The Key ID is a publishable checkout identifier, not a secret.
- **Secret:** NEVER in the repo, NEVER in Firestore, NEVER in the app. It lives only as the `RAZORPAY_SECRET` Worker secret (and, for
  the dormant functions mirror, as a Cloud Functions secret), used
  server-side for order creation and signature verification:
  `firebase functions:secrets:set RAZORPAY_SECRET`, then deploy.
  **If the secret is not set, the listing fee and Featured orders
  fail with a clear "not configured" error — the secret is never
  invented or faked.**
- **Profile-listing fee:** the owner sets the fee (INR) in the admin
  Plans tab (`content/settings.listingFeeInr`, 0 = no fee). The creator
  pays it once from their dashboard: the app asks the Worker
  `createListingFeeOrder` (fee read server-side from settings, never
  from the client) -> Razorpay checkout to the platform account ->
  `verifyListingFeePayment` checks the HMAC signature server-side ->
  only then `creators/<uid>.listingPaid = true` and a receipt is
  written to `listingFees`. The rules forbid the client from writing
  `listingPaid` itself.
- **Fallback:** if Cloud Functions are not deployed yet, checkout opens
  directly with the Firebase key ID (or the build-time
  `--dart-define=RAZORPAY_KEY_ID=...` fallback) and the booking stays
  `pending_payment` with the payment ids recorded, so the owner can
  confirm it manually in the admin app. With no key anywhere, checkout
  is skipped gracefully and the booking saves as `pending_payment`.

## SMTP email — full implementation, account sunmughan@gmail.com

No SMTP credential is embedded in the app (that would leak it to every
install). `functions/index.js` is the complete server sender:

- **Booking mail:** the `onBookingCreated` trigger fires on every new
  booking document and emails the owner address from the admin SMTP
  tab, using the stored host/port/user/sender plus the SMTP_PASS
  function secret. Booking mail goes ONLY to the owner email, never to
  the test recipient. If SMTP is not configured, the booking is
  annotated (`emailStatus: skipped_smtp_not_configured`) and the mail
  is skipped, never faked as sent.
- **Test mail:** the admin SMTP tab's "Send test mail" button sends a
  test mail ONLY to the test recipient (default sunmughan@gmail.com).
  A password typed in that screen is used for that one test send only
  and is never stored anywhere; with the field empty, the function
  uses the stored config plus the SMTP_PASS secret.
- Set the secret with `firebase functions:secrets:set SMTP_PASS`, then
  `firebase deploy --only functions`.

## Real-time tracking — stats pipeline, honest about Instagram limits

- **Connect Instagram (no token to copy):** the admin Content tab has
  a "Connect Instagram" button. The creator taps it, logs in with the
  @_kya_bro_ Instagram account in the browser, and approves. The
  browser hands the auth code straight to the server callback
  (`instagramOAuthCallback`), which exchanges it server-side (code ->
  short-lived token -> long-lived token, ~60 days) and stores the
  token where only the server can read it: the
  `adminSecrets/instagram` Firestore document, which firestore.rules
  deny to ALL clients. The admin app reads only the token-free status
  document (`content/instagramConnection`: connected flag, username,
  IG user id, expiry) — the token never appears in either app, the
  repo, or chat, and the creator never sees, copies, or pastes one.
- **Admin refresh:** the Content tab's "Refresh from Instagram" button
  calls the `refreshCreatorStats` function, which uses the connected
  token to read followers/media counts from the Instagram Graph API
  and writes them to `content/stats` with source `instagram_graph`
  and an update time. Before expiry (within 7 days) the server
  refreshes the token itself with the Meta App Secret — no re-login.
  If the token is dead (expired/revoked), refresh marks the
  connection `needs_reconnect` and the admin card asks the creator to
  connect again; no stale numbers are shown as live.
- **Without a connection** the function returns `needs_token` and
  writes no numbers. On API failure it records only the error note.
  Numbers are never guessed, and automated unauthenticated scraping
  is not used: Instagram blocks it and it would violate platform
  terms. The old hand-set `INSTAGRAM_ACCESS_TOKEN` function secret
  still works as a fallback, but the connect button replaces it.
- **Manual entry:** the owner can also type a follower count in the
  admin app; it is stored with source `manual`, and the public app
  labels it "Set by owner" so a manual number is never presented as a
  live platform number.
- **Viral videos:** the admin Content tab maintains the `viralPicks`
  list (newest first); the public app shows the top 3. Week/month
  engagement numbers are owner-entered in the admin app until an
  insights-permitted token makes an automated fetch possible; until
  then they stay empty rather than estimated.

### Connect Instagram — one-time owner setup (do once, then the creator just taps Connect)

The creator's step is only "tap Connect, log in, approve". The setup
below is the owner's (sunmughan's) one-time work, and it is the only
part that needs any technical step:

1. Create a Meta developer app at developers.facebook.com and add the
   Instagram product. Note the App ID (a public identifier, not a
   secret) and the App Secret.
2. The @_kya_bro_ Instagram account must be a professional
   (Business/Creator) account linked to a Facebook Page (Page
   Settings). Add the creator as a tester on the Meta app: in
   Development mode only app-role users (admin/developer/tester) can
   log in and grant permissions, so no App Review is needed for this
   single-owner connection. For any wider public use, App Review for
   `instagram_basic` (and `instagram_manage_insights` if media
   insights are ever added) would be required — not needed here.
3. Deploy functions, then find the callback URL:
   `firebase functions:list` (the `instagramOAuthCallback` URL). Paste
   that URL into the Meta app as a Valid OAuth Redirect URI, and
   paste the same URL plus the App ID into the admin app's Instagram
   setup fields (Content tab, shown until setup is complete).
4. Set the secret (typed by you in your own terminal, never in chat):
   `firebase functions:secrets:set META_APP_SECRET`
   then `firebase deploy --only functions`.
5. In the admin app, the creator taps "Connect Instagram", logs in,
   and approves the `instagram_basic` + `pages_show_list` permissions
   (read account info/media and list the linked Page). The admin card
   then shows "Connected as @username • Token valid until <date>".
   Disconnect is a button in the same card; it deletes the server-held
   token immediately.

What is true and what is not: the token lasts ~60 days and refreshes
itself server-side, but Meta gives no permanent token — if the
creator changes their Instagram password, revokes the app, or
unlinks the Page, the connection dies and must be re-connected with
one tap. The token is never stored in a document any app can read;
if Firebase Auth is later added, the `content/*` write rules should
be tightened as the existing security note describes.

## Creator registration — public app (added 12 Dec 2026)

Anyone can browse and book without signing in. Creators sign in from
More → Creator account (or Browse → "Join as a creator") and manage
their own profile from inside the public app.

- **Login options:** Phone OTP, email + verification, Sign in with
  Google, Continue with Facebook. Instagram connects after the
  profile exists, from the creator dashboard.
- **Registration form:** name, desired username (unique — claimed in
  the `usernames` collection inside the same transaction that saves
  the profile, and refused by firestore.rules when taken), mobile
  number, WhatsApp number, Instagram handle, YouTube, Facebook, other
  social media, portfolio link / website, monthly average views
  (preset range chips plus a free input). City and category are
  optional. The profile is stored in `creators/<firebase-uid>` with
  verification flags for phone, email and Instagram.
- **Creator dashboard:** after login, one screen shows ALL the
  creator's bookings from the same `bookings` collection the public
  booking flow writes — upcoming and past, with the status and payment
  status of each. Tapping a booking opens its campaign detail. The
  dashboard also holds Edit profile, Connect Instagram, Refresh
  Instagram stats, Connect Facebook Page, Refresh Facebook stats,
  Connect YouTube, and the email-verification resend / re-check
  actions. Below that, a "Growth, last 30 days" section shows each
  platform's totals with 30-day growth and the last 7 days as daily
  rows (followers/views per day for Meta, views + net subscribers per
  day for YouTube).
- **Public creator profile:** the profile screen shows verified
  analytics live, per platform, each with a green "Verified via Meta"
  / "Verified via YouTube" badge — Instagram: followers + 30-day
  growth, monthly views, reach, profile views, and likes / comments /
  saves / shares / plays summed over the latest 25 posts; Facebook
  Page: followers + growth, views, reach, profile views, and likes /
  comments / shares / reactions over the latest 25 posts; YouTube:
  subscribers + net growth, total views, 30-day views, watch time,
  likes / comments / shares, and added to playlists. A typed number
  is shown only with an amber "Self-reported, unverified" badge,
  never as verified. Metrics a platform does not expose are named
  on the profile, not faked: Facebook has no saves metric, YouTube
  has no saves count (see the table below).
- **How Instagram monthly views are fetched:** a typed handle alone
  cannot fetch anything. The creator taps Connect Instagram, logs in
  on Meta in the browser, and grants `instagram_basic` +
  `instagram_manage_insights`. The Worker callback exchanges the code
  server-side, resolves the creator's Instagram Business/Creator
  account through their linked Facebook Page, and stores the
  long-lived token in `creatorInstagramTokens/<uid>` (rules deny ALL
  client access). Refresh calls
  `/{ig-user-id}/insights?metric=reach,impressions,profile_views,follower_count&period=day`
  for the last 30 days and stores the impressions sum as monthly
  views (impressions are Meta's closest metric to "views"), the reach
  sum, the profile-views sum, and a daily series for growth (follower
  growth = last day minus first day). It then lists the latest 25
  media and sums each post's insights (`likes, comments, saved,
  shares, video_views, plays`) — the Graph API has NO account-level
  likes/comments/saves/shares, so per-media sums are the only honest
  source. Insights data lags 24–48h behind live.
- **How Facebook Page stats are fetched:** the creator taps Connect
  Facebook Page, logs in on Meta, and grants `pages_show_list` +
  `pages_read_engagement` + `read_insights`. The Worker callback
  exchanges the code server-side, lists the creator's Pages, and
  stores the first Page's access token in
  `creatorFacebookTokens/<uid>` (rules deny ALL client access; a Page
  token minted from a long-lived user token does not expire).
  Refresh calls `/{page-id}/insights` with
  `page_media_view, page_total_media_view_unique, page_follows,
  page_views_total, page_post_engagements` (`period=day`, last 30
  days) and `/{page-id}/posts` for the latest 25 posts, summing
  likes/comments/reactions/shares from the post objects. Old metric
  names are dead: `page_impressions` and `page_fans` were deprecated
  in Nov 2025, reach metrics in Jun 2026 — the code uses the current
  names. Insights exist only on Pages with 100+ likes, and need a
  token from a person who can ANALYZE the Page.
- **How YouTube stats are fetched:** Sign in with Google requests
  the `youtube.readonly` scope plus `yt-analytics.readonly`
  (reports.query needs both); the app then calls YouTube Data API v3
  `channels?part=snippet,statistics&mine=true` with the creator's own
  OAuth access token (no API key, no server) and stores subscriber
  count + total views, then YouTube Analytics API v2
  `reports?ids=channel==MINE&metrics=views,estimatedMinutesWatched,likes,comments,shares,subscribersGained,subscribersLost,videosAddedToPlaylists,averageViewDuration&dimensions=day`
  for the last 30 days (ending yesterday — Analytics lags ~1–2 days)
  and stores the totals + daily series. Each reports.query call costs
  1 quota unit from the same free 10,000/day pool.

### Verified metrics per platform — what is live, what is not

| Requested metric | Instagram | Facebook Page | YouTube |
| --- | --- | --- | --- |
| Followers / subscribers | Live (profile + daily series) | Live (`page_follows` daily) | Live (channel + gained/lost) |
| Follower / subscriber growth (30d) | Live (last − first day) | Live (last − first day) | Live (gained − lost) |
| Views (30d) | Live (impressions sum) | Live (`page_media_view`) | Live (`views`) |
| Reach (30d) | Live | Live (`page_total_media_view_unique`) | Not exposed (no reach metric) |
| Likes | Live (latest 25 posts) | Live (latest 25 posts) | Live (30d) |
| Comments | Live (latest 25 posts) | Live (latest 25 posts) | Live (30d) |
| Shares / reshares | Live (latest 25 posts) | Live (latest 25 posts) | Live (30d) |
| Saves | Live (latest 25 posts) | **Not exposed by Facebook** — no saves metric exists in the Graph API | **No saves count on YouTube** — `videosAddedToPlaylists` shown instead |
| Reactions | Not a separate Instagram metric | Live (latest 25 posts) | Not a YouTube metric (likes only) |
| Watch time | Not an Instagram metric | Not a Facebook metric | Live (`estimatedMinutesWatched`) |
| Plays | Live (reels/video, latest 25 posts) | In views (`page_media_view`) | Same as views |

All calls are free: Meta Graph API has no per-call charge, YouTube
Data + Analytics APIs share the free 10,000 units/day quota. The
gates are permissions and App Review, not money.

### Phone OTP — read this before promising it to creators

Firebase sends real SMS codes only on the Blaze (paid) plan since
September 2024. On the free Spark plan this project stays on,
`verifyPhoneNumber` throws for real numbers (test numbers only); the
first 10 SMS/day are free only on Blaze, at about $0.07 per SMS to
India after that. The code is fully implemented and the app says so
plainly on the phone card — but until the owner enables billing
(which he has forbidden), phone OTP will not deliver a code. Email,
Google and Facebook registration work free on Spark today and are
the working path. Do not enable Blaze to fix this without the
owner's explicit order.

### Meta + Google setup the owner must still do (browser steps)

The code is done; these console steps need the owner's signed-in
sessions (a generic agent cannot do them — see the delivery report
for the exact browser-task brief):

1. **Meta app** (developers.facebook.com, signed in as Sunmughan
   Swamy): create the app (type Business), add the Instagram
   product, and set the Valid OAuth Redirect URI to
   `https://kya-bro-backend.kya-bro.workers.dev/instagramOAuthCallback`.
   Copy the App ID into `content/settings` → `metaAppId`, and the
   callback URL into `instagramCallbackUrl`. Set `META_APP_SECRET`
   as a Worker secret (`wrangler secret put META_APP_SECRET`) and
   redeploy the Worker (the per-creator endpoints are new code).
   Permissions the app requests: `instagram_basic`,
   `instagram_manage_insights`, `pages_show_list`, plus
   `pages_read_engagement` and `read_insights` for the Facebook Page
   connect, plus `public_profile` and `email` for Facebook login.
2. **App Review gate (the real cost — time, not money):** Meta Graph
   API calls are free, no per-call charge. But Standard Access covers
   only accounts owned by people with a role on the app. Serving
   creators the app does not own needs Advanced Access: App Review
   for `instagram_basic`, `instagram_manage_insights` and
   `read_insights` (screencast per permission) plus business
   verification of Codeair. Until that passes, only testers added on
   the Meta app can connect Instagram or a Facebook Page.
   The app shows this honestly on the dashboard.
3. **Google OAuth client** (console.cloud.google.com, signed in as
   sunmughan@gmail.com, project `kya-bro-booking`): enable YouTube
   Data API v3 AND YouTube Analytics API, create an OAuth client
   (Web application), and copy its client ID into
   `content/settings` → `googleWebClientId`. The app requests the
   `youtube.readonly` + `yt-analytics.readonly` scopes.
   Default quota is 10,000 units/day per project, free, resetting at
   midnight Pacific Time; `channels.list` costs 1 unit, each Analytics
   `reports.query` costs 1 unit. The Android OAuth client also needs
   the app's SHA-1 fingerprint (the CI debug key changes per build —
   register each build's fingerprint, as with the Firebase
   fingerprints). Facebook login also needs the key hash registered
   in the Meta app (App Settings → Basic → Android).
4. **Deploy:** redeploy the Worker (`wrangler deploy` from `worker/`,
   or via the Cloudflare connector) and publish the updated
   `firestore.rules` (`firebase deploy --only firestore:rules`).
   The v1 `getInstagramConnectUrl` change (insights scope +
   per-creator pending state) is deploy-ready for whenever the
   Cloud Functions deploy unblocks.

## Firebase app status — project exists, deploy pending owner sign-in

The Firebase project **kya-bro-booking** exists: `google-services.json`
and `GoogleService-Info.plist` are saved in
`~/workspace/kya-bro-firebase-config` (package
`tech.codeair.kya_bro_booking`), and `.firebaserc` already points at
it. What is still missing is the deploy itself: the agent has no
Google sign-in and must not ask for one, so no `firebase deploy` has
run yet. Everything else is ready: the full collection/document
layout above, `firestore.rules`, `firestore.indexes.json`,
`firebase.json`, the Cloud Functions in `functions/` (with
`functions/package.json`), and the admin + public code paths.

**Exact steps the user must do (owner steps, in order):**

1. Sign in to Google/Firebase yourself (`firebase login`). The project
   already exists, so no new project is needed. Add an Android app
   (package `tech.codeair.kya_bro_booking`) and an iOS app (bundle id
   `tech.codeair.kyaBroBooking`) if not already added.
2. Create a Firestore database and deploy the rules + indexes:
   `firebase deploy --only firestore`.
3. Run `flutterfire configure` (or copy the real values) and pass them
   as `--dart-define` values, or replace the placeholder
   `FirebaseOptions` in `lib/main.dart` with
   the generated `firebase_options.dart`. Do NOT commit real keys to
   this public repo — use `--dart-define` at build time. CI does the
   same from GitHub secrets (see "Android build" / workflows):
   `FIREBASE_API_KEY`, `FIREBASE_APP_ID`, `FIREBASE_PROJECT_ID`,
   `FIREBASE_MESSAGING_SENDER_ID`, `FIREBASE_STORAGE_BUCKET`.
4. Deploy the functions and set the secrets (secret values are typed
   by you in your own terminal, never shared in chat):
   `firebase functions:secrets:set RAZORPAY_SECRET`
   `firebase functions:secrets:set SMTP_PASS`
   `firebase functions:secrets:set META_APP_SECRET` (Instagram connect)
   then `firebase deploy --only functions`. The old
   `INSTAGRAM_ACCESS_TOKEN` secret still works as a fallback but is no
   longer the way to connect — use the Connect Instagram button (see
   "Connect Instagram" above). The functions also include the
   marketplace triggers: `onNotificationCreated` (FCM push),
   `createFeaturedOrder` / `verifyFeaturedPayment` (Featured purchase),
   `verifyListingFeePayment` (listing-fee verify mirror — the app calls
   the Worker today), `checkCampaignDelays` (hourly delay alerts +
   reminders), and the booking notification writes in
   `onBookingCreated`.
5. In the admin section, tap "Load starter profile content", then fill
   engagement numbers and plan prices; enter the Razorpay Key ID in
   the Payments tab; fill the SMTP screen (account
   sunmughan@gmail.com) and send a test mail. The public app then
   shows real content with no code change.
6. Build: CI builds Android APK/AAB on every push to main and iOS
   unsigned .app bundles on the macOS runner (see below). Or build
   locally with the commands under "Android build".

Until step 3 is done, the apps run but show the honest
"Firebase is not connected yet" banner and TBD/empty states, and
booking attempts explain the missing step instead of failing silently.
Live Firestore reads/writes cannot work before that step — that is the
one part of "fully functional" that is blocked on the console step,
and it is stated here plainly rather than claimed as working.

Security note: `firestore.rules` enforces roles server-side — Super
Admin is the `config/superAdmins` allowlist doc only; creators see
only their own docs and bookings; public users cannot reach admin
collections; `listingPaid`, rating aggregates and Featured state are
server-written only. Create the `config/superAdmins` doc in the
Firebase console with the owner's uid before distributing the app,
or nobody can open the Admin tab. The Admin tab is the Super Admin
section of the same app — there is no separate admin APK to
distribute.

## iOS build code (CI macOS runner — unsigned .app, NOT a signed IPA)

`.github/workflows/ios.yml` builds the single app on `macos-latest` with
`flutter build ios --release --no-codesign` and uploads the unsigned
`.app` bundle as an artifact. An unsigned .app is NOT installable on a
real device as-is. To distribute:

1. On a Mac with Xcode: `cd kya-bro-booking && flutter build ipa`
   (the single app). Create the iOS app in Firebase first (step 1 above)
   and add the real `GoogleService-Info.plist`.
2. EventKit permission keys are already in `ios/Runner/Info.plist`:
   `NSCalendarsUsageDescription` and
   `NSCalendarsFullAccessUsageDescription` (plus reminders key).
   Calendar writes go through EventKit via `device_calendar`.
3. Signing: set the development team / bundle id in Xcode, or pass
   `--export-options-plist` for distribution. No store publish is done
   without a separate order. No signing certificate or provisioning
   profile lives in this repo.

## Android build

```
export JAVA_HOME=~/workspace/tools/jdk17 ANDROID_HOME=~/workspace/android-sdk
flutter build apk            # the single app, lib/main.dart
flutter build appbundle      # AAB, if needed for Play
flutter test                 # urgency + tier + roles tests
```

## Placeholders — complete list (nothing else is placeholder)

- Firebase config values (placeholders until the console step above).
- Razorpay Key ID (unset until the owner enters it in the admin
  Payments tab; build-time `--dart-define` is only a fallback).
- Razorpay secret, SMTP password, Meta App Secret (function secrets
  only, set by the owner via the Firebase CLI, never in this repo).
  The Instagram token itself is never in this repo at all: it is
  created by the Connect Instagram button and held server-side only.
- All plan base prices (TBD until the owner sets them in the admin app).
- All engagement numbers, creator stats and viral picks (empty until
  the owner sets them or the stats function refreshes real values).
- Himanshu's email and phone (empty until the owner fills a real
  address/number in the admin app; the starter seed no longer writes
  any phone, email or follower figure).
- The direct-call number shown comes from the Firestore profile
  document only when the owner has set it.

Video durations are 30 / 45 / 60 seconds only, everywhere. No WhatsApp
integration. No store publish has been done.

---

## Author

**Sunmughan Swamy** — Founder and CEO, [Codeair Software Solutions](https://codeair.tech)

GitHub: https://github.com/sunmughan
