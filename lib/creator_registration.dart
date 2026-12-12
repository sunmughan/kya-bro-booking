// Creator account in the public app: login, registration, dashboard,
// profile editing. The public app is both the booking app for the
// public AND the creator's own profile manager.
//
// Login options (all free on the Spark plan except phone SMS, see the
// note on the phone card): Phone OTP, email + verification, Sign in
// with Google (youtube.readonly + yt-analytics.readonly scopes —
// fetches the creator's YouTube channel stats and 30-day Analytics),
// Facebook login, Instagram connect via Meta (after registration — it
// verifies monthly views live from Meta insights), and Facebook Page
// connect (Page insights + post totals). No permission is asked at app
// start; every sign-in starts from a tap on this screen.

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'auth_service.dart';
import 'creator_logic.dart';
import 'firestore_service.dart';
import 'functions_service.dart';
import 'marketplace_models.dart';
import 'marketplace_service.dart';
import 'models.dart';
import 'payment_service.dart';
import 'upi_service.dart';
import 'youtube_service.dart';

/// Entry point: signed-in creator without a profile -> registration
/// form; signed-in creator with a profile -> dashboard; anyone else ->
/// the login options. [onOpen] routes a booking tap to its campaign
/// detail screen (same contract as the marketplace pages).
class CreatorAccountPage extends StatefulWidget {
  final void Function(String screen, String? refId)? onOpen;
  const CreatorAccountPage({super.key, this.onOpen});
  @override
  State<CreatorAccountPage> createState() => _CreatorAccountPageState();
}

class _CreatorAccountPageState extends State<CreatorAccountPage> {
  final _phone = TextEditingController();
  final _smsCode = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  String _phoneStep = 'enter'; // enter | code
  String? _verificationId;
  int? _resendToken;
  bool _emailCreate = true;
  bool _busy = false;
  String? _error;
  YoutubeChannelStats? _pendingYoutube;
  String? _prefillName;

  @override
  void dispose() {
    _phone.dispose();
    _smsCode.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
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

  String _normalizePhone(String raw) {
    final digits = raw.replaceAll(RegExp(r'[^0-9]'), '');
    if (raw.trim().startsWith('+')) return '+$digits';
    if (digits.length == 10) return '+91$digits';
    return raw.trim();
  }

  Future<void> _sendPhoneCode() async {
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
            _phoneStep = 'code';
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

  Future<void> _verifyPhoneCode() async {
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

  Future<void> _submitEmail() async {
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
      if (_emailCreate) {
        await AuthService.registerWithEmail(email: email, password: password);
        await AuthService.sendEmailVerification();
        // The auth stream rebuilds to the registration form; the
        // dashboard shows the email verification state and lets the
        // creator resend / re-check it there.
        if (mounted) setState(() => _busy = false);
      } else {
        await AuthService.signInWithEmail(email: email, password: password);
        if (mounted) setState(() => _busy = false);
      }
    } catch (e) {
      _fail(e);
    }
  }

  Future<void> _signInWithGoogle() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final settings = await FirestoreService.settingsOnce();
      final webClientId = settings.googleWebClientId;
      if (webClientId == null) {
        throw StateError(
          'Google sign-in is not configured yet. The owner must add the OAuth web client ID in content/settings (see README "Creator registration").',
        );
      }
      final result =
          await AuthService.signInWithGoogle(serverClientId: webClientId);
      setState(() => _prefillName = result.displayName);
      if (result.accessToken != null) {
        try {
          final stats =
              await YoutubeService.fetchMyChannel(result.accessToken!);
          if (mounted) setState(() => _pendingYoutube = stats);
        } catch (e) {
          // Channel fetch is best-effort at sign-in; the dashboard has a
          // Connect YouTube button that retries it any time.
          if (mounted) {
            setState(() => _error =
                'Signed in with Google, but YouTube channel stats could not be read: $e');
          }
        }
      }
      if (mounted) setState(() => _busy = false);
    } catch (e) {
      _fail(e);
    }
  }

