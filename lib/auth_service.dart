// Creator sign-in for the public app: Firebase Phone OTP, email +
// verification, Sign in with Google (youtube.readonly scope, so the
// creator's YouTube channel stats can be fetched), and Facebook login.
// All of them link to the anonymous account the app already signs in
// with at startup, so a creator never loses a booking made before
// registering; when the credential already belongs to another account,
// the app signs in to that account instead.
//
// HONEST LIMIT, verified 12 Dec 2026 against Firebase's own pricing
// page and Identity Platform pricing: real SMS OTP needs the Blaze plan
// (billing account attached) since Sep 2024. On Spark, verifyPhoneNumber
// throws for real numbers (test numbers only); the first 10 SMS/day are
// free only on Blaze. The error is surfaced to the creator, never
// hidden, and email / Google / Facebook registration works free on
// Spark today. NO Blaze is ever enabled by this code.

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_facebook_auth/flutter_facebook_auth.dart';
import 'package:google_sign_in/google_sign_in.dart';

/// YouTube Data API v3 readonly scope: channel statistics only
/// (subscriber count, total views). No uploads, no writes.
const youtubeReadonlyScope =
    'https://www.googleapis.com/auth/youtube.readonly';

/// YouTube Analytics API readonly scope: reports.query needs this scope
/// IN ADDITION to youtube.readonly (Google's reports.query reference
/// states both). Non-monetary metrics only — no revenue scope, we never
/// ask for money data. Cost: 1 quota unit per query, same 10,000/day
/// pool as the Data API, free.
const youtubeAnalyticsScope =
    'https://www.googleapis.com/auth/yt-analytics.readonly';

class GoogleSignInResult {
  final User user;
  final String? accessToken;
  final String? displayName;
  final String? email;
  const GoogleSignInResult({
    required this.user,
    this.accessToken,
    this.displayName,
    this.email,
  });
}

class FacebookSignInResult {
  final User user;
  final String? accessToken;
  final String? name;
  final String? email;
  final String? pictureUrl;
  const FacebookSignInResult({
    required this.user,
    this.accessToken,
    this.name,
    this.email,
    this.pictureUrl,
  });
}

class AuthService {
  static FirebaseAuth get _auth => FirebaseAuth.instance;

  static Stream<User?> authStateChanges() => _auth.authStateChanges();
  static User? get currentUser => _auth.currentUser;

  /// True only for a real (non-anonymous) signed-in creator.
  static bool get isCreatorSignedIn {
    final u = _auth.currentUser;
    return u != null && !u.isAnonymous;
  }

  /// Link [credential] to the current anonymous user; if it already
  /// belongs to another account, sign in to that account instead.
  static Future<User> _linkOrSignIn(AuthCredential credential) async {
    final user = _auth.currentUser;
    if (user != null && user.isAnonymous) {
      try {
        return (await user.linkWithCredential(credential)).user!;
      } on FirebaseAuthException catch (e) {
        if (e.code == 'credential-already-in-use' ||
            e.code == 'provider-already-linked') {
          return (await _auth.signInWithCredential(credential)).user!;
        }
        rethrow;
      }
    }
    return (await _auth.signInWithCredential(credential)).user!;
  }

  // ---- Phone OTP ----
  static Future<void> sendPhoneCode({
    required String phoneNumber,
    required void Function(String verificationId, int? resendToken) onCodeSent,
    required void Function(FirebaseAuthException error) onFailed,
    required void Function(PhoneAuthCredential credential) onAutoVerified,
    int? forceResendingToken,
  }) =>
      _auth.verifyPhoneNumber(
        phoneNumber: phoneNumber,
        timeout: const Duration(seconds: 60),
        verificationCompleted: onAutoVerified,
        verificationFailed: onFailed,
        codeSent: onCodeSent,
        codeAutoRetrievalTimeout: (_) {},
        forceResendingToken: forceResendingToken,
      );

  static Future<User> verifyPhoneCode({
    required String verificationId,
    required String smsCode,
  }) =>
      _linkOrSignIn(PhoneAuthProvider.credential(
        verificationId: verificationId,
        smsCode: smsCode,
      ));

  // ---- Email ----
  static Future<User> registerWithEmail({
    required String email,
    required String password,
  }) =>
      _linkOrSignIn(
        EmailAuthProvider.credential(email: email, password: password),
      );

  static Future<User> signInWithEmail({
    required String email,
    required String password,
  }) async =>
      (await _auth.signInWithEmailAndPassword(
        email: email,
        password: password,
      ))
          .user!;

  static Future<void> sendEmailVerification() async {
    final user = _auth.currentUser;
    if (user != null && !user.emailVerified) {
      await user.sendEmailVerification();
    }
  }

  /// Reloads the user and reports the real verification state.
  static Future<bool> reloadEmailVerified() async {
    final user = _auth.currentUser;
    if (user == null) return false;
    await user.reload();
    return _auth.currentUser?.emailVerified ?? false;
  }

  // ---- Sign in with Google (covers YouTube channel data) ----
  // [serverClientId] is the OAuth web client id from content/settings.
  // Without it Android sign-in fails: no google-services.json is bundled
  // in this repo, so there is no client id to fall back to.
  static Future<GoogleSignInResult> signInWithGoogle({
    String? serverClientId,
  }) async {
    final google = GoogleSignIn(
      scopes: const [
        'email',
        'profile',
        youtubeReadonlyScope,
        youtubeAnalyticsScope,
      ],
      serverClientId: serverClientId,
    );
    final account = await google.signIn();
    if (account == null) {
      throw StateError('Google sign-in was cancelled.');
    }
    final auth = await account.authentication;
    final user = await _linkOrSignIn(
      GoogleAuthProvider.credential(
        accessToken: auth.accessToken,
        idToken: auth.idToken,
      ),
    );
    return GoogleSignInResult(
      user: user,
      accessToken: auth.accessToken,
      displayName: account.displayName,
      email: account.email,
    );
  }

  // ---- Facebook login (Meta) ----
  static Future<FacebookSignInResult> signInWithFacebook() async {
    final result = await FacebookAuth.instance.login(
      permissions: const ['public_profile', 'email'],
    );
    if (result.status != LoginStatus.success ||
        result.accessToken == null) {
      throw StateError(result.message ?? 'Facebook login was not completed.');
    }
    final token = result.accessToken!.tokenString;
    final user = await _linkOrSignIn(
      FacebookAuthProvider.credential(token),
    );
    String? name, email, pictureUrl;
    try {
      final data = await FacebookAuth.instance
          .getUserData(fields: 'name,email,picture.width(200)');
      name = data['name'] as String?;
      email = data['email'] as String?;
      final picture = data['picture'] as Map?;
      pictureUrl = (picture?['data'] as Map?)?['url'] as String?;
    } catch (_) {
      // Profile capture is best-effort; sign-in already succeeded.
    }
    return FacebookSignInResult(
      user: user,
      accessToken: token,
      name: name,
      email: email,
      pictureUrl: pictureUrl,
    );
  }

  static Future<void> signOut() async {
    await FacebookAuth.instance.logOut();
    try {
      await GoogleSignIn().signOut();
    } catch (_) {}
    await _auth.signOut();
  }
}
