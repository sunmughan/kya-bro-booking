import 'dart:convert';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;

/// Typed wrappers around the backend, split across two free-tier homes:
/// - Google-only calls stay as 1st-gen Cloud Functions on the free Spark
///   plan (no Blaze plan, ever).
/// - Non-Google calls run on a Cloudflare Worker (free tier) and carry the
///   app's anonymous Firebase ID token as a Bearer token.
/// Every call throws a human-readable message when the backend is not
/// deployed yet, so the UI can say so honestly instead of faking a result.
/// No secrets pass through here: the backends read their own secrets.
class FunctionsService {
  // Deployed Cloudflare Worker (free tier), live at this URL.
  static const _workerHost =
      'https://kya-bro-backend.kya-bro.workers.dev';

  static FirebaseFunctions get _fn => FirebaseFunctions.instance;

  static Future<Map<String, dynamic>> _call(
      String name, Map<String, dynamic> data) async {
    try {
      final res = await _fn.httpsCallable(name).call(data);
      final d = res.data;
      if (d is Map) return Map<String, dynamic>.from(d);
      return {};
    } on FirebaseFunctionsException catch (e) {
      throw Exception(_readable(e));
    } catch (e) {
      throw Exception('Backend not reachable ($name): $e');
    }
  }

  static String _readable(FirebaseFunctionsException e) {
    switch (e.code) {
      case 'not-found':
        return 'Backend function not deployed yet. Deploy Cloud Functions (see README), then try again.';
      case 'unauthenticated':
        return 'Backend rejected the call. Check the function deployment.';
      case 'failed-precondition':
        return e.message ?? 'Backend is not configured yet (missing secret or setting).';
      case 'invalid-argument':
        return e.message ?? 'Invalid payment details.';
      default:
        return e.message ?? 'Backend error (${e.code}).';
    }
  }

  /// POSTs {data: {...}} to the Worker at `$_workerHost/<name>` with the
  /// anonymous Firebase ID token, and returns the {result} map. The
  /// Worker replies {result: ...} on success or {error: {code, message}}
  /// on failure; errors map to the same messages as [_readable].
  static Future<Map<String, dynamic>> _callWorker(
      String name, Map<String, dynamic> data) async {
    try {
      var user = FirebaseAuth.instance.currentUser;
      String? token;
      try {
        user ??= (await FirebaseAuth.instance.signInAnonymously()).user;
        token = await user?.getIdToken();
      } catch (_) {
        token = null; // no token: the Worker answers 401, mapped below.
      }
      final res = await http.post(
        Uri.parse('$_workerHost/$name'),
        headers: {
          'Content-Type': 'application/json',
          if (token != null) 'Authorization': 'Bearer $token',
        },
        body: jsonEncode({'data': data}),
      );
      final body = res.body.isEmpty ? <String, dynamic>{} : jsonDecode(res.body);
      if (res.statusCode == 200) {
        final result = body is Map ? body['result'] : null;
        if (result is Map) return Map<String, dynamic>.from(result);
        return {};
      }
      throw Exception(_readableWorker(res.statusCode, body));
    } on Exception catch (e) {
      // _readableWorker messages pass through unchanged; anything else
      // (no network, bad placeholder host) is a reachability failure.
      if (e.toString().startsWith('Exception: Backend')) rethrow;
      throw Exception('Backend not reachable ($name): $e');
    }
  }

  static String _readableWorker(int status, dynamic body) {
    String? code;
    String? serverMessage;
    if (body is Map) {
      final err = body['error'];
      if (err is Map) {
        code = err['code'] as String?;
        serverMessage = err['message'] as String?;
      } else if (err is String) {
        serverMessage = err;
      }
    }
    if (code == 'failed-precondition' || status == 412) {
      return serverMessage ??
          'Backend is not configured yet (missing secret or setting).';
    }
    switch (status) {
      case 404:
        return 'Backend function not deployed yet. Deploy the Cloudflare Worker (see README), then try again.';
      case 401:
        return 'Backend rejected the call. Check the Worker deployment.';
      default:
        return serverMessage ?? 'Backend error (HTTP $status).';
    }
  }

  /// Asks the server to create a Razorpay order for this booking. The
  /// server checks the amount against the booking's stored total.
  static Future<Map<String, dynamic>> createRazorpayOrder({
    required String bookingId,
  }) =>
      _callWorker('createRazorpayOrder', {'bookingId': bookingId});

  /// Asks the server to verify the Razorpay signature. Returns
  /// {'verified': true} only when the server confirmed it.
  static Future<Map<String, dynamic>> verifyRazorpayPayment({
    required String bookingId,
    required String paymentId,
    required String orderId,
    required String signature,
  }) =>
      _call('verifyRazorpayPayment', {
        'bookingId': bookingId,
        'paymentId': paymentId,
        'orderId': orderId,
        'signature': signature,
      });

  /// Asks the server to create a Razorpay order for a Featured plan
  /// purchase. The server checks the plan price and returns order + key.
  static Future<Map<String, dynamic>> createFeaturedOrder({
    required String creatorId,
    required String planId,
  }) =>
      _callWorker('createFeaturedOrder', {'creatorId': creatorId, 'planId': planId});

  /// Asks the server to verify a Featured payment signature. Only a
  /// verified payment activates Featured on the creator document.
  static Future<Map<String, dynamic>> verifyFeaturedPayment({
    required String creatorId,
    required String planId,
    required String paymentId,
    required String orderId,
    required String signature,
  }) =>
      _call('verifyFeaturedPayment', {
        'creatorId': creatorId,
        'planId': planId,
        'paymentId': paymentId,
        'orderId': orderId,
        'signature': signature,
      });

