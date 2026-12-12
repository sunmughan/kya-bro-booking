// Creator auth screens: one screen, one purpose (Muse-app style).
//
// The old login view crammed phone OTP, email, Google and Facebook onto
// a single scrolling screen, showed two "Create account" buttons, and
// screamed a red config banner at the user on entry. Each screen here
// does exactly one thing:
//   CreatorAuthHome   — pick how to continue (chooser only, no forms)
//   EmailAuthScreen   — email + password, one primary button
//   PhoneAuthScreen   — phone number, then the SMS code
// Google / Facebook are one-tap actions from the chooser. When the
// owner has not configured them (no OAuth client / Meta App ID in
// content/settings) the tile is disabled with a small muted note —
// never a red banner, never a button that is guaranteed to fail.
// A separate browser task is setting the OAuth client ID right now;
// these screens are correct whether it is set or not.

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import 'auth_service.dart';
import 'marketplace_theme.dart';

/// Error card in the dark theme: dark surface, red-tinted border, soft
/// red text. Never a light pink block on a dark screen.
class AuthErrorCard extends StatelessWidget {
  final String message;
  const AuthErrorCard(this.message, {super.key});
  @override
  Widget build(BuildContext context) => Container(
        decoration: BoxDecoration(
          color: MarketplaceTheme.card,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: const Color(0xFF8A2F2F)),
        ),
        padding: const EdgeInsets.all(12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(Icons.error_outline,
                color: Color(0xFFFF8A80), size: 18),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                message,
                style: const TextStyle(color: Color(0xFFFF8A80), fontSize: 14),
              ),
            ),
          ],
        ),
      );
}

/// One auth option row on the chooser: icon, label, chevron. Disabled
/// options show a small muted note instead of failing on tap.
class _AuthOptionTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final String? note;
  final VoidCallback? onTap;
  const _AuthOptionTile({
    required this.icon,
    required this.label,
    this.note,
    this.onTap,
  });
  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    return Material(
      color: MarketplaceTheme.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: MarketplaceTheme.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              Icon(icon,
                  color: enabled
                      ? MarketplaceTheme.amber
                      : MarketplaceTheme.faint,
                  size: 22),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: enabled
                            ? MarketplaceTheme.text
                            : MarketplaceTheme.muted,
                      ),
                    ),
                    if (note != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        note!,
                        style: const TextStyle(
                          fontSize: 12,
                          color: MarketplaceTheme.muted,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Icon(Icons.chevron_right,
                  color: enabled
                      ? MarketplaceTheme.muted
                      : MarketplaceTheme.faint),
            ],
          ),
        ),
      ),
    );
  }
}

/// Chooser only: no forms, no buttons that act. [googleReady] /
/// [facebookReady]: true = configured, false = not configured (tile
/// disabled + note), null = still loading (tile disabled, no note).
class CreatorAuthHome extends StatelessWidget {
  final bool? googleReady;
  final bool? facebookReady;
  final String? error;
  final VoidCallback? onGoogle;
  final VoidCallback? onFacebook;
  final VoidCallback? onEmail;
  final VoidCallback? onPhone;
  const CreatorAuthHome({
    super.key,
    required this.googleReady,
    required this.facebookReady,
    this.error,
    this.onGoogle,
    this.onFacebook,
    this.onEmail,
    this.onPhone,
  });

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 32),
      children: [
        const Text(
          'Creator account',
          style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 8),
        const Text(
          'Register as a creator, or sign in to manage your profile.',
          style: TextStyle(color: MarketplaceTheme.muted, fontSize: 15),
        ),
        const SizedBox(height: 8),
        const Text(
          'Anyone can browse and book without signing in. Signing in is only for creators: your bookings, your profile, your verified numbers.',
          style: TextStyle(color: MarketplaceTheme.muted, fontSize: 14),
        ),
        if (error != null) ...[
          const SizedBox(height: 16),
          AuthErrorCard(error!),
        ],
        const SizedBox(height: 24),
        _AuthOptionTile(
          icon: Icons.email_outlined,
          label: 'Continue with Email',
          onTap: onEmail,
        ),
        const SizedBox(height: 12),
        _AuthOptionTile(
          icon: Icons.login,
          label: 'Sign in with Google',
          note: googleReady == false ? 'Not set up yet' : null,
          onTap: googleReady == true ? onGoogle : null,
        ),
        const SizedBox(height: 12),
        _AuthOptionTile(
          icon: Icons.facebook,
          label: 'Continue with Facebook',
          note: facebookReady == false ? 'Not set up yet' : null,
          onTap: facebookReady == true ? onFacebook : null,
        ),
        const SizedBox(height: 12),
        _AuthOptionTile(
          icon: Icons.phone_outlined,
          label: 'Continue with Phone',
          onTap: onPhone,
        ),
        const SizedBox(height: 16),
        const Text(
          'Google sign-in also connects your YouTube channel (read-only): subscriber count and total views are fetched live and shown as verified. Instagram connects after you create your profile — it verifies your monthly views live from Meta insights.',
          style: TextStyle(color: MarketplaceTheme.muted, fontSize: 12),
        ),
      ],
    );
  }
}

