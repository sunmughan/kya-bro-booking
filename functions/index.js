// Cloud Functions for the Kya Bro booking app (1st gen, v1 API).
//
// WHY 1st GEN: the free Spark plan cannot deploy 2nd-gen functions.
// These 8 functions use only Google services (Firestore, FCM, Gmail
// SMTP) plus HMAC-SHA256 signature checks, so they run on Spark with
// zero billing. The 4 non-Google functions (Razorpay order creation,
// Featured order creation, Instagram OAuth callback, creator stats
// refresh) live in the Cloudflare Worker instead — see worker/.
// The Instagram connect URL builder + disconnect stay here: they only
// touch Firestore, and the worker callback checks the pendingState
// this file writes.
//
// SECRET RULES — read before touching this file:
// - v1 has no defineSecret. Secrets are read from process.env, which
//   `firebase functions:secrets:set` populates at runtime for 1st-gen
//   functions too. Set them first:
//     firebase functions:secrets:set RAZORPAY_SECRET
//     firebase functions:secrets:set SMTP_PASS
//   A secret value is never written to Firestore, the repo, or either
//   app, and never logged.
// - The Razorpay KEY ID is NOT a secret and NOT stored here: the owner
//   enters it in the admin app's Payments tab, it is saved in the
//   `content/settings` Firestore document, and both this file and the
//   booking app read it from Firebase at runtime.
// - SMTP: host/port/user/sender/owner-email/test-recipient come from the
//   `content/smtp` Firestore document (admin SMTP tab). The SMTP password
//   lives ONLY as the SMTP_PASS secret, except for a test send where the
//   owner may pass a password for that one send only (never stored,
//   never logged).
// - The SMTP account is sunmughan@gmail.com. Test mail goes ONLY to the
//   test recipient (default sunmughan@gmail.com). Booking mail goes ONLY
//   to the owner email, never to the test recipient.
//
// Deploy (owner, needs their Google sign-in — see README "Owner steps"):
//   firebase deploy --only functions
// Runtime: nodejs22 (nodejs20 was decommissioned 2026-10-30; 22 is the
// last runtime 1st-gen functions support).

const {initializeApp} = require('firebase-admin/app');
const {getFirestore, FieldValue} = require('firebase-admin/firestore');
const {getMessaging} = require('firebase-admin/messaging');
const functions = require('firebase-functions/v1');
const crypto = require('crypto');
const nodemailer = require('nodemailer');

initializeApp();
const db = getFirestore();

// Secrets via process.env (see header). Undefined until set with
// `firebase functions:secrets:set`; the verifiers below fail closed
// with a clear error when a needed secret is missing.
const razorpaySecret = () => process.env.RAZORPAY_SECRET || '';
const smtpPass = () => process.env.SMTP_PASS || '';

const GRAPH_VERSION = 'v21.0';
const INSTAGRAM_SCOPES =
  'instagram_basic,instagram_manage_insights,pages_show_list';

const TEST_RECIPIENT_FALLBACK = 'sunmughan@gmail.com';

async function getSettings() {
  const d = await db.collection('content').doc('settings').get();
  return d.data() || {};
}

async function getSmtpConfig() {
  const d = await db.collection('content').doc('smtp').get();
  return d.data() || {};
}

function mailTransport({host, port, user, pass, from}) {
  return nodemailer.createTransport({
    host,
    port: Number(port) || 587,
    secure: Number(port) === 465,
    auth: {user, pass},
    from,
  });
}

async function setInstagramStatus(data) {
  await db
    .collection('content')
    .doc('instagramConnection')
    .set(data, {merge: true});
}

// ---------------- Razorpay: server-side signature verification ----------------
// Only a verified signature flips paymentStatus to 'paid'. A failed check
// flips it to 'failed'. Nothing on the client can mark a payment paid.
exports.verifyRazorpayPayment = functions.https.onCall(async (data) => {
  const {bookingId, paymentId, orderId, signature} = data || {};
  if (!bookingId || !paymentId || !orderId || !signature) {
    throw new functions.https.HttpsError(
      'invalid-argument',
      'bookingId, paymentId, orderId and signature are all required.',
    );
  }
  if (!razorpaySecret()) {
    throw new functions.https.HttpsError(
      'failed-precondition',
      'Razorpay secret is not configured on the server.',
    );
  }
  const expected = crypto
    .createHmac('sha256', razorpaySecret())
    .update(`${orderId}|${paymentId}`)
    .digest('hex');
  let verified = false;
  try {
    verified = crypto.timingSafeEqual(
      Buffer.from(expected),
      Buffer.from(signature),
    );
  } catch (_) {
    verified = false;
  }
  await db.collection('bookings').doc(bookingId).update({
    razorpayPaymentId: paymentId,
    razorpayOrderId: orderId,
    razorpaySignature: signature,
    paymentStatus: verified ? 'paid' : 'failed',
    paymentVerification: verified ? 'server_verified' : 'server_rejected',
  });
  return {verified};
});

