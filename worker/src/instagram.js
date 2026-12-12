// Instagram connect + stats refresh, same behavior as functions/index.js
// instagramOAuthCallback and refreshCreatorStats: same Graph API calls,
// same token refresh (fb_exchange_token), same status documents, same
// HTML result pages. Numbers are never invented; without a working token
// nothing is written. The long-lived token lives only in
// adminSecrets/instagram (clients cannot read it); the token-free status
// lives in content/instagramConnection.

const GRAPH_VERSION = 'v21.0';
const GRAPH = `https://graph.facebook.com/${GRAPH_VERSION}`;
// Refresh when expiry is within this window; long-lived tokens last ~60d.
const REFRESH_WINDOW_MS = 7 * 24 * 60 * 60 * 1000;
// Scopes the creator connect flow asks for: basic profile + insights
// (reach/impressions). instagram_manage_insights is what makes the
// monthly-views fetch possible; without it the API refuses /insights.
const INSTAGRAM_SCOPES =
  'instagram_basic,instagram_manage_insights,pages_show_list';
// Per-creator Instagram: one token document per creator uid, and one
// pending-state document per connect attempt. Both are server-only:
// firestore.rules deny ALL client access. The public status (connected
// flag, username, verified numbers) lives on the creator document.
const CREATOR_TOKEN_COLLECTION = 'creatorInstagramTokens';
const PENDING_COLLECTION = 'instagramPendingStates';

function escapeHtml(s) {
  return String(s == null ? '' : s)
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;');
}

function instagramPage(title, body) {
  return `<!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>${escapeHtml(title)}</title></head><body style="font-family:sans-serif;max-width:560px;margin:40px auto;padding:0 16px"><h2>${escapeHtml(title)}</h2><p>${body}</p><p>You can close this tab and return to the Kya Bro admin app.</p></body></html>`;
}

function htmlPage(title, body) {
  return new Response(instagramPage(title, body), {
    status: 200,
    headers: {'Content-Type': 'text/html; charset=utf-8'},
  });
}

async function getSettings(db) {
  return (await db.getDoc('content', 'settings')) || {};
}

async function setInstagramStatus(db, data) {
  await db.patchDoc('content', 'instagramConnection', data);
}

async function getInstagramConnectionDoc(db) {
  return db.getDoc('adminSecrets', 'instagram');
}

// Refreshes a connected long-lived token when expiry is near (within 7
// days). Returns {conn} (refreshed or unchanged), or {dead: reason}
// when the token is dead. Pure token logic: the caller persists the
// result in whichever documents it owns (owner flow vs per-creator).
async function refreshLongLivedToken(env, db, conn) {
  const expiresAt = conn.expiresAt ? new Date(conn.expiresAt) : null;
  if (expiresAt && Date.now() > expiresAt.getTime()) {
    return {dead: 'Instagram token expired. Tap Connect Instagram again.'};
  }
  if (
    expiresAt &&
    expiresAt.getTime() - Date.now() < REFRESH_WINDOW_MS &&
    env.META_APP_SECRET
  ) {
    try {
      const settings = await getSettings(db);
      const appId = (settings.metaAppId || '').trim();
      const res = await fetch(
        `${GRAPH}/oauth/access_token?${new URLSearchParams({
          grant_type: 'fb_exchange_token',
          client_id: appId,
          client_secret: env.META_APP_SECRET,
          fb_exchange_token: conn.token,
        }).toString()}`,
      );
      const j = await res.json().catch(() => ({}));
      if (res.ok && j.access_token) {
        const newExpiry = new Date(
          Date.now() + (Number(j.expires_in) || 60 * 24 * 60 * 60) * 1000,
        ).toISOString();
        return {
          conn: {...conn, token: j.access_token, expiresAt: newExpiry},
        };
      }
      // Non-OK refresh with an OAuth error means the token is dead.
      if (j.error) {
        return {
          dead: `Instagram token could not be refreshed (${j.error.message || 'token invalid'}). Tap Connect Instagram again.`,
        };
      }
      // Transient failure: keep the old token, report nothing fatal.
      return {conn};
    } catch (_) {
      return {conn}; // Transient failure: keep the old token.
    }
  }
  return {conn};
}