/// Email sign-in / registration: one form, one primary button.
/// The mode toggle is a quiet text link under the button — never a
/// second button with the same label as the primary action.
class EmailAuthScreen extends StatefulWidget {
  const EmailAuthScreen({super.key});
  @override
  State<EmailAuthScreen> createState() => _EmailAuthScreenState();
}

class _EmailAuthScreenState extends State<EmailAuthScreen> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _create = true;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  void _fail(Object e) {
    final msg = e is FirebaseAuthException
        ? (e.message ?? 'Sign-in failed (${e.code}).')
        : e.toString().replaceFirst('Exception: ', '');
    setState(() {
      _error = msg;
      _busy = false;
    });
  }

  Future<void> _submit() async {
    final email = _email.text.trim();
    final password = _password.text;
    if (!email.contains('@') || password.length < 6) {
      setState(() => _error =
          'Enter a valid email and a password of at least 6 characters.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (_create) {
        await AuthService.registerWithEmail(email: email, password: password);
        await AuthService.sendEmailVerification();
      } else {
        await AuthService.signInWithEmail(email: email, password: password);
      }
      // The auth stream rebuilds to the registration form / dashboard.
      if (mounted) setState(() => _busy = false);
    } catch (e) {
      _fail(e);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Continue with Email')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(24, 24, 24, 32),
        children: [
          Text(
            _create ? 'Create your account' : 'Welcome back',
            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          Text(
            _create
                ? 'Use your email to register as a creator.'
                : 'Sign in with your creator email.',
            style:
                const TextStyle(color: MarketplaceTheme.muted, fontSize: 15),
          ),
          if (_error != null) ...[
            const SizedBox(height: 16),
            AuthErrorCard(_error!),
          ],
          const SizedBox(height: 24),
          TextField(
            controller: _email,
            keyboardType: TextInputType.emailAddress,
            decoration: const InputDecoration(labelText: 'Email'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _password,
            obscureText: true,
            decoration:
                const InputDecoration(labelText: 'Password (min 6 characters)'),
          ),
          const SizedBox(height: 24),
          FilledButton(
            onPressed: _busy ? null : _submit,
            child: Text(_create ? 'Create account' : 'Sign in'),
          ),
          const SizedBox(height: 8),
          Center(
            child: TextButton(
              onPressed: _busy
                  ? null
                  : () => setState(() {
                        _create = !_create;
                        _error = null;
                      }),
              child: Text(_create
                  ? 'Already have an account? Sign in'
                  : 'New here? Create an account'),
            ),
          ),
        ],
      ),
    );
  }
}

/// Phone sign-in: one phone number, then one code. SMS codes only
/// arrive on the Blaze (paid) plan; this project stays on Spark, so
/// the note says so plainly instead of letting the button fail blind.
class PhoneAuthScreen extends StatefulWidget {
  const PhoneAuthScreen({super.key});
  @override
  State<PhoneAuthScreen> createState() => _PhoneAuthScreenState();
}