// ---------------- Booking notification mail (server trigger) ----------------
// Fires on booking creation. Sends ONLY to the owner email from the SMTP
// config doc, never to the test recipient, never a fake "sent" claim: if
// SMTP is not configured, the booking is annotated and the mail is skipped.
exports.onBookingCreated = functions.firestore
  .document('bookings/{bookingId}')
  .onCreate(async (snap, context) => {
    const booking = snap.data();
    const bookingId = context.params.bookingId;
    // Inbox items first: the creator sees "New booking", the client sees
    // "Booking confirmed". The onNotificationCreated trigger below pushes
    // both. Written even when email is skipped, so the inbox never
    // depends on SMTP being configured.
    const who = booking.name || 'A client';
    const what = `${booking.type || 'Booking'}${booking.durationSeconds ? ` (${booking.durationSeconds}s)` : ''}${booking.storyCount ? ` x ${booking.storyCount}` : ''}`;
    const when = `${booking.slotDate || ''} ${booking.slotStart || ''}`.trim();
    try {
      await db.collection('notifications').add({
        title: 'New booking',
        body: `${who} booked ${what}${when ? ` for ${when}` : ''}.`,
        screen: 'campaign',
        refId: bookingId,
        role: 'creator',
        uid: booking.creatorId,
        read: false,
        createdAt: FieldValue.serverTimestamp(),
      });
      await db.collection('notifications').add({
        title: 'Booking confirmed',
        body: `Your ${what} booking is saved${when ? ` for ${when}` : ''}.`,
        screen: 'campaign',
        refId: bookingId,
        role: 'client',
        ...(booking.clientUid ? {uid: booking.clientUid} : {}),
        read: false,
        createdAt: FieldValue.serverTimestamp(),
      });
    } catch (e) {
      console.error('booking notification write failed', e);
    }
    const smtp = await getSmtpConfig();
    const ownerEmail = (smtp.ownerEmail || '').trim();
    if (!ownerEmail) {
      await db.collection('bookings').doc(bookingId).update({
        emailStatus: 'skipped_no_owner_email',
      });
      return;
    }
    if (!smtp.host || !smtp.user || !smtpPass()) {
      await db.collection('bookings').doc(bookingId).update({
        emailStatus: 'skipped_smtp_not_configured',
      });
      return;
    }
    const transporter = mailTransport({
      host: smtp.host,
      port: smtp.port,
      user: smtp.user,
      pass: smtpPass(),
      from: smtp.from || smtp.user,
    });
    const total =
      booking.totalPrice == null ? 'TBD (owner sets the price)' : booking.totalPrice;
    await transporter.sendMail({
      from: smtp.from || smtp.user,
      to: ownerEmail,
      subject: `New Kya Bro booking: ${booking.type || ''} — ${booking.slotDate || ''} ${booking.slotStart || ''}`,
      text: [
        `New booking ${bookingId}`,
        `Name: ${booking.name || ''}`,
        `Business / purpose: ${booking.purpose || ''}`,
        `Type: ${booking.type || ''}${booking.durationSeconds ? ` (${booking.durationSeconds}s)` : ''}${booking.storyCount ? ` x ${booking.storyCount}` : ''}`,
        `Package: ${booking.packageKind || 'none'}`,
        `Slot: ${booking.slotDate || ''} ${booking.slotStart || ''} - ${booking.slotEnd || ''}`,
        `Delivery needed by: ${booking.deliveryDue || ''}`,
        `Urgency: ${booking.urgencyTier || ''} (x${booking.multiplier || ''})`,
        `Base price: ${booking.basePrice == null ? 'TBD' : booking.basePrice}`,
        `Total: ${total}`,
        `Payment status: ${booking.paymentStatus || 'pending_payment'}`,
        '',
        'Confirm or update this booking in the Kya Bro admin app.',
      ].join('\n'),
    });
    await db.collection('bookings').doc(bookingId).update({
      emailStatus: 'sent_to_owner',
    });
  });