  Future<void> _signInWithFacebook() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final settings = await FirestoreService.settingsOnce();
      if (settings.metaAppId == null) {
        throw StateError(
          'Facebook login is not configured yet. The owner must add the Meta App ID in content/settings (see README "Creator registration").',
        );
      }
      final result = await AuthService.signInWithFacebook();
      if (mounted) {
        setState(() {
          _prefillName = result.name;
          _busy = false;
        });
      }
    } catch (e) {
      _fail(e);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Creator account')),
      body: StreamBuilder<User?>(
        stream: AuthService.authStateChanges(),
        builder: (c, snap) {
          final user = snap.data;
          if (user == null || user.isAnonymous) {
            return _loginView();
          }
          return StreamBuilder<Map<String, dynamic>?>(
            stream: FirestoreService.creatorProfileStream(user.uid),
            builder: (c, psnap) {
              final data = psnap.data;
              if (data == null) {
                return CreatorRegistrationForm(
                  uid: user.uid,
                  prefillName: _prefillName,
                  pendingYoutube: _pendingYoutube,
                );
              }
              return CreatorDashboardPage(
                uid: user.uid,
                creator: Creator.fromMap(user.uid, data),
                onOpen: widget.onOpen,
              );
            },
          );
        },
      ),
    );
  }

  Widget _loginView() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text(
          'Register as a creator, or sign in to manage your profile.',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 8),
        const Text(
          'Anyone can browse and book without signing in. Signing in is only for creators: your bookings, your profile, your verified numbers.',
          style: TextStyle(color: Colors.grey),
        ),
        if (_error != null) ...[
          const SizedBox(height: 12),
          Card(
            color: Colors.red.shade50,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text(_error!, style: const TextStyle(color: Colors.red)),
            ),
          ),
        ],
        const SizedBox(height: 16),
        const Text('Phone OTP',
            style: TextStyle(fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        TextField(
          controller: _phone,
          keyboardType: TextInputType.phone,
          decoration: const InputDecoration(
            labelText: 'Mobile number',
            hintText: '+919876543210',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 8),
        if (_phoneStep == 'code')
          TextField(
            controller: _smsCode,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: '6-digit code from SMS',
              border: OutlineInputBorder(),
            ),
          ),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(
            child: FilledButton(
              onPressed: _busy
                  ? null
                  : _phoneStep == 'code'
                      ? _verifyPhoneCode
                      : _sendPhoneCode,
              child: Text(_phoneStep == 'code' ? 'Verify code' : 'Send code'),
            ),
          ),
          if (_phoneStep == 'code') ...[
            const SizedBox(width: 8),
            TextButton(
              onPressed: _busy ? null : _sendPhoneCode,
              child: const Text('Resend'),
            ),
          ],
        ]),
        const SizedBox(height: 6),
        const Text(
          'Phone SMS: Firebase sends real SMS codes only on the Blaze (paid) plan. This project stays on the free Spark plan, so SMS codes will not arrive. Email, Google and Facebook sign-in below work free today.',
          style: TextStyle(color: Colors.grey, fontSize: 12),
        ),
        const SizedBox(height: 16),
        const Text('Email', style: TextStyle(fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        TextField(
          controller: _email,
          keyboardType: TextInputType.emailAddress,
          decoration: const InputDecoration(
            labelText: 'Email',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _password,
          obscureText: true,
          decoration: const InputDecoration(
            labelText: 'Password (min 6 characters)',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 8),
        Row(children: [
          ChoiceChip(
            label: const Text('Create account'),
            selected: _emailCreate,
            onSelected: (_) => setState(() => _emailCreate = true),
          ),
          const SizedBox(width: 8),
          ChoiceChip(
            label: const Text('Sign in'),
            selected: !_emailCreate,
            onSelected: (_) => setState(() => _emailCreate = false),
          ),
        ]),
        const SizedBox(height: 8),
        FilledButton(
          onPressed: _busy ? null : _submitEmail,
          child: Text(_emailCreate ? 'Create account' : 'Sign in with email'),
        ),
        const SizedBox(height: 16),
        const Text('Or continue with',
            style: TextStyle(fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        FilledButton.icon(
          onPressed: _busy ? null : _signInWithGoogle,
          icon: const Icon(Icons.login),
          label: const Text('Sign in with Google'),
        ),
        const SizedBox(height: 8),
        FilledButton.icon(
          onPressed: _busy ? null : _signInWithFacebook,
          icon: const Icon(Icons.facebook),
          label: const Text('Continue with Facebook'),
        ),
        const SizedBox(height: 8),
        const Text(
          'Google sign-in also connects your YouTube channel (read-only): subscriber count and total views are fetched live and shown as verified. Instagram connects after you create your profile — it verifies your monthly views live from Meta insights.',
          style: TextStyle(color: Colors.grey, fontSize: 12),
        ),
      ],
    );
  }
}

// ---------------- Registration / edit form ----------------

/// All fields the user ordered, in one form. Used for first registration
/// and for editing (pass [existing]). Monthly views: preset chips PLUS a
/// free input; the free input wins when it parses. Nothing typed here is
/// ever shown as verified — verification comes only from a live connect.
class CreatorRegistrationForm extends StatefulWidget {
  final String uid;
  final Creator? existing;
  final String? prefillName;
  final YoutubeChannelStats? pendingYoutube;
  // Private contact (WhatsApp + email) from creators/<uid>/private/
  // contact. Only the owner + Super Admin can read it, so it is passed
  // in rather than read from the public creator doc.
  final Map<String, dynamic>? privateContact;
  const CreatorRegistrationForm({
    super.key,
    required this.uid,
    this.existing,
    this.prefillName,
    this.pendingYoutube,
    this.privateContact,
  });
  @override
  State<CreatorRegistrationForm> createState() =>
      _CreatorRegistrationFormState();
}

class _CreatorRegistrationFormState extends State<CreatorRegistrationForm> {
  late final TextEditingController _name;
  late final TextEditingController _username;
  late final TextEditingController _mobile;
  late final TextEditingController _whatsapp;
  late final TextEditingController _upi;
  late final TextEditingController _instagram;
  late final TextEditingController _youtube;
  late final TextEditingController _facebook;
  late final TextEditingController _otherSocial;
  late final TextEditingController _portfolio;
  late final TextEditingController _city;
  late final TextEditingController _category;
  late final TextEditingController _viewsFree;
  String? _selectedPreset;
  // Services the creator offers. Empty in the stored doc means "not set
  // yet", which the public profile treats as all three.
  late final Set<String> _services;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _name = TextEditingController(
      text: e?.displayName ?? widget.prefillName ?? '',
    );
    _username = TextEditingController(text: e?.username ?? '');
    _mobile = TextEditingController(text: e?.phone ?? '');
    _whatsapp = TextEditingController(
      text: (widget.privateContact?['whatsapp'] as String?) ?? '',
    );
    _upi = TextEditingController(text: e?.upiId ?? '');
    _services = (e == null || e.services.isEmpty)
        ? Set.of(creatorServiceOptions)
        : Set.of(e.services);
    _instagram = TextEditingController(
      text: (e?.instagramUsername ?? e?.handle ?? '').replaceAll('@', ''),
    );
    _youtube = TextEditingController(text: e?.youtube ?? '');
    _facebook = TextEditingController(text: e?.facebook ?? '');
    _otherSocial = TextEditingController(text: e?.otherSocial ?? '');
    _portfolio = TextEditingController(text: e?.portfolioUrl ?? '');
    _city = TextEditingController(text: e?.city ?? '');
    _category = TextEditingController(text: e?.category ?? '');
    _viewsFree = TextEditingController(
      text: e?.selfReportedMonthViews == null
          ? ''
          : e!.selfReportedMonthViews.toString(),
    );
    _selectedPreset = e?.selfReportedMonthViewsLabel;
  }

  @override
  void dispose() {
    for (final c in [
      _name,
      _username,
      _mobile,
      _whatsapp,
      _upi,
      _instagram,
      _youtube,
      _facebook,
      _otherSocial,
      _portfolio,
      _city,
      _category,
      _viewsFree,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  String _normalizePhone(String raw) {
    final digits = raw.replaceAll(RegExp(r'[^0-9]'), '');
    if (raw.trim().startsWith('+')) return '+$digits';
    if (digits.length == 10) return '+91$digits';
    return raw.trim();
  }

  Future<void> _save() async {
    final user = AuthService.currentUser;
    if (user == null) {
      setState(() => _error = 'You are not signed in. Sign in first.');
      return;
    }
    final name = _name.text.trim();
    final username = normalizeUsername(_username.text);
    final mobile = _normalizePhone(_mobile.text);
    if (name.isEmpty) {
      setState(() => _error = 'Enter your name.');
      return;
    }
    if (!isValidUsername(username)) {
      setState(() => _error =
          'Username must be 3–30 characters: letters, digits, dot or underscore only.');
      return;
    }
    if (!RegExp(r'^\+\d{11,15}$').hasMatch(mobile)) {
      setState(() => _error =
          'Enter your mobile number with country code, e.g. +919876543210.');
      return;
    }
    final upi = _upi.text.trim();
    if (upi.isNotEmpty && !isValidUpiId(upi)) {
      setState(() => _error =
          'UPI ID looks wrong. It should read like name@bank.');
      return;
    }
    final freeViews = parseViewsInput(_viewsFree.text);
    final presetViews = _selectedPreset == null
        ? null
        : viewsPresetOptions[_selectedPreset];
    final selfViews = freeViews ?? presetViews;
    final selfLabel = freeViews != null
        ? _viewsFree.text.trim()
        : _selectedPreset;
    final instagramHandle = _instagram.text.trim().replaceAll('@', '');
    final yt = widget.pendingYoutube;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final phoneVerified = user.providerData
          .any((p) => p.providerId == 'phone');
      final data = <String, dynamic>{
        'displayName': name,
        'creatorName': name,
        'handle':
            instagramHandle.isEmpty ? '@$username' : '@$instagramHandle',
        'city': _city.text.trim(),
        'category': _category.text.trim(),
        'phone': mobile,
        'upiId': upi.isEmpty ? null : upi,
        'services': _services.toList(),
        'instagramHandle': instagramHandle,
        'instagramUsername': instagramHandle,
        'youtube': _youtube.text.trim(),
        'facebook': _facebook.text.trim(),
        'otherSocial': _otherSocial.text.trim(),
        'portfolioUrl': _portfolio.text.trim(),
        'phoneVerified': phoneVerified,
        'emailVerified': user.emailVerified,
        'selfReportedMonthViews': selfViews,
        'selfReportedMonthViewsLabel': selfLabel,
        if (yt != null) ...{
          'youtubeChannelId': yt.channelId,
          'youtubeChannelTitle': yt.title,
          'youtubeSubscribers': yt.subscribers,
          'youtubeTotalViews': yt.totalViews,
          'youtubeUpdatedAt': DateTime.now().toIso8601String(),
        },
      };
      await FirestoreService.saveCreatorRegistration(
        uid: widget.uid,
        username: username,
        data: data,
        previousUsername: widget.existing?.username,
      );
      // WhatsApp + email are private: they live in the owner-only
      // subcollection, never in the public creator doc.
      await FirestoreService.saveCreatorPrivateContact(widget.uid, {
        'whatsapp': _whatsapp.text.trim(),
        'email': user.email,
      });
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Profile saved.')),
      );
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e.toString().replaceFirst('Exception: ', '');
        });
      }
    }
  }

  Widget _field(
    TextEditingController c,
    String label, {
    String? hint,
    TextInputType? keyboard,
  }) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextField(
          controller: c,
          keyboardType: keyboard,
          decoration: InputDecoration(
            labelText: label,
            hintText: hint,
            border: const OutlineInputBorder(),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final user = AuthService.currentUser;
    final editing = widget.existing != null;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          editing ? 'Edit your profile' : 'Register as a creator',
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 8),
        if (user?.email != null) Text('Signed in as ${user!.email}'),
        if (user?.phoneNumber != null)
          Text('Phone: ${user!.phoneNumber} (verified)'),
        if (widget.pendingYoutube != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              'YouTube connected: ${widget.pendingYoutube!.title} — '
              '${widget.pendingYoutube!.subscribers ?? 'hidden'} subscribers, '
              '${widget.pendingYoutube!.totalViews ?? 'hidden'} total views. Saved with your profile as verified.',
            ),
          ),
        if (_error != null) ...[
          const SizedBox(height: 12),
          Card(
            color: Colors.red.shade50,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text(_error!, style: const TextStyle(color: Colors.red)),
            ),
          ),
        ],
        const SizedBox(height: 16),
        _field(_name, 'Name *'),
        _field(
          _username,
          'Desired username *',
          hint: 'unique, 3–30 characters, letters/digits/dot/underscore',
        ),
        _field(
          _mobile,
          'Mobile number *',
          hint: '+919876543210',
          keyboard: TextInputType.phone,
        ),
        _field(
          _whatsapp,
          'WhatsApp number',
          hint: 'leave blank to use your mobile number',
          keyboard: TextInputType.phone,
        ),
        _field(
          _upi,
          'Your UPI ID',
          hint: 'name@bank — booking payments go directly to this UPI',
        ),
        const SizedBox(height: 4),
        const Text('Services you offer',
            style: TextStyle(fontWeight: FontWeight.bold)),
        const SizedBox(height: 4),
        Wrap(
          spacing: 8,
          children: creatorServiceOptions.map((s) {
            final on = _services.contains(s);
            return FilterChip(
              label: Text(s),
              selected: on,
              onSelected: (_) => setState(() {
                if (on) {
                  _services.remove(s);
                } else {
                  _services.add(s);
                }
              }),
            );
          }).toList(),
        ),
        const SizedBox(height: 12),
        _field(_instagram, 'Instagram handle', hint: 'username, without @'),
        _field(_youtube, 'YouTube', hint: 'channel link or handle'),
        _field(_facebook, 'Facebook', hint: 'profile or page link'),
        _field(_otherSocial, 'Other social media',
            hint: 'any other profile link'),
        _field(_portfolio, 'Portfolio link / website',
            hint: 'https://…', keyboard: TextInputType.url),
        _field(_city, 'City', hint: 'Durg, Bhilai…'),
        _field(_category, 'Category', hint: 'Comedy, dance, food…'),
        const SizedBox(height: 4),
        const Text('Monthly average views',
            style: TextStyle(fontWeight: FontWeight.bold)),
        const SizedBox(height: 4),
        const Text(
          'Pick a range, or type your own number. What you type here is shown as self-reported until you connect Instagram — only a live Meta fetch marks it verified.',
          style: TextStyle(color: Colors.grey, fontSize: 12),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: viewsPresetOptions.keys.map((label) {
            return ChoiceChip(
              label: Text(label),
              selected: _selectedPreset == label,
              onSelected: (_) => setState(() {
                _selectedPreset = _selectedPreset == label ? null : label;
              }),
            );
          }).toList(),
        ),
        const SizedBox(height: 12),
        _field(
          _viewsFree,
          'Or type your exact monthly views',
          hint: 'e.g. 25000 or 25k',
          keyboard: TextInputType.number,
        ),
        const SizedBox(height: 4),
        FilledButton(
          onPressed: _busy ? null : _save,
          child: Text(editing ? 'Save changes' : 'Create my profile'),
        ),
      ],
    );
  }
}