// Owner flow (admin app): token in adminSecrets/instagram, status in
// content/instagramConnection. Returns the usable connection, or null
// when the token is dead — in which case the status is marked
// needs_reconnect.
async function usableConnectedToken(env, db) {
  const conn = await getInstagramConnectionDoc(db);
  if (!conn || !conn.token || !conn.igUserId) return null;
  const out = await refreshLongLivedToken(env, db, conn);
  if (out.dead) {
    await setInstagramStatus(db, {
      connected: false,
      needsReconnect: true,
      lastError: out.dead,
    });
    return null;
  }
  if (out.conn.token !== conn.token) {
    await db.setDoc('adminSecrets', 'instagram', {
      ...out.conn,
      updatedAt: new Date().toISOString(),
    });
    await setInstagramStatus(db, {expiresAt: out.conn.expiresAt});
  }
  return out.conn;
}

// Per-creator flow: token in creatorInstagramTokens/{uid}, status on the
// creator document. Same refresh, same dead-token handling.
async function usableCreatorToken(env, db, creatorUid, conn) {
  const out = await refreshLongLivedToken(env, db, conn);
  if (out.dead) {
    await db.patchDoc('creators', creatorUid, {instagramConnected: false});
    return null;
  }
  if (out.conn.token !== conn.token) {
    await db.setDoc(CREATOR_TOKEN_COLLECTION, creatorUid, {
      ...out.conn,
      updatedAt: new Date().toISOString(),
    });
  }
  return out.conn;
}

async function writeStats(db, fields) {
  await db.patchDoc('content', 'stats', fields);
}