// ---------------- SMTP test mail (admin app button) ----------------
// Sends a TEST mail only, to the test recipient. With transient SMTP
// credentials in the request body, those are used for this one send and
// are never stored or logged. Otherwise the stored config + SMTP_PASS
// secret are used.
exports.sendTestMail = functions.https.onCall(async (data) => {
  const smtp = await getSmtpConfig();
  const t = (data && data.smtp) || {};
  const host = t.host || smtp.host;
  const port = t.port || smtp.port || 587;
  const user = t.user || smtp.user;
  const from = t.from || smtp.from || user;
  // Transient password wins for this send only; otherwise the secret.
  // The password value is never logged and never written anywhere.
  const pass = t.pass || smtpPass();
  const to = t.to || smtp.testRecipient || TEST_RECIPIENT_FALLBACK;
  if (!host || !user || !pass) {
    throw new functions.https.HttpsError(
      'failed-precondition',
      'SMTP is not configured: set host/user in the admin SMTP tab and either type a password for this test or set the SMTP_PASS function secret.',
    );
  }
  const transporter = mailTransport({host, port, user, pass, from});
  await transporter.sendMail({
    from,
    to,
    subject: 'Kya Bro SMTP test mail',
    text: 'This is a test mail from the Kya Bro admin app SMTP settings. If you received this, SMTP is working. Booking notification mail goes to the owner email, not to this test address.',
  });
  return {sent: true, to};
});

// ---------------- Instagram connect (no token ever copied) ----------------
// This file only builds the official Facebook OAuth login URL. The
// creator logs in + approves in the browser; Meta redirects to the
// Cloudflare Worker callback, which exchanges the code server-side and
// stores the long-lived token in adminSecrets/instagram (Admin SDK
// only; clients cannot read it — see firestore.rules). The status
// document content/instagramConnection holds only
// connected/username/igUserId/expiry, never a token, so the admin app
// can show state honestly.
// Prerequisites the owner must do once (see README "Connect Instagram"):
// a Meta developer app with the Instagram product, the @_kya_bro_
// Instagram professional account linked to a Facebook Page, the creator
// added as a tester on the Meta app, and the callback URL registered as
// a Valid OAuth Redirect URI.

// Builds the official Facebook OAuth login URL. The Meta App ID is a
// public identifier (not a secret) and the callback URL is the deployed
// worker URL — both owner-entered once in the admin Instagram setup.
// With [data.creatorUid] the URL is for one creator's connect: the
// pending state is stored in instagramPendingStates/{state} with the
// creator uid, and the Worker callback stores that creator's token
// server-side. Without it, the legacy owner flow is used (pendingState
// in content/instagramConnection).
exports.getInstagramConnectUrl = functions.https.onCall(async (data) => {
  const settings = await getSettings();
  const appId = (settings.metaAppId || '').trim();
  const callbackUrl = (settings.instagramCallbackUrl || '').trim();
  if (!appId || !callbackUrl) {
    throw new functions.https.HttpsError(
      'failed-precondition',
      'Instagram setup is incomplete: enter the Meta App ID and the instagramOAuthCallback function URL in the admin app Instagram setup first (see README "Connect Instagram").',
    );
  }
  // CSRF state: random, stored server-side in the status doc, checked
  // by the callback. It is not a token and grants nothing on its own.
  const state = crypto.randomBytes(16).toString('hex');
  const creatorUid = (data && data.creatorUid) || null;
  if (creatorUid) {
    await db
      .collection('instagramPendingStates')
      .doc(state)
      .set({creatorUid, createdAt: FieldValue.serverTimestamp()});
  } else {
    await setInstagramStatus({pendingState: state});
  }
  const params = new URLSearchParams({
    client_id: appId,
    redirect_uri: callbackUrl,
    scope: INSTAGRAM_SCOPES,
    response_type: 'code',
    state,
  });
  return {
    url: `https://www.facebook.com/${GRAPH_VERSION}/dialog/oauth?${params.toString()}`,
  };
});

// Disconnect: deletes the server-held token and marks the connection
// disconnected. The token never passes through the app.
exports.disconnectInstagram = functions.https.onCall(async () => {
  await db.collection('adminSecrets').doc('instagram').delete();
  await setInstagramStatus({
    connected: false,
    needsReconnect: false,
    lastError: null,
    pendingState: null,
    disconnectedAt: new Date().toISOString(),
  });
  return {disconnected: true};
});