// ---------------- Creator dashboard ----------------

/// After login, a creator sees ALL their bookings in one place:
/// upcoming, past, and the status of each. Reads the SAME bookings
/// collection the public booking flow writes — no second store.
class CreatorDashboardPage extends StatefulWidget {
  final String uid;
  final Creator creator;
  final void Function(String screen, String? refId)? onOpen;
  const CreatorDashboardPage({
    super.key,
    required this.uid,
    required this.creator,
    this.onOpen,
  });
  @override
  State<CreatorDashboardPage> createState() => _CreatorDashboardPageState();
}

class _CreatorDashboardPageState extends State<CreatorDashboardPage> {
  bool _busy = false;
  final PaymentService _payment = PaymentService();

  @override
  void initState() {
    super.initState();
    _payment.init();
  }

  @override
  void dispose() {
    _payment.dispose();
    super.dispose();
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  /// Listing fee via Razorpay to the platform account. The order and the
  /// verification both run server-side (Worker); only a verified payment
  /// marks the listing paid.
  Future<void> _payListingFee(int fee) async {
    if (fee <= 0) return;
    setState(() => _busy = true);
    try {
      final order = await FunctionsService.createListingFeeOrder(
          creatorId: widget.uid);
      final orderId = order['orderId'] as String?;
      final keyId = order['keyId'] as String?;
      if (orderId == null || keyId == null) {
        throw Exception(
            'Server did not return an order. ${order['message'] ?? ''}');
      }
      _payment.onSuccess = (pid, oid, sig) async {
        try {
          final v = await FunctionsService.verifyListingFeePayment(
            creatorId: widget.uid,
            paymentId: pid,
            orderId: oid,
            signature: sig,
          );
          _snack(v['verified'] == true
              ? 'Listing fee paid. Your profile is listed.'
              : 'Payment could not be verified. Listing not marked paid.');
        } catch (e) {
          _snack('Verification pending: $e');
        } finally {
          if (mounted) setState(() => _busy = false);
        }
      };
      _payment.onFailure = (m) {
        _snack('Payment: $m');
        if (mounted) setState(() => _busy = false);
      };
      final opened = _payment.openCheckoutWithOrder(
        keyId: keyId,
        orderId: orderId,
        amountInr: fee.toDouble(),
        bookingId: 'listing_${widget.uid}',
        name: widget.creator.displayName,
      );
      if (!opened) {
        _snack('Checkout could not open.');
        if (mounted) setState(() => _busy = false);
      }
    } catch (e) {
      _snack('Listing fee failed: $e');
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Booking status change from the creator side. Postponed /
  /// rescheduled free the slot again. Both sides get an inbox item.
  Future<void> _setBookingStatus(Booking b, String status) async {
    setState(() => _busy = true);
    try {
      if (status == 'postponed' || status == 'rescheduled') {
        await FirestoreService.postponeBooking(b.id, b.slotId, status);
      } else {
        await FirestoreService.setBookingStatus(b.id, status);
      }
      await MarketplaceService.notifyBookingChange(
        bookingId: b.id,
        creatorUid: widget.uid,
        clientUid: b.clientUid,
        title: 'Booking $status',
        body: '${b.name} — ${b.slotDate} ${b.slotStart} is now $status.',
      );
      _snack('Booking $status.');
    } catch (e) {
      _snack('Update failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// The creator confirms a UPI payment arrived. A UPI intent has no
  /// webhook, so this confirmation is the only thing that flips a
  /// booking to paid — the app return alone never does.
  Future<void> _confirmPayment(Booking b) async {
    setState(() => _busy = true);
    try {
      await FirestoreService.setBookingPaymentStatus(b.id, 'paid');
      await MarketplaceService.notifyBookingChange(
        bookingId: b.id,
        creatorUid: widget.uid,
        clientUid: b.clientUid,
        title: 'Payment received',
        body:
            '${b.name} — ${b.slotDate} ${b.slotStart} payment confirmed by the creator.',
      );
      _snack('Payment confirmed.');
    } catch (e) {
      _snack('Update failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _connectInstagram() async {
    setState(() => _busy = true);
    try {
      final url = await FunctionsService.getCreatorInstagramConnectUrl(
        widget.uid,
      );
      final uri = Uri.parse(url);
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      }
      _snack(
        'Meta login opened in your browser. Log in, approve, then come back here and tap Refresh Instagram stats.',
      );
    } catch (e) {
      _snack('Instagram connect failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _refreshInstagram() async {
    setState(() => _busy = true);
    try {
      final result =
          await FunctionsService.refreshCreatorInstagramStats(widget.uid);
      final status = result['status'];
      if (status == 'ok') {
        _snack(
          'Verified from Meta: ${result['followersCount'] ?? '—'} followers, '
          '${result['monthlyViews'] ?? '—'} monthly views (last 30 days).',
        );
      } else {
        _snack('Instagram refresh: ${result['message'] ?? status ?? 'failed'}');
      }
    } catch (e) {
      _snack('Instagram refresh failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _connectFacebook() async {
    setState(() => _busy = true);
    try {
      final url = await FunctionsService.getCreatorFacebookConnectUrl(
        widget.uid,
      );
      final uri = Uri.parse(url);
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      }
      _snack(
        'Meta login opened in your browser. Log in, pick your Facebook Page, then come back here and tap Refresh Facebook stats.',
      );
    } catch (e) {
      _snack('Facebook connect failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _refreshFacebook() async {
    setState(() => _busy = true);
    try {
      final result =
          await FunctionsService.refreshCreatorFacebookStats(widget.uid);
      final status = result['status'];
      if (status == 'ok') {
        _snack(
          'Verified from Meta: ${result['followers'] ?? '—'} Page followers, '
          '${result['views30d'] ?? '—'} views (last 30 days).',
        );
      } else {
        _snack('Facebook refresh: ${result['message'] ?? status ?? 'failed'}');
      }
    } catch (e) {
      _snack('Facebook refresh failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _connectYoutube() async {
    setState(() => _busy = true);
    try {
      final settings = await FirestoreService.settingsOnce();
      final webClientId = settings.googleWebClientId;
      if (webClientId == null) {
        throw StateError(
          'Google sign-in is not configured yet. The owner must add the OAuth web client ID in content/settings.',
        );
      }
      final result =
          await AuthService.signInWithGoogle(serverClientId: webClientId);
      if (result.accessToken == null) {
        throw StateError('Google did not return an access token.');
      }
      final stats =
          await YoutubeService.fetchMyChannel(result.accessToken!);
      final fields = <String, dynamic>{
        'youtubeChannelId': stats.channelId,
        'youtubeChannelTitle': stats.title,
        'youtubeSubscribers': stats.subscribers,
        'youtubeTotalViews': stats.totalViews,
        'youtubeUpdatedAt': DateTime.now().toIso8601String(),
      };
      // Analytics (last 30 days, ending yesterday — Analytics data lags
      // ~1-2 days). When the token lacks the yt-analytics.readonly
      // scope (older sign-in), the channel stats above are still saved
      // and the creator is told to sign in again and approve it.
      String analyticsNote = '';
      try {
        final now = DateTime.now();
        final end = DateTime(now.year, now.month, now.day - 1);
        final start = DateTime(end.year, end.month, end.day - 29);
        final analytics = await YoutubeService.fetchChannelAnalytics(
          result.accessToken!,
          start: start,
          end: end,
        );
        fields.addAll({
          'youtubeViews30d': analytics.views,
          'youtubeWatchMinutes30d': analytics.watchMinutes,
          'youtubeLikes30d': analytics.likes,
          'youtubeComments30d': analytics.comments,
          'youtubeShares30d': analytics.shares,
          'youtubeSubscribersGained30d': analytics.subscribersGained,
          'youtubeSubscribersLost30d': analytics.subscribersLost,
          'youtubeAddedToPlaylists30d': analytics.addedToPlaylists,
          'youtubeAverageViewSeconds30d': analytics.averageViewSeconds,
          'youtubeDaily': analytics.asDailyMaps,
        });
        analyticsNote =
            ' ${analytics.views} views and ${formatWatchTime(analytics.watchMinutes)} watched in the last 30 days.';
      } catch (_) {
        analyticsNote =
            ' Analytics needs the YouTube Analytics permission — sign in again and approve it.';
      }
      await FirestoreService.saveCreatorAnalytics(widget.uid, fields);
      _snack(
        'YouTube verified: ${stats.title} — ${stats.subscribers ?? 'hidden'} subscribers, ${stats.totalViews ?? 'hidden'} total views.$analyticsNote',
      );
    } catch (e) {
      _snack('YouTube connect failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _chip(String label, bool ok) => Chip(
        label: Text(label, style: const TextStyle(fontSize: 12)),
        backgroundColor: ok ? Colors.green.shade100 : Colors.amber.shade100,
      );

  Widget _metricRow(String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(children: [
          Expanded(
            child: Text(label,
                style: const TextStyle(color: Colors.grey, fontSize: 13)),
          ),
          Text(value,
              style:
                  const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
        ]),
      );

  /// One platform's 30-day growth block: totals + the last 7 days as
  /// plain rows. [dayLine] turns one daily row into its line of text;
  /// platforms report different fields per day, so the caller owns it.
  /// Empty (no totals and no daily rows) renders nothing.
  Widget _growthBlock(
    String title,
    List<Widget> totals,
    List<Map<String, dynamic>> daily,
    String Function(Map<String, dynamic>) dayLine,
  ) {
    if (totals.isEmpty && daily.isEmpty) return const SizedBox.shrink();
    final recent = daily.reversed.take(7).toList().reversed.toList();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title,
                style: const TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 4),
            ...totals,
            if (recent.isNotEmpty) ...[
              const SizedBox(height: 8),
              const Text('Last 7 days',
                  style:
                      TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
              ...recent.map((d) => Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Text(dayLine(d),
                        style: const TextStyle(fontSize: 13)),
                  )),
            ],
          ],
        ),
      ),
    );
  }

  /// Daily row for Instagram / Facebook: views + followers that day.
  /// Missing values are left out, never shown as zero.
  String _metaDayLine(Map<String, dynamic> d) {
    final label = formatDayLabel('${d['date'] ?? ''}');
    final views = (d['views'] as num?)?.toInt();
    final followers = (d['followers'] as num?)?.toInt();
    var line = label;
    if (views != null) line += ' · ${formatCompact(views)} views';
    if (followers != null) {
      line += ' · ${formatCompact(followers)} followers';
    }
    return line;
  }

  /// Daily row for YouTube: views + net subscribers that day.
  String _youtubeDayLine(Map<String, dynamic> d) {
    final label = formatDayLabel('${d['date'] ?? ''}');
    final views = (d['views'] as num?)?.toInt();
    final gained = (d['subscribersGained'] as num?)?.toInt() ?? 0;
    final lost = (d['subscribersLost'] as num?)?.toInt() ?? 0;
    var line = label;
    if (views != null) line += ' · ${formatCompact(views)} views';
    line += ' · ${formatSignedCompact(gained - lost)} subs';
    return line;
  }

  @override
  Widget build(BuildContext context) {
    final cr = widget.creator;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(children: [
          Expanded(
            child: Text(
              cr.displayName,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
            ),
          ),
          TextButton(
            onPressed: () async {
              await AuthService.signOut();
            },
            child: const Text('Sign out'),
          ),
        ]),
        Text('@${cr.username ?? cr.handle.replaceAll('@', '')} · ${cr.city}',
            style: const TextStyle(color: Colors.grey)),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _chip(
              cr.phoneVerified ? 'Phone verified' : 'Phone not verified',
              cr.phoneVerified,
            ),
            _chip(
              cr.emailVerified ? 'Email verified' : 'Email not verified',
              cr.emailVerified,
            ),
            _chip(
              cr.instagramConnected
                  ? 'Instagram connected'
                  : 'Instagram not connected',
              cr.instagramConnected,
            ),
            _chip(
              cr.facebookConnected
                  ? 'Facebook Page connected'
                  : 'Facebook Page not connected',
              cr.facebookConnected,
            ),
            _chip(
              cr.youtubeChannelId != null
                  ? 'YouTube connected'
                  : 'YouTube not connected',
              cr.youtubeChannelId != null,
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
            child: OutlinedButton(
              onPressed: () async {
                final contact =
                    await FirestoreService.creatorPrivateContactOnce(
                        widget.uid);
                if (!context.mounted) return;
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => Scaffold(
                      appBar: AppBar(title: const Text('Edit profile')),
                      body: CreatorRegistrationForm(
                        uid: widget.uid,
                        existing: cr,
                        privateContact: contact,
                      ),
                    ),
                  ),
                );
              },
              child: const Text('Edit profile'),
            ),
          ),
        ]),
        const SizedBox(height: 12),
        StreamBuilder<AppSettings>(
          stream: FirestoreService.settingsStream(),
          builder: (c, snap) {
            final fee = snap.data?.listingFeeInr ?? 0;
            if (cr.listingPaid) {
              return const Card(
                child: ListTile(
                  title: Text('Listing fee: paid'),
                  subtitle:
                      Text('Your profile listing fee is paid.'),
                ),
              );
            }
            if (fee <= 0) {
              return const Card(
                child: ListTile(
                  title: Text('Listing fee: none set'),
                  subtitle: Text(
                      'The owner has not set a profile-listing fee.'),
                ),
              );
            }
            return Card(
              child: ListTile(
                title: Text('Listing fee: ₹$fee'),
                subtitle: const Text(
                    'Pay once via Razorpay to the platform account to list your profile.'),
                trailing: FilledButton(
                  onPressed: _busy ? null : () => _payListingFee(fee),
                  child: const Text('Pay fee'),
                ),
              ),
            );
          },
        ),
        if (!cr.emailVerified) ...[
          const SizedBox(height: 8),
          Row(children: [
            Expanded(
              child: OutlinedButton(
                onPressed: _busy
                    ? null
                    : () async {
                        await AuthService.sendEmailVerification();
                        _snack(
                          'Verification email sent. Open it and tap the link.',
                        );
                      },
                child: const Text('Send verification email'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton(
                onPressed: _busy
                    ? null
                    : () async {
                        final verified =
                            await AuthService.reloadEmailVerified();
                        if (verified) {
                          await FirestoreService.saveCreatorAnalytics(
                            widget.uid,
                            {'emailVerified': true},
                          );
                          _snack('Email verified.');
                        } else {
                          _snack(
                            'Email is not verified yet. Tap the link in the email first.',
                          );
                        }
                      },
                child: const Text('I verified — check again'),
              ),
            ),
          ]),
        ],
        const SizedBox(height: 16),
        const Text('Connect accounts',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(
            child: FilledButton(
              onPressed: _busy ? null : _connectInstagram,
              child: const Text('Connect Instagram'),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: OutlinedButton(
              onPressed: _busy ? null : _refreshInstagram,
              child: const Text('Refresh Instagram stats'),
            ),
          ),
        ]),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(
            child: FilledButton(
              onPressed: _busy ? null : _connectFacebook,
              child: const Text('Connect Facebook Page'),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: OutlinedButton(
              onPressed: _busy ? null : _refreshFacebook,
              child: const Text('Refresh Facebook stats'),
            ),
          ),
        ]),
        const SizedBox(height: 8),
        FilledButton(
          onPressed: _busy ? null : _connectYoutube,
          child: const Text('Connect YouTube (Sign in with Google)'),
        ),
        const SizedBox(height: 8),
        const Text(
          'Instagram connect logs you in on Meta and verifies followers, monthly views, reach, likes, comments, saves, shares and plays live (last 30 days; engagement summed over your latest 25 posts). Facebook connect does the same for your Page (views, reach, followers, reactions, comments, shares — Facebook has no saves metric). YouTube connect fetches channel stats plus 30-day Analytics (views, watch time, likes, comments, shares, subscriber growth). Until Meta approves the app for creators you do not own, only testers added on the Meta app can connect — see README "Creator registration".',
          style: TextStyle(color: Colors.grey, fontSize: 12),
        ),
        const SizedBox(height: 16),
        const Text('Growth, last 30 days',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        _growthBlock(
          'Instagram',
          [
            if (cr.verifiedFollowers != null)
              _metricRow(
                'Followers',
                '${formatCompact(cr.verifiedFollowers!)}${cr.instagramFollowersGrowth30d == null ? '' : ' (${formatSignedCompact(cr.instagramFollowersGrowth30d!)})'}',
              ),
            if (cr.verifiedMonthViews != null)
              _metricRow('Monthly views',
                  formatCompact(cr.verifiedMonthViews!)),
            if (cr.instagramReach30d != null)
              _metricRow('Reach, last 30 days',
                  formatCompact(cr.instagramReach30d!)),
            if (cr.instagramProfileViews30d != null)
              _metricRow('Profile views',
                  formatCompact(cr.instagramProfileViews30d!)),
            if (cr.instagramLikes30d != null)
              _metricRow('Likes (latest 25 posts)',
                  formatCompact(cr.instagramLikes30d!)),
            if (cr.instagramComments30d != null)
              _metricRow('Comments (latest 25 posts)',
                  formatCompact(cr.instagramComments30d!)),
            if (cr.instagramSaves30d != null)
              _metricRow('Saves (latest 25 posts)',
                  formatCompact(cr.instagramSaves30d!)),
            if (cr.instagramShares30d != null)
              _metricRow('Shares (latest 25 posts)',
                  formatCompact(cr.instagramShares30d!)),
            if (cr.instagramPlays30d != null)
              _metricRow('Plays (latest 25 posts)',
                  formatCompact(cr.instagramPlays30d!)),
          ],
          cr.instagramDaily,
          _metaDayLine,
        ),
        const SizedBox(height: 8),
        _growthBlock(
          'Facebook Page',
          [
            if (cr.facebookFollowers != null)
              _metricRow(
                'Followers',
                '${formatCompact(cr.facebookFollowers!)}${cr.facebookFollowersGrowth30d == null ? '' : ' (${formatSignedCompact(cr.facebookFollowersGrowth30d!)})'}',
              ),
            if (cr.facebookViews30d != null)
              _metricRow(
                  'Views', formatCompact(cr.facebookViews30d!)),
            if (cr.facebookReach30d != null)
              _metricRow(
                  'Reach', formatCompact(cr.facebookReach30d!)),
            if (cr.facebookProfileViews30d != null)
              _metricRow('Profile views',
                  formatCompact(cr.facebookProfileViews30d!)),
            if (cr.facebookLikes30d != null)
              _metricRow('Likes (latest 25 posts)',
                  formatCompact(cr.facebookLikes30d!)),
            if (cr.facebookComments30d != null)
              _metricRow('Comments (latest 25 posts)',
                  formatCompact(cr.facebookComments30d!)),
            if (cr.facebookShares30d != null)
              _metricRow('Shares (latest 25 posts)',
                  formatCompact(cr.facebookShares30d!)),
            if (cr.facebookReactions30d != null)
              _metricRow('Reactions (latest 25 posts)',
                  formatCompact(cr.facebookReactions30d!)),
          ],
          cr.facebookDaily,
          _metaDayLine,
        ),
        const SizedBox(height: 8),
        _growthBlock(
          'YouTube',
          [
            if (cr.youtubeSubscribers != null)
              _metricRow(
                'Subscribers',
                '${formatCompact(cr.youtubeSubscribers!)}${cr.youtubeSubscribersGained30d == null || cr.youtubeSubscribersLost30d == null ? '' : ' (${formatSignedCompact(cr.youtubeSubscribersGained30d! - cr.youtubeSubscribersLost30d!)})'}',
              ),
            if (cr.youtubeTotalViews != null)
              _metricRow('Total views',
                  formatCompact(cr.youtubeTotalViews!)),
            if (cr.youtubeViews30d != null)
              _metricRow('Views, last 30 days',
                  formatCompact(cr.youtubeViews30d!)),
            if (cr.youtubeWatchMinutes30d != null)
              _metricRow('Watch time, 30 days',
                  formatWatchTime(cr.youtubeWatchMinutes30d!)),
            if (cr.youtubeLikes30d != null)
              _metricRow(
                  'Likes, 30 days', formatCompact(cr.youtubeLikes30d!)),
            if (cr.youtubeComments30d != null)
              _metricRow('Comments, 30 days',
                  formatCompact(cr.youtubeComments30d!)),
            if (cr.youtubeShares30d != null)
              _metricRow('Shares, 30 days',
                  formatCompact(cr.youtubeShares30d!)),
            if (cr.youtubeAddedToPlaylists30d != null)
              _metricRow('Added to playlists, 30 days',
                  formatCompact(cr.youtubeAddedToPlaylists30d!)),
          ],
          cr.youtubeDaily,
          _youtubeDayLine,
        ),
        const SizedBox(height: 16),
        const Text('My bookings',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        StreamBuilder<List<Booking>>(
          stream: FirestoreService.creatorBookingsStream(widget.uid),
          builder: (c, snap) {
            final split = splitBookings(snap.data ?? [], DateTime.now());
            if ((snap.data ?? []).isEmpty) {
              return const Card(
                child: ListTile(
                  title: Text('No bookings yet'),
                  subtitle: Text(
                    'When someone books you, it appears here with its status.',
                  ),
                ),
              );
            }
            final now = DateTime.now();
            final todayKey =
                '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
            final todays = (snap.data ?? [])
                .where((b) => b.slotDate == todayKey)
                .toList()
              ..sort((a, b) => a.slotStart.compareTo(b.slotStart));
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _todayCard(todays),
                const SizedBox(height: 12),
                const Text('Upcoming',
                    style: TextStyle(fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                if (split.upcoming.isEmpty)
                  const Card(
                    child: ListTile(title: Text('No upcoming bookings')),
                  )
                else
                  ...split.upcoming.map((b) => _bookingCard(b)),
                const SizedBox(height: 12),
                const Text('Past',
                    style: TextStyle(fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                if (split.past.isEmpty)
                  const Card(
                    child: ListTile(title: Text('No past bookings')),
                  )
                else
                  ...split.past.map((b) => _bookingCard(b)),
              ],
            );
          },
        ),
      ],
    );
  }

  /// Today's schedule + daily log: which hours are booked with whom,
  /// for what, and each booking's status — payment done or pending,
  /// shoot done or not, postponed or moved. While the creator is out
  /// on a shoot that hour cannot be booked; other hours stay free.
  Widget _todayCard(List<Booking> todays) {
    const hours = [
      '09:00', '10:00', '11:00', '12:00', '13:00',
      '14:00', '15:00', '16:00', '17:00', '18:00',
    ];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text("Today's schedule",
                style: TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 4),
            const Text(
              'While you are out on a shoot, that hour cannot be booked. After you return, other hours are bookable.',
              style: TextStyle(color: Colors.grey, fontSize: 12),
            ),
            const SizedBox(height: 8),
            ...hours.map((h) {
              final b =
                  todays.where((x) => x.slotStart == h).firstOrNull;
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 48,
                      child: Text(h,
                          style: const TextStyle(
                              fontWeight: FontWeight.bold)),
                    ),
                    Expanded(
                      child: Text(
                        b == null
                            ? 'Free'
                            : '${b.name} · ${b.service ?? b.type}'
                                '${b.urgent ? ' · URGENT (3X)' : ''}\n'
                                '${b.status} · payment ${b.paymentStatus}'
                                '${b.status == 'done' ? ' · shoot done' : ''}',
                        style: const TextStyle(fontSize: 13),
                      ),
                    ),
                  ],
                ),
              );
            }),
          ],
        ),
      ),
    );
  }

  Widget _bookingCard(Booking b) => Card(
        child: ListTile(
          title: Text('${b.name} · ${b.purpose}'),
          subtitle: Text(
            '${b.slotDate} ${b.slotStart}–${b.slotEnd} · ${b.service ?? b.type}${b.urgent ? ' · URGENT (3X)' : ''} · ${b.paymentStatus}'
            '${b.upiStatus == 'returned' ? ' · UPI payment returned, awaiting your confirmation' : ''}',
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (b.paymentStatus == 'pending_payment' &&
                  b.upiStatus == 'returned')
                TextButton(
                  onPressed: _busy ? null : () => _confirmPayment(b),
                  child: const Text('Confirm payment'),
                ),
              if (b.status != 'done')
                PopupMenuButton<String>(
                  onSelected: (v) => _setBookingStatus(b, v),
                  itemBuilder: (_) => const [
                    PopupMenuItem(
                        value: 'done', child: Text('Mark shoot done')),
                    PopupMenuItem(
                        value: 'confirmed', child: Text('Confirm')),
                    PopupMenuItem(
                        value: 'postponed',
                        child: Text('Postpone (frees the slot)')),
                    PopupMenuItem(
                        value: 'rescheduled',
                        child:
                            Text('Move to another time (frees the slot)')),
                  ],
                )
              else
                Chip(label: Text(b.status)),
            ],
          ),
          onTap: widget.onOpen == null
              ? null
              : () => widget.onOpen!('campaign', b.id),
        ),
      );
}