  /// Asks the server to create a Razorpay order for the profile-listing
  /// fee. The server checks the fee against content/settings (never from
  /// the client) and returns order + key.
  static Future<Map<String, dynamic>> createListingFeeOrder({
    required String creatorId,
  }) =>
      _callWorker('createListingFeeOrder', {'creatorId': creatorId});

  /// Asks the server to verify a listing-fee payment signature. Only a
  /// verified payment marks the listing paid on the creator document.
  /// Runs on the Worker (live today); the same check exists as a Cloud
  /// Functions callable for when functions deploy.
  static Future<Map<String, dynamic>> verifyListingFeePayment({
    required String creatorId,
    required String paymentId,
    required String orderId,
    required String signature,
  }) =>
      _callWorker('verifyListingFeePayment', {
        'creatorId': creatorId,
        'paymentId': paymentId,
        'orderId': orderId,
        'signature': signature,
      });

  /// Client rates a delivered campaign, once. Server-side (Worker): the
  /// Worker checks the caller is the campaign's client, the campaign is
  /// delivered and unrated, then writes the rating and updates the
  /// creator's public rating aggregate.
  static Future<Map<String, dynamic>> submitCampaignRating({
    required String campaignId,
    required int stars,
  }) =>
      _callWorker(
          'submitCampaignRating', {'campaignId': campaignId, 'stars': stars});

  /// Sends a TEST email only, to the SMTP test recipient configured in the
  /// admin app (SMTP account sunmughan@gmail.com). Never used for booking
  /// mail; booking mail goes to the owner email via onBookingCreated.
  /// Optional transient credentials: when the owner types an SMTP password
  /// in the admin SMTP screen for a test, it is passed here for that one
  /// send only and is never stored anywhere (not in Firestore, not in the
  /// repo). With no transient credentials, the function uses the stored
  /// SMTP config plus the SMTP_PASS function secret.
  static Future<Map<String, dynamic>> sendTestMail([
    Map<String, dynamic>? transientSmtp,
  ]) =>
      _call('sendTestMail', transientSmtp == null ? {} : {'smtp': transientSmtp});

  /// Refreshes creator stats from the Instagram Graph API. Works when
  /// the creator connected via the admin app's Connect Instagram button
  /// (server-held token) or when the owner set the legacy
  /// INSTAGRAM_ACCESS_TOKEN secret; otherwise returns
  /// {'status': 'needs_token'} and writes nothing. Never invents numbers.
  static Future<Map<String, dynamic>> refreshCreatorStats() =>
      _callWorker('refreshCreatorStats', {});

  /// Per-creator Instagram connect: asks the Worker for the official
  /// Facebook OAuth login URL for this creator (scopes instagram_basic +
  /// instagram_manage_insights). The creator logs in in the browser;
  /// the Worker callback stores the token server-side, never in the app.
  static Future<String> getCreatorInstagramConnectUrl(
      String creatorUid) async {
    final data =
        await _callWorker('instagramConnectUrl', {'creatorUid': creatorUid});
    final url = data['url'];
    if (url is! String || url.isEmpty) {
      throw StateError('Instagram connect URL was not returned.');
    }
    return url;
  }

  /// Per-creator Instagram stats refresh: the Worker fetches the last
  /// 30 days of reach + impressions from the Instagram Graph API with
  /// the creator's own connected token, and writes verified numbers onto
  /// the creator document. Returns the server's result map.
  static Future<Map<String, dynamic>> refreshCreatorInstagramStats(
          String creatorUid) =>
      _callWorker(
          'refreshCreatorInstagramStats', {'creatorUid': creatorUid});

  /// Per-creator Facebook Page connect: asks the Worker for the official
  /// Facebook OAuth login URL for this creator (scopes pages_show_list
  /// + pages_read_engagement + read_insights). The creator logs in in
  /// the browser and picks a Page; the Worker callback stores the Page
  /// token server-side, never in the app.
  static Future<String> getCreatorFacebookConnectUrl(
      String creatorUid) async {
    final data =
        await _callWorker('facebookConnectUrl', {'creatorUid': creatorUid});
    final url = data['url'];
    if (url is! String || url.isEmpty) {
      throw StateError('Facebook connect URL was not returned.');
    }
    return url;
  }

  /// Per-creator Facebook Page stats refresh: the Worker fetches the
  /// last 30 days of Page insights + latest-25-posts totals with the
  /// creator's own Page token, and writes verified numbers onto the
  /// creator document. Returns the server's result map.
  static Future<Map<String, dynamic>> refreshCreatorFacebookStats(
          String creatorUid) =>
      _callWorker('refreshCreatorFacebookStats', {'creatorUid': creatorUid});

  /// Returns {'url': <Facebook OAuth login URL>} for the Connect
  /// Instagram button. The server builds the URL from the owner-entered
  /// Meta App ID + callback URL in content/settings. No token is ever
  /// returned to the app: the browser login hands the auth code straight
  /// to the server callback, which exchanges it server-side.
  /// After the Worker is deployed, the owner must update the
  /// instagramCallbackUrl in content/settings to
  /// `https://<worker-host>/instagramOAuthCallback` (same host as
  /// _workerHost above), or the login hands the code to a dead URL.
  static Future<Map<String, dynamic>> getInstagramConnectUrl() =>
      _call('getInstagramConnectUrl', {});

  /// Deletes the server-held Instagram token and marks the connection
  /// disconnected. The token never passes through the app.
  static Future<Map<String, dynamic>> disconnectInstagram() =>
      _call('disconnectInstagram', {});
}