// ---------------- FCM push on every inbox item ----------------
// Any notification document (written by the apps or by other triggers)
// is pushed to every registered device of the same role. The data
// payload {screen, refId} is the deep-link target: tapping the push
// opens the app straight to that screen. The inbox document is the
// source of truth; a failed push never deletes or rewrites it.
exports.onNotificationCreated = functions.firestore
  .document('notifications/{notificationId}')
  .onCreate(async (snap) => {
    const n = snap.data();
    const role = (n.role || 'client') === 'creator' ? 'creator' : 'client';
    const tokensSnap = await db
      .collection('devices')
      .where('role', '==', role)
      .get();
    const tokens = tokensSnap.docs.map((d) => d.id).filter(Boolean);
    if (tokens.length === 0) return;
    const message = {
      notification: {
        title: n.title || 'Kya Bro',
        body: n.body || '',
      },
      data: {
        screen: String(n.screen || 'campaign'),
        refId: String(n.refId || ''),
      },
      tokens,
    };
    try {
      const res = await getMessaging().sendEachForMulticast(message);
      // Drop dead tokens so the registry does not rot: only the two
      // permanent registration errors count as dead.
      const dead = [];
      res.responses.forEach((r, i) => {
        if (!r.success && r.error) {
          const code = r.error.code || '';
          if (
            code === 'messaging/registration-token-not-registered' ||
            code === 'messaging/invalid-registration-token'
          ) {
            dead.push(tokens[i]);
          }
        }
      });
      for (const t of dead) {
        try {
          await db.collection('devices').doc(t).delete();
        } catch (_) {}
      }
      if (res.failureCount > 0) {
        console.error(
          `FCM: ${res.failureCount}/${tokens.length} failed for ${role}`,
        );
      }
    } catch (e) {
      console.error('FCM send failed', e);
    }
  });

// ---------------- Featured: server-side verification ----------------
// Only a verified signature activates Featured: the creator document gets
// featuredUntil = now + plan days, and the purchase is recorded. A
// failed check records the attempt as unverified and activates nothing.
exports.verifyFeaturedPayment = functions.https.onCall(async (data) => {
  const {creatorId, planId, paymentId, orderId, signature} = data || {};
  if (!creatorId || !planId || !paymentId || !orderId || !signature) {
    throw new functions.https.HttpsError(
      'invalid-argument',
      'creatorId, planId, paymentId, orderId and signature are all required.',
    );
  }
  if (!razorpaySecret()) {
    throw new functions.https.HttpsError(
      'failed-precondition',
      'Razorpay secret is not configured on the server.',
    );
  }
  const expected = crypto
    .createHmac('sha256', razorpaySecret())
    .update(`${orderId}|${paymentId}`)
    .digest('hex');
  let verified = false;
  try {
    verified = crypto.timingSafeEqual(
      Buffer.from(expected),
      Buffer.from(signature),
    );
  } catch (_) {
    verified = false;
  }
  if (verified) {
    const planSnap = await db.collection('featuredPlans').doc(planId).get();
    const days = Number(planSnap.data() && planSnap.data().days) || 0;
    if (days <= 0) {
      throw new functions.https.HttpsError(
        'failed-precondition',
        'Featured plan has no valid duration.',
      );
    }
    const until = new Date(Date.now() + days * 24 * 60 * 60 * 1000);
    await db.collection('creators').doc(creatorId).set(
      {featuredUntil: until, featuredPlanId: planId},
      {merge: true},
    );
    await db.collection('featuredPurchases').add({
      creatorId,
      planId,
      paymentId,
      orderId,
      verified: true,
      featuredUntil: until,
      createdAt: FieldValue.serverTimestamp(),
    });
    return {verified: true};
  }
  await db.collection('featuredPurchases').add({
    creatorId,
    planId,
    paymentId,
    orderId,
    verified: false,
    createdAt: FieldValue.serverTimestamp(),
  });
  return {verified: false};
});