// OAuth callback: Meta redirects here with ?code= (or ?error=). Exchanges
// the code server-side, resolves the linked Instagram professional
// account via the creator's Pages, and stores the long-lived token.
// Nothing secret is ever echoed back to the browser.
export async function instagramOAuthCallback(env, db, url) {
  try {
    const q = url.searchParams;
    const code = q.get('code');
    const state = q.get('state');
    const error = q.get('error');
    const errDesc = q.get('error_description');
    if (error) {
      await setInstagramStatus(db, {
        connected: false,
        lastError: `Login was not approved: ${error}${errDesc ? ` — ${errDesc}` : ''}`,
      });
      return htmlPage(
        'Instagram not connected',
        'The login was not approved. Please try again from the admin app.',
      );
    }
    if (!code) {
      return htmlPage(
        'Kya Bro Instagram callback',
        'This address is only the login callback for the admin app Connect Instagram button. Open the admin app and tap Connect Instagram instead of visiting this page directly.',
      );
    }
    const settings = await getSettings(db);
    const appId = (settings.metaAppId || '').trim();
    const callbackUrl = (settings.instagramCallbackUrl || '').trim();
    const appSecret = env.META_APP_SECRET;
    if (!appId || !callbackUrl || !appSecret) {
      await setInstagramStatus(db, {
        connected: false,
        lastError:
          'Server is missing the Meta App ID, callback URL, or META_APP_SECRET. The owner must finish the one-time setup (see README).',
      });
      return htmlPage(
        'Instagram not connected',
        'The server is not set up yet. Please ask the owner to finish the one-time Instagram setup, then try again.',
      );
    }
    // CSRF check: the state must match the one stored when the app
    // asked for the login URL. Per-creator connects store it in
    // instagramPendingStates/{state} (with the creator uid); the legacy
    // owner flow stores it in content/instagramConnection.pendingState.
    let creatorUid = null;
    if (state) {
      const pending = await db
        .getDoc(PENDING_COLLECTION, state)
        .catch(() => null);
      if (pending) creatorUid = pending.creatorUid || null;
    }
    if (!creatorUid) {
      const status =
        (await db.getDoc('content', 'instagramConnection')) || {};
      if (!state || state !== status.pendingState) {
        await setInstagramStatus(db, {
          connected: false,
          lastError:
            'Login state did not match. Please tap Connect Instagram again.',
        });
        return htmlPage(
          'Instagram not connected',
          'This login attempt could not be verified. Please tap Connect Instagram in the admin app again.',
        );
      }
    }
    // 1. Code -> short-lived user token (server-side, app secret).
    const tokenRes = await fetch(`${GRAPH}/oauth/access_token`, {
      method: 'POST',
      headers: {'Content-Type': 'application/x-www-form-urlencoded'},
      body: new URLSearchParams({
        client_id: appId,
        client_secret: appSecret,
        redirect_uri: callbackUrl,
        code,
      }),
    });
    const tokenJson = await tokenRes.json().catch(() => ({}));
    if (!tokenRes.ok || !tokenJson.access_token) {
      const detail =
        tokenJson.error && tokenJson.error.message
          ? tokenJson.error.message
          : `HTTP ${tokenRes.status}`;
      await setInstagramStatus(db, {
        connected: false,
        lastError: `Token exchange failed: ${detail}`,
        pendingState: null,
      });
      return htmlPage(
        'Instagram not connected',
        'The login could not be completed. Please try again from the admin app.',
      );
    }
    // 2. Short-lived -> long-lived token (~60 days, server-side).
    const longRes = await fetch(
      `${GRAPH}/oauth/access_token?${new URLSearchParams({
        grant_type: 'fb_exchange_token',
        client_id: appId,
        client_secret: appSecret,
        fb_exchange_token: tokenJson.access_token,
      }).toString()}`,
    );
    const longJson = await longRes.json().catch(() => ({}));
    if (!longRes.ok || !longJson.access_token) {
      const detail =
        longJson.error && longJson.error.message
          ? longJson.error.message
          : `HTTP ${longRes.status}`;
      await setInstagramStatus(db, {
        connected: false,
        lastError: `Long-lived token exchange failed: ${detail}`,
        pendingState: null,
      });
      return htmlPage(
        'Instagram not connected',
        'The login could not be completed. Please try again from the admin app.',
      );
    }
    const longToken = longJson.access_token;
    const expiresInSec = Number(longJson.expires_in) || 60 * 24 * 60 * 60;
    // 3. Resolve the linked Instagram professional account via Pages.
    const pagesRes = await fetch(
      `${GRAPH}/me/accounts?${new URLSearchParams({
        fields: 'id,name,instagram_business_account{id,username}',
        access_token: longToken,
      }).toString()}`,
    );
    const pagesJson = await pagesRes.json().catch(() => ({}));
    const pages = (pagesJson && pagesJson.data) || [];
    const linked = pages.find(
      (p) => p.instagram_business_account && p.instagram_business_account.id,
    );
    if (!linked) {
      await setInstagramStatus(db, {
        connected: false,
        lastError:
          'No Instagram professional account is linked to a Facebook Page on this login. Link @_kya_bro_ to a Facebook Page (Page Settings), then connect again.',
        pendingState: null,
      });
      return htmlPage(
        'Instagram not connected',
        'No Instagram professional account linked to a Facebook Page was found on this login. Link the account to a Facebook Page first, then connect again from the admin app.',
      );
    }
    const ig = linked.instagram_business_account;
    const expiresAt = new Date(Date.now() + expiresInSec * 1000).toISOString();
    if (creatorUid) {
      // Per-creator connect: token server-only, status on the creator
      // document. The app never sees the token.
      await db.setDoc(CREATOR_TOKEN_COLLECTION, creatorUid, {
        token: longToken,
        igUserId: ig.id,
        username: ig.username || null,
        pageId: linked.id,
        expiresAt,
        updatedAt: new Date().toISOString(),
        source: 'facebook_login',
      });
      await db.patchDoc('creators', creatorUid, {
        instagramConnected: true,
        instagramUsername: ig.username || null,
        instagramIgUserId: ig.id,
        instagramConnectedAt: new Date().toISOString(),
      });
      await db.deleteDoc(PENDING_COLLECTION, state);
      return htmlPage(
        'Instagram connected',
        `Connected as @${escapeHtml(ig.username || 'unknown')}. Your monthly views can now refresh live from Meta. Return to the app and tap Refresh Instagram stats.`,
      );
    }
    // Token: server-only document. Firestore rules deny ALL client
    // access to adminSecrets/*, so no app, user, or reader can fetch it.
    await db.setDoc('adminSecrets', 'instagram', {
      token: longToken,
      igUserId: ig.id,
      username: ig.username || null,
      pageId: linked.id,
      expiresAt,
      updatedAt: new Date().toISOString(),
      source: 'facebook_login',
    });
    await setInstagramStatus(db, {
      connected: true,
      username: ig.username || null,
      igUserId: ig.id,
      expiresAt,
      lastError: null,
      needsReconnect: false,
      pendingState: null,
    });
    return htmlPage(
      'Instagram connected',
      `Connected as @${escapeHtml(ig.username || 'unknown')}. Live stats in the admin app can now refresh from Instagram.`,
    );
  } catch (e) {
    try {
      await setInstagramStatus(db, {
        connected: false,
        lastError: `Callback failed: ${String(e).slice(0, 200)}`,
      });
    } catch (_) {
      // Status write is best-effort; the error page below still goes out.
    }
    return htmlPage(
      'Instagram not connected',
      'Something went wrong during login. Please try again from the admin app.',
    );
  }
}

