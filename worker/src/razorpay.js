// Razorpay orders, same behavior as functions/index.js createRazorpayOrder
// and createFeaturedOrder: price checked against Firestore (never from the
// client), order created via the Razorpay REST API, same error strings.
// The Razorpay KEY ID is NOT a secret: it comes from content/settings
// (admin-entered). The SECRET comes from the RAZORPAY_SECRET Worker secret.

function err(status, code, message) {
  return Response.json({error: {code, message}}, {status});
}

async function getSettings(db) {
  return (await db.getDoc('content', 'settings')) || {};
}

function razorpayKeyId(settings) {
  return (settings.razorpayKeyId || '').trim();
}

async function createRazorpayOrderApi(env, keyId, {amount, receipt, notes}) {
  const res = await fetch('https://api.razorpay.com/v1/orders', {
    method: 'POST',
    headers: {
      Authorization: 'Basic ' + btoa(`${keyId}:${env.RAZORPAY_SECRET}`),
      'Content-Type': 'application/json',
    },
    body: JSON.stringify({amount, currency: 'INR', receipt, notes}),
  });
  if (!res.ok) {
    const j = await res.json().catch(() => ({}));
    const detail =
      (j.error && j.error.description) ||
      (j.error && j.error.message) ||
      `HTTP ${res.status}`;
    return {ok: false, detail: String(detail).slice(0, 200)};
  }
  return {ok: true, order: await res.json()};
}

function checkRazorpayReady(settings, env) {
  const keyId = razorpayKeyId(settings);
  if (!keyId.startsWith('rzp_')) {
    return {
      error: err(
        400,
        'failed-precondition',
        'Razorpay Key ID is not set. Enter it in the admin app Payments tab first.',
      ),
    };
  }
  if (!env.RAZORPAY_SECRET) {
    return {
      error: err(
        400,
        'failed-precondition',
        'Razorpay secret is not configured. Set it with: firebase functions:secrets:set RAZORPAY_SECRET',
      ),
    };
  }
  return {keyId};
}

export async function createRazorpayOrder(env, db, body) {
  const bookingId = body && body.bookingId;
  if (!bookingId || typeof bookingId !== 'string') {
    return err(400, 'invalid-argument', 'bookingId is required.');
  }
  const booking = await db.getDoc('bookings', bookingId);
  if (!booking) {
    return err(404, 'not-found', 'Booking not found.');
  }
  const total = Number(booking.totalPrice);
  if (!Number.isFinite(total) || total <= 0) {
    return err(
      400,
      'failed-precondition',
      'This booking has no price yet. The owner sets prices in the admin app first.',
    );
  }
  const ready = checkRazorpayReady(await getSettings(db), env);
  if (ready.error) return ready.error;
  const {keyId} = ready;
  const created = await createRazorpayOrderApi(env, keyId, {
    amount: Math.round(total * 100),
    currency: 'INR',
    receipt: bookingId.slice(0, 40),
    notes: {bookingId},
  });
  if (!created.ok) {
    return err(500, 'internal', `Razorpay order failed: ${created.detail}`);
  }
  await db.patchDoc('bookings', bookingId, {
    razorpayOrderId: created.order.id,
    paymentStatus: 'pending_payment',
  });
  return Response.json({orderId: created.order.id, keyId, amount: total});
}

export async function createFeaturedOrder(env, db, body) {
  const {creatorId, planId} = body || {};
  if (
    !creatorId ||
    typeof creatorId !== 'string' ||
    !planId ||
    typeof planId !== 'string'
  ) {
    return err(
      400,
      'invalid-argument',
      'creatorId and planId are required.',
    );
  }
  const plan = await db.getDoc('featuredPlans', planId);
  if (!plan) {
    return err(404, 'not-found', 'Featured plan not found.');
  }
  const price = Number(plan.price);
  const days = Number(plan.days);
  if (!Number.isFinite(price) || price <= 0) {
    return err(
      400,
      'failed-precondition',
      'This Featured plan has no price yet. The owner sets it in the admin app first.',
    );
  }
  if (!Number.isFinite(days) || days <= 0) {
    return err(
      400,
      'failed-precondition',
      'This Featured plan has no valid duration.',
    );
  }
  const ready = checkRazorpayReady(await getSettings(db), env);
  if (ready.error) return ready.error;
  const {keyId} = ready;
  const created = await createRazorpayOrderApi(env, keyId, {
    amount: Math.round(price * 100),
    currency: 'INR',
    receipt: `featured_${creatorId}_${planId}`.slice(0, 40),
    notes: {creatorId, planId, kind: 'featured'},
  });
  if (!created.ok) {
    return err(500, 'internal', `Razorpay order failed: ${created.detail}`);
  }
  return Response.json({orderId: created.order.id, keyId, amount: price});
}
