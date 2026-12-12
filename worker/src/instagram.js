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
// days). Returns the usable connection, or null when the token is dead —
// in which case the status is marked needs_reconnect.
async function usableConnectedToken(env, db) {
  const conn = await getInstagramConnectionDoc(db);
  if (!conn || !conn.token || !conn.igUserId) return null;
  const expiresAt = conn.expiresAt ? new Date(conn.expiresAt) : null;
  if (expiresAt && Date.now() > expiresAt.getTime()) {
    await setInstagramStatus(db, {
      connected: false,
      needsReconnect: true,
      lastError: 'Instagram token expired. Tap Connect Instagram again.',
    });
    return null;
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
        await db.setDoc('adminSecrets', 'instagram', {
          ...conn,
          token: j.access_token,
          expiresAt: newExpiry,
          updatedAt: new Date().toISOString(),
        });
        await setInstagramStatus(db, {expiresAt: newExpiry});
        return {...conn, token: j.access_token, expiresAt: newExpiry};
      }
      // Non-OK refresh with an OAuth error means the token is dead.
      if (j.error) {
        await setInstagramStatus(db, {
          connected: false,
          needsReconnect: true,
          lastError: `Instagram token could not be refreshed (${j.error.message || 'token invalid'}). Tap Connect Instagram again.`,
        });
        return null;
      }
      // Transient failure: keep the old token, report nothing fatal.
      return conn;
    } catch (_) {
      return conn; // Transient failure: keep the old token.
    }
  }
  return conn;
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
    // CSRF check: the state must match the one stored when the admin
    // app asked for the login URL.
    const status = (await db.getDoc('content', 'instagramConnection')) || {};
    if (!state || state !== status.pendingState) {
      await setInstagramStatus(db, {
        connected: false,
        lastError: 'Login state did not match. Please tap Connect Instagram again.',
      });
      return htmlPage(
        'Instagram not connected',
        'This login attempt could not be verified. Please tap Connect Instagram in the admin app again.',
      );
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