// Refreshes creator stats from the Instagram Graph API.
// Priority: (1) connected token from the Connect Instagram button,
// (2) legacy INSTAGRAM_ACCESS_TOKEN secret, (3) needs_token — and no
// numbers are ever written without a working token.
export async function refreshCreatorStats(env, db) {
  const connected = await usableConnectedToken(env, db);
  if (connected) {
    try {
      const res = await fetch(
        `${GRAPH}/${connected.igUserId}?${new URLSearchParams({
          fields: 'id,username,followers_count,media_count',
          access_token: connected.token,
        }).toString()}`,
      );
      if (!res.ok) {
        const detail = await res.text();
        const dead = res.status === 400 || res.status === 401;
        if (dead) {
          await setInstagramStatus(db, {
            connected: false,
            needsReconnect: true,
            lastError:
              'Instagram connection stopped working (token rejected). Tap Connect Instagram again.',
          });
          return Response.json({
            status: 'needs_reconnect',
            message:
              'The Instagram connection stopped working. Tap Connect Instagram in the admin app again. Nothing was written.',
          });
        }
        await writeStats(db, {
          lastError: `Instagram API ${res.status}: ${detail.slice(0, 200)}`,
          lastRefreshAttempt: new Date().toISOString(),
        });
        return Response.json({
          status: 'error',
          message: `Instagram API returned ${res.status}. No numbers were written.`,
        });
      }
      const me = await res.json();
      const now = new Date().toISOString();
      await writeStats(db, {
        followersCount: me.followers_count ?? null,
        mediaCount: me.media_count ?? null,
        profileUrl: me.username
          ? `https://www.instagram.com/${me.username}/`
          : null,
        source: 'instagram_graph',
        updatedAt: now,
        lastError: null,
      });
      return Response.json({
        status: 'ok',
        followersCount: me.followers_count ?? null,
        mediaCount: me.media_count ?? null,
      });
    } catch (e) {
      await writeStats(db, {
        lastError: `Refresh failed: ${String(e).slice(0, 200)}`,
        lastRefreshAttempt: new Date().toISOString(),
      });
      return Response.json({
        status: 'error',
        message: `Refresh failed: ${e.message || e}`,
      });
    }
  }
  // Legacy fallback: hand-set secret (the connect button replaces it).
  const token = env.INSTAGRAM_ACCESS_TOKEN;
  if (!token) {
    return Response.json({
      status: 'needs_token',
      message:
        'Instagram is not connected. Tap "Connect Instagram" in the admin app Content tab, log in, and approve — no token to copy. Nothing was written.',
    });
  }
  try {
    const res = await fetch(
      'https://graph.instagram.com/me?fields=id,username,followers_count,media_count',
      {headers: {Authorization: `Bearer ${token}`}},
    );
    if (!res.ok) {
      const detail = await res.text();
      await writeStats(db, {
        lastError: `Instagram API ${res.status}: ${detail.slice(0, 200)}`,
        lastRefreshAttempt: new Date().toISOString(),
      });
      return Response.json({
        status: 'error',
        message: `Instagram API returned ${res.status}. No numbers were written.`,
      });
    }
    const me = await res.json();
    const now = new Date().toISOString();
    await writeStats(db, {
      followersCount: me.followers_count ?? null,
      mediaCount: me.media_count ?? null,
      profileUrl: me.username
        ? `https://www.instagram.com/${me.username}/`
        : null,
      source: 'instagram_graph',
      updatedAt: now,
      lastError: null,
    });
    return Response.json({
      status: 'ok',
      followersCount: me.followers_count ?? null,
      mediaCount: me.media_count ?? null,
    });
  } catch (e) {
    await writeStats(db, {
      lastError: `Refresh failed: ${String(e).slice(0, 200)}`,
      lastRefreshAttempt: new Date().toISOString(),
    });
    return Response.json({
      status: 'error',
      message: `Refresh failed: ${e.message || e}`,
    });
  }
}