class _PhoneAuthScreenState extends State<PhoneAuthScreen> {
  final _phone = TextEditingController();
  final _smsCode = TextEditingController();
  String _step = 'enter'; // enter | code
  String? _verificationId;
  int? _resendToken;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _phone.dispose();
    _smsCode.dispose();
    super.dispose();
  }

  /// Plain-language mapping, including the Spark-plan SMS block.
  String _phoneError(FirebaseAuthException e) {
    if (e.code == 'billing-not-enabled' ||
        e.message?.contains('billing') == true ||
        e.code == 'operation-not-allowed') {
      return 'Phone SMS is not available: Firebase sends real SMS codes only on the Blaze (paid) plan. This project stays on the free Spark plan, so use email, Google or Facebook sign-in instead.';
    }
    if (e.code == 'invalid-phone-number') {
      return 'That phone number does not look right. Use +91 followed by your 10-digit number.';
    }
    if (e.code == 'too-many-requests') {
      return 'Too many attempts. Wait a while and try again.';
    }
    if (e.code == 'invalid-verification-code') {
      return 'Wrong code. Check the SMS and try again.';
    }
    return e.message ?? 'Phone sign-in failed (${e.code}).';
  }

  void _fail(Object e) {
    final msg = e is FirebaseAuthException
        ? _phoneError(e)
        : e.toString().replaceFirst('Exception: ', '');
    setState(() {
      _error = msg;
      _busy = false;
    });
  }

  String _normalizePhone(String raw) {
    final digits = raw.replaceAll(RegExp(r'[^0-9]'), '');
    if (raw.trim().startsWith('+')) return '+$digits';
    if (digits.length == 10) return '+91$digits';
    return raw.trim();
  }

  Future<void> _sendCode() async {
    final phone = _normalizePhone(_phone.text);
    if (!RegExp(r'^\+\d{11,15}$').hasMatch(phone)) {
      setState(() => _error =
          'Enter your mobile number with country code, e.g. +919876543210.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await AuthService.sendPhoneCode(
        phoneNumber: phone,
        onCodeSent: (verificationId, resendToken) {
          if (!mounted) return;
          setState(() {
            _verificationId = verificationId;
            _resendToken = resendToken;
            _step = 'code';
            _busy = false;
          });
        },
        onFailed: (e) {
          if (mounted) _fail(e);
        },
        onAutoVerified: (credential) async {
          try {
            await FirebaseAuth.instance.signInWithCredential(credential);
          } catch (e) {
            if (mounted) _fail(e);
          }
        },
        forceResendingToken: _resendToken,
      );
    } catch (e) {
      _fail(e);
    }
  }

  Future<void> _verifyCode() async {
    if (_verificationId == null || _smsCode.text.trim().length < 4) {
      setState(() => _error = 'Enter the 6-digit code from the SMS.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await AuthService.verifyPhoneCode(
        verificationId: _verificationId!,
        smsCode: _smsCode.text.trim(),
      );
      if (mounted) setState(() => _busy = false);
    } catch (e) {
      _fail(e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final codeStep = _step == 'code';
    return Scaffold(
      appBar: AppBar(title: const Text('Continue with Phone')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(24, 24, 24, 32),
        children: [
          Text(
            codeStep ? 'Enter the code' : 'Your mobile number',
            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          Text(
            codeStep
                ? 'We sent a 6-digit code by SMS.'
                : 'We will send a 6-digit code by SMS.',
            style:
                const TextStyle(color: MarketplaceTheme.muted, fontSize: 15),
          ),
          if (_error != null) ...[
            const SizedBox(height: 16),
            AuthErrorCard(_error!),
          ],
          const SizedBox(height: 24),
          if (!codeStep) ...[
            TextField(
              controller: _phone,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(
                labelText: 'Mobile number',
                hintText: '+919876543210',
              ),
            ),
            const SizedBox(height: 24),
            FilledButton(
              onPressed: _busy ? null : _sendCode,
              child: const Text('Send code'),
            ),
          ] else ...[
            TextField(
              controller: _smsCode,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: '6-digit code from SMS',
              ),
            ),
            const SizedBox(height: 24),
            FilledButton(
              onPressed: _busy ? null : _verifyCode,
              child: const Text('Verify code'),
            ),
            const SizedBox(height: 8),
            Center(
              child: TextButton(
                onPressed: _busy ? null : _sendCode,
                child: const Text('Resend code'),
              ),
            ),
          ],
          const SizedBox(height: 16),
          const Text(
            'Phone SMS: Firebase sends real SMS codes only on the Blaze (paid) plan. This project stays on the free Spark plan, so SMS codes will not arrive. Email, Google and Facebook sign-in work free today.',
            style: TextStyle(color: MarketplaceTheme.muted, fontSize: 12),
          ),
        ],
      ),
    );
  }
}
