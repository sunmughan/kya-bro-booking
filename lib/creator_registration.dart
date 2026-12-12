// Creator account in the public app: login, registration, dashboard,
// profile editing. The public app is both the booking app for the
// public AND the creator's own profile manager.
//
// Login options (all free on the Spark plan except phone SMS, see the
// note on the phone card): Phone OTP, email + verification, Sign in
// with Google (youtube.readonly scope — fetches the creator's YouTube
// channel stats), Facebook login, and Instagram connect via Meta (after
// registration — it verifies monthly views live from Meta insights).
// No permission is asked at app start; every sign-in starts from a tap
// on this screen.

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'auth_service.dart';
import 'creator_logic.dart';
import 'firestore_service.dart';
import 'functions_service.dart';
import 'marketplace_models.dart';
import 'models.dart';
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
  const CreatorRegistrationForm({
    super.key,
    required this.uid,
    this.existing,
    this.prefillName,
    this.pendingYoutube,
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
  late final TextEditingController _instagram;
  late final TextEditingController _youtube;
  late final TextEditingController _facebook;
  late final TextEditingController _otherSocial;
  late final TextEditingController _portfolio;
  late final TextEditingController _city;
  late final TextEditingController _category;
  late final TextEditingController _viewsFree;
  String? _selectedPreset;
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
    _whatsapp = TextEditingController(text: e?.whatsapp ?? '');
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
        'whatsapp': _whatsapp.text.trim(),
        'instagramHandle': instagramHandle,
        'instagramUsername': instagramHandle,
        'youtube': _youtube.text.trim(),
        'facebook': _facebook.text.trim(),
        'otherSocial': _otherSocial.text.trim(),
        'portfolioUrl': _portfolio.text.trim(),
        'email': user.email,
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

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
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
      await FirestoreService.saveCreatorAnalytics(widget.uid, {
        'youtubeChannelId': stats.channelId,
        'youtubeChannelTitle': stats.title,
        'youtubeSubscribers': stats.subscribers,
        'youtubeTotalViews': stats.totalViews,
        'youtubeUpdatedAt': DateTime.now().toIso8601String(),
      });
      _snack(
        'YouTube verified: ${stats.title} — ${stats.subscribers ?? 'hidden'} subscribers, ${stats.totalViews ?? 'hidden'} total views.',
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
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => Scaffold(
                    appBar: AppBar(title: const Text('Edit profile')),
                    body: CreatorRegistrationForm(
                      uid: widget.uid,
                      existing: cr,
                    ),
                  ),
                ),
              ),
              child: const Text('Edit profile'),
            ),
          ),
        ]),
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
        FilledButton(
          onPressed: _busy ? null : _connectYoutube,
          child: const Text('Connect YouTube (Sign in with Google)'),
        ),
        const SizedBox(height: 8),
        const Text(
          'Instagram connect logs you in on Meta and verifies your monthly views live (last 30 days, reach + impressions). Until Meta approves the app for creators you do not own, only testers added on the Meta app can connect — see README "Creator registration".',
          style: TextStyle(color: Colors.grey, fontSize: 12),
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
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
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

  Widget _bookingCard(Booking b) => Card(
        child: ListTile(
          title: Text('${b.name} · ${b.purpose}'),
          subtitle: Text(
            '${b.slotDate} ${b.slotStart}–${b.slotEnd} · ${b.type} · ${b.paymentStatus}',
          ),
          trailing: Chip(label: Text(b.status)),
          onTap: widget.onOpen == null
              ? null
              : () => widget.onOpen!('campaign', b.id),
        ),
      );
}