// ---- Per-creator Instagram (public-app registration) ----
// A typed Instagram handle alone CANNOT fetch views: insights need the
// creator to log in on Meta and grant instagram_manage_insights, so the
// creator's own token is used. Graph API calls are free (no per-call
// charge); the gate is App Review + business verification for accounts
// the app does not own — until Meta approves, only testers added on the
// Meta app can connect. See README "Creator registration".

function creatorUidFrom(body) {
  const v = body?.data?.creatorUid ?? body?.creatorUid ?? '';
  return String(v).trim();
}

function sumDailyValues(data, name) {
  const metric = (data || []).find((m) => m.name === name);
  const values = (metric && metric.values) || [];
  return values.reduce((sum, v) => sum + (Number(v.value) || 0), 0);
}

// Builds the official Facebook OAuth login URL for one creator. The
// caller must be that creator (uid comes from the verified ID token).
export async function instagramConnectUrl(env, db, body, uid) {
  const creatorUid = creatorUidFrom(body);
  if (!creatorUid) {
    return Response.json(
      {error: {code: 'invalid-argument', message: 'creatorUid is required.'}},
      {status: 400},
    );
  }
  if (creatorUid !== uid) {
    return Response.json(
      {
        error: {
          code: 'permission-denied',
          message: 'You can only connect Instagram for your own creator profile.',
        },
      },
      {status: 403},
    );
  }
  const settings = await getSettings(db);
  const appId = (settings.metaAppId || '').trim();
  const callbackUrl = (settings.instagramCallbackUrl || '').trim();
  if (!appId || !callbackUrl) {
    return Response.json(
      {
        error: {
          code: 'failed-precondition',
          message:
            'Instagram setup is incomplete: enter the Meta App ID and the instagramOAuthCallback function URL in content/settings first.',
        },
      },
      {status: 400},
    );
  }
  // CSRF state: random, stored server-side with the creator uid, checked
  // by the callback. It is not a token and grants nothing on its own.
  const state = [...crypto.getRandomValues(new Uint8Array(16))]
    .map((b) => b.toString(16).padStart(2, '0'))
    .join('');
  await db.setDoc(PENDING_COLLECTION, state, {
    creatorUid,
    createdAt: new Date().toISOString(),
  });
  const params = new URLSearchParams({
    client_id: appId,
    redirect_uri: callbackUrl,
    scope: INSTAGRAM_SCOPES,
    response_type: 'code',
    state,
  });
  return Response.json({
    result: {
      url: `https://www.facebook.com/${GRAPH_VERSION}/dialog/oauth?${params.toString()}`,
    },
  });
}