// Dormant mirror of the Worker's verifyListingFeePayment (the app calls
// the Worker today). Kept so the listing fee has the same server verify
// path as Featured if the functions ever deploy. Only a signature the
// server itself computes from RAZORPAY_SECRET can mark a listing paid.
exports.verifyListingFeePayment = functions.https.onCall(async (data, context) => {
  if (!context.auth) {
    throw new HttpsError('unauthenticated', 'Sign in first.');
  }
  const {creatorId, paymentId, orderId, signature} = data;
  if (!creatorId || !paymentId || !orderId || !signature) {
    throw new HttpsError(
      'invalid-argument',
      'creatorId, paymentId, orderId and signature are all required.',
    );
  }
  if (creatorId !== context.auth.uid) {
    throw new HttpsError(
      'permission-denied',
      'You can only verify your own listing fee.',
    );
  }
  const creator = await db.collection('creators').doc(creatorId).get();
  if (!creator.exists) {
    throw new HttpsError('not-found', 'Creator not found.');
  }
  if (creator.data().listingPaid === true) {
    return {verified: true};
  }
  const secret = process.env.RAZORPAY_SECRET;
  if (!secret) {
    throw new HttpsError(
      'failed-precondition',
      'Razorpay secret is not configured on the server.',
    );
  }
  const expected = crypto
    .createHmac('sha256', secret)
    .update(`${orderId}|${paymentId}`)
    .digest('hex');
  let ok = false;
  try {
    ok = crypto.timingSafeEqual(
      Buffer.from(expected, 'utf8'),
      Buffer.from(String(signature), 'utf8'),
    );
  } catch (_) {
    ok = false;
  }
  if (ok) {
    await db.collection('creators').doc(creatorId).update({listingPaid: true});
    await db
      .collection('listingFees')
      .doc(`${creatorId}_${orderId}`)
      .set({
        creatorId,
        paymentId,
        orderId,
        verifiedAt: FieldValue.serverTimestamp(),
      });
    return {verified: true};
  }
  await db.collection('listingFees').add({
    creatorId,
    paymentId,
    orderId,
    verified: false,
    createdAt: FieldValue.serverTimestamp(),
  });
  return {verified: false};
});

// ---------------- Campaign delay alerts + follow-up reminders ----------------
// Runs hourly. A campaign past its delivery time that is not delivered
// gets ONE delay alert (client + creator inbox, pushed by the trigger),
// then a follow-up reminder every 24h while it stays overdue. The
// stored flags are what stop repeat alerts; posting a new delivery date
// in the admin app clears delayNotifiedAt, so the cycle restarts only
// if the new date is missed too.
const DAY_MS = 24 * 60 * 60 * 1000;

exports.checkCampaignDelays = functions.pubsub
  .schedule('0 * * * *')
  .timeZone('Asia/Kolkata')
  .onRun(async () => {
    const now = new Date();
    const snap = await db
      .collection('campaigns')
      .where('deliveryDue', '<', now)
      .get();
    for (const doc of snap.docs) {
      const c = doc.data();
      if (c.status === 'delivered') continue;
      const due = c.deliveryDue && c.deliveryDue.toDate
        ? c.deliveryDue.toDate()
        : null;
      if (due == null || now <= due) continue;
      const notifiedAt = c.delayNotifiedAt && c.delayNotifiedAt.toDate
        ? c.delayNotifiedAt.toDate()
        : null;
      const remindedAt = c.reminderSentAt && c.reminderSentAt.toDate
        ? c.reminderSentAt.toDate()
        : null;
      const title = `Delivery delayed: ${c.title || c.type || 'booking'}`;
      if (notifiedAt == null) {
        const body = `Was due ${due.getDate()}/${due.getMonth() + 1}. The creator has not posted a new date yet.`;
        await db.collection('notifications').add({
          title,
          body,
          screen: 'campaign',
          refId: doc.id,
          role: 'client',
          ...(c.clientUid ? {uid: c.clientUid} : {}),
          read: false,
          createdAt: FieldValue.serverTimestamp(),
        });
        await db.collection('notifications').add({
          title,
          body: `Campaign ${doc.id} is past its delivery time. Post a new date from the admin app.`,
          screen: 'campaign',
          refId: doc.id,
          role: 'creator',
          uid: c.creatorId,
          read: false,
          createdAt: FieldValue.serverTimestamp(),
        });
        await doc.ref.update({delayNotifiedAt: FieldValue.serverTimestamp()});
      } else if (
        remindedAt == null ||
        now.getTime() - remindedAt.getTime() > DAY_MS
      ) {
        const body = `Still overdue since ${due.getDate()}/${due.getMonth() + 1}. Follow up with the creator in chat.`;
        await db.collection('notifications').add({
          title: `Reminder: ${title}`,
          body,
          screen: 'chat',
          refId: doc.id,
          role: 'client',
          ...(c.clientUid ? {uid: c.clientUid} : {}),
          read: false,
          createdAt: FieldValue.serverTimestamp(),
        });
        await db.collection('notifications').add({
          title: `Reminder: ${title}`,
          body: `Campaign ${doc.id} is still overdue. Post a new date or mark it delivered.`,
          screen: 'campaign',
          refId: doc.id,
          role: 'creator',
          uid: c.creatorId,
          read: false,
          createdAt: FieldValue.serverTimestamp(),
        });
        await doc.ref.update({reminderSentAt: FieldValue.serverTimestamp()});
      }
    }
  });