// Refreshes ONE creator's verified analytics from the Instagram Graph
// API with that creator's own connected token. Monthly views = the sum
// of daily impressions over the last 30 days (impressions are the
// closest Meta metric to "views"); reach is summed alongside. Nothing
// is written without a working token.
export async function refreshCreatorInstagramStats(env, db, body, uid) {
  const creatorUid = creatorUidFrom(body);
  if (!creatorUid) {
    return Response.json(
      {error: {code: 'invalid-argument', message: 'creatorUid is required.'}},
      {status: 400},
    );
  }
  if (creatorUid !== uid) {
    return Response.json(
      {
        error: {
          code: 'permission-denied',
          message: 'You can only refresh stats for your own creator profile.',
        },
      },
      {status: 403},
    );
  }
  const conn = await db.getDoc(CREATOR_TOKEN_COLLECTION, creatorUid);
  if (!conn || !conn.token || !conn.igUserId) {
    return Response.json({
      result: {
        status: 'needs_token',
        message:
          'Instagram is not connected for this creator. Tap Connect Instagram, log in, and approve — no token to copy. Nothing was written.',
      },
    });
  }
  const usable = await usableCreatorToken(env, db, creatorUid, conn);
  if (!usable) {
    return Response.json({
      result: {
        status: 'needs_reconnect',
        message:
          'The Instagram connection stopped working. Tap Connect Instagram again. Nothing was written.',
      },
    });
  }
  try {
    const meRes = await fetch(
      `${GRAPH}/${usable.igUserId}?${new URLSearchParams({
        fields: 'id,username,followers_count,media_count',
        access_token: usable.token,
      }).toString()}`,
    );
    if (!meRes.ok) {
      const dead = meRes.status === 400 || meRes.status === 401;
      if (dead) {
        await db.patchDoc('creators', creatorUid, {
          instagramConnected: false,
        });
        return Response.json({
          result: {
            status: 'needs_reconnect',
            message:
              'The Instagram connection stopped working (token rejected). Tap Connect Instagram again. Nothing was written.',
          },
        });
      }
      return Response.json({
        result: {
          status: 'error',
          message: `Instagram API returned ${meRes.status}. No numbers were written.`,
        },
      });
    }
    const me = await meRes.json();
    const until = Math.floor(Date.now() / 1000);
    const since = until - 30 * 24 * 60 * 60;
    const insRes = await fetch(
      `${GRAPH}/${usable.igUserId}/insights?${new URLSearchParams({
        metric: 'reach,impressions',
        period: 'day',
        since: String(since),
        until: String(until),
        access_token: usable.token,
      }).toString()}`,
    );
    if (!insRes.ok) {
      return Response.json({
        result: {
          status: 'error',
          message: `Instagram insights returned ${insRes.status}. No numbers were written.`,
        },
      });
    }
    const insights = await insRes.json();
    const monthlyViews = sumDailyValues(insights.data, 'impressions');
    const monthlyReach = sumDailyValues(insights.data, 'reach');
    const now = new Date().toISOString();
    await db.patchDoc('creators', creatorUid, {
      verifiedFollowers: me.followers_count ?? null,
      verifiedFollowersSource: 'instagram_graph',
      verifiedMonthViews: monthlyViews,
      verifiedMonthViewsSource: 'instagram_graph',
      verifiedMonthImpressions: monthlyViews,
      verifiedAnalyticsUpdatedAt: now,
      instagramConnected: true,
      instagramUsername: me.username ?? usable.username ?? null,
    });
    return Response.json({
      result: {
        status: 'ok',
        followersCount: me.followers_count ?? null,
        mediaCount: me.media_count ?? null,
        monthlyViews,
        monthlyReach,
      },
    });
  } catch (e) {
    return Response.json({
      result: {
        status: 'error',
        message: `Refresh failed: ${e.message || e}`,
      },
    });
  }
}
