import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'campaigns_ui.dart';
import 'creator_categories.dart';
import 'firestore_service.dart';
import 'functions_service.dart';
import 'marketplace_models.dart';
import 'marketplace_service.dart';
import 'marketplace_theme.dart';
import 'animations.dart';
import 'models.dart';
import 'payment_service.dart';
import 'roles.dart';
import 'upi_service.dart';

/// SUPER ADMIN section of the single app (one APK, one entry
/// lib/main.dart). The old separate admin APK (`lib/main_admin.dart`)
/// is gone: these nine sections live under the Admin tab, visible only
/// to the Super Admin (uid allowlist, enforced in firestore.rules).
/// There is no separate admin sign-in: the Super Admin is the signed-in
/// owner, and every section here is unreachable for anyone else.

typedef ViewAsCallback = void Function({
  required String targetUid,
  required String targetLabel,
  required AppRole targetRole,
});

class AdminHome extends StatefulWidget {
  final ViewAsCallback? onViewAs;
  const AdminHome({super.key, this.onViewAs});
  @override
  State<AdminHome> createState() => _AdminHomeState();
}

class _AdminHomeState extends State<AdminHome> {
  int _tab = 0;
  @override
  Widget build(BuildContext context) {
    if (!FirestoreService.available) {
      return Scaffold(
        appBar: AppBar(title: const Text('Admin')),
        body: const Center(child: Padding(padding: EdgeInsets.all(24), child: Text('Firebase is not connected yet. Complete the Firebase console step in the README, then the admin app can manage content, plans, slots and bookings.'))),
      );
    }
    final pages = [const DashboardPage(), const PlansPage(), const PaymentsPage(), BookingsPage(onViewAs: widget.onViewAs), const AdminCampaignsPage(), CreatorsPage(onViewAs: widget.onViewAs), const ContentPage(), const SlotsPage(), const SmtpPage()];
    // Nine sections do not fit a bottom bar: at 10px the labels clip
    // ("Dashbo…", "Campaig…"). A drawer shows every label in full.
    const navItems = [
      (Icons.dashboard, 'Dashboard'),
      (Icons.list, 'Plans'),
      (Icons.payment, 'Payments'),
      (Icons.book, 'Bookings'),
      (Icons.grid_view, 'Campaigns'),
      (Icons.person, 'Creators'),
      (Icons.edit, 'Content'),
      (Icons.calendar_month, 'Slots'),
      (Icons.email, 'SMTP'),
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('Admin')),
      drawer: NavigationDrawer(
        selectedIndex: _tab,
        onDestinationSelected: (i) {
          setState(() => _tab = i);
          Navigator.of(context).pop();
        },
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(28, 16, 16, 8),
            child: Text('Admin',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          ),
          for (var i = 0; i < navItems.length; i++)
            NavigationDrawerDestination(
              icon: Icon(navItems[i].$1),
              label: Text(navItems[i].$2),
            ),
        ],
      ),
      body: pages[_tab],
    );
  }
}

class DashboardPage extends StatelessWidget {
  const DashboardPage({super.key});
  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<Booking>>(
      stream: FirestoreService.bookingsStream(),
      builder: (c, s) {
        final bookings = s.data ?? [];
        final pending = bookings.where((b) => b.status == 'new').length;
        final confirmed = bookings.where((b) => b.status == 'confirmed').length;
        final done = bookings.where((b) => b.status == 'done').length;
        final now = DateTime.now();
        final week = bookings.where((b) {
          final d = DateTime.tryParse(b.slotDate);
          return d != null && d.isAfter(now.subtract(const Duration(days: 7)));
        }).length;
        final month = bookings.where((b) {
          final d = DateTime.tryParse(b.slotDate);
          return d != null && d.isAfter(now.subtract(const Duration(days: 30)));
        }).length;
        final stats = [
          ('Week bookings', '$week'),
          ('Month bookings', '$month'),
          ('Pending (new)', '$pending'),
          ('Confirmed', '$confirmed'),
          ('Done', '$done'),
        ];
        return ListView(padding: const EdgeInsets.all(16), children: [
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              crossAxisSpacing: 12,
              mainAxisSpacing: 12,
              childAspectRatio: 2.4,
            ),
            itemCount: stats.length,
            itemBuilder: (c, i) => FadeSlideIn(
              delayMs: i * 70,
              child: _StatCard(label: stats[i].$1, value: stats[i].$2),
            ),
          ),
          const SizedBox(height: 16),
          FadeSlideIn(
            delayMs: 200,
            child: AnimatedPress(
              child: FilledButton(
                onPressed: () async {
                  await FirestoreService.seedStarterContent();
                  if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Starter profile + settings written. Engagement and prices stay empty until you fill them.')));
                },
                child: const Text('Load starter profile content'),
              ),
            ),
          ),
          const SizedBox(height: 8),
          const Text('Starter content is identity/contact only. Engagement numbers and prices are never seeded. Fill them in Content / Plans so the public app never shows invented numbers.', style: TextStyle(fontSize: 12, color: MarketplaceTheme.muted)),
        ]);
      },
    );
  }
}

/// One dashboard number: big value, small label, on a card.
class _StatCard extends StatelessWidget {
  final String label;
  final String value;
  const _StatCard({required this.label, required this.value});
  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(value,
                  style: const TextStyle(
                      fontSize: 22, fontWeight: FontWeight.w900)),
              const SizedBox(height: 2),
              Text(label,
                  style: const TextStyle(
                      color: MarketplaceTheme.muted, fontSize: 13)),
            ],
          ),
        ),
      );
}

class PlansPage extends StatefulWidget {
  const PlansPage({super.key});
  @override
  State<PlansPage> createState() => _PlansPageState();
}

class _PlansPageState extends State<PlansPage> {
  final _mult = TextEditingController();
  final _fee = TextEditingController();
  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<Plan>>(
      stream: FirestoreService.plansStream(),
      builder: (c, s) {
        final plans = s.data ?? [];
        return ListView(padding: const EdgeInsets.all(16), children: [
          StreamBuilder<AppSettings>(
            stream: FirestoreService.settingsStream(),
            builder: (c, ss) {
              if (_mult.text.isEmpty) _mult.text = (ss.data?.nextDayMultiplier ?? 1.25).toString();
              if (_fee.text.isEmpty) _fee.text = (ss.data?.listingFeeInr ?? 0).toString();
              return Column(children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Text('Next-day urgency multiplier (owner sets 1.25 to 1.30, default 1.25)', style: TextStyle(fontWeight: FontWeight.bold)),
                    Row(children: [
                      Expanded(child: TextField(controller: _mult, keyboardType: TextInputType.number, decoration: const InputDecoration(border: OutlineInputBorder()))),
                      const SizedBox(width: 8),
                      FilledButton(
                        onPressed: () async {
                          final v = double.tryParse(_mult.text);
                          if (v == null || v < 1.25 || v > 1.30) {
                            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Enter a value between 1.25 and 1.30.')));
                            return;
                          }
                          await FirestoreService.saveSettings({'nextDayMultiplier': v});
                          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Saved.')));
                        },
                        child: const Text('Save'),
                      ),
                    ]),
                    const Text('12h = 2.0x and 24h = 1.5x are fixed. Normal = 1.0x.', style: TextStyle(fontSize: 12, color: MarketplaceTheme.muted)),
                  ]),
                ),
              ),
              const SizedBox(height: 12),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Text('Profile-listing fee in INR (0 = no fee). Creators pay it once via Razorpay to the platform account; the listing is marked paid only after server verification.', style: TextStyle(fontWeight: FontWeight.bold)),
                    Row(children: [
                      Expanded(child: TextField(controller: _fee, keyboardType: TextInputType.number, decoration: const InputDecoration(border: OutlineInputBorder()))),
                      const SizedBox(width: 8),
                      FilledButton(
                        onPressed: () async {
                          final v = int.tryParse(_fee.text);
                          if (v == null || v < 0) {
                            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Enter 0 or a positive amount.')));
                            return;
                          }
                          await FirestoreService.saveSettings({'listingFeeInr': v});
                          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Saved.')));
                        },
                        child: const Text('Save'),
                      ),
                    ]),
                  ]),
                ),
              ),
              ]);
            },
          ),
          const SizedBox(height: 12),
          const Text('Plans & pricing (leave price empty = TBD in the public app)', style: TextStyle(fontWeight: FontWeight.bold)),
          ...plans.map((p) => _PlanEditor(plan: p)),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: () => _addPlanDialog(context),
            child: const Text('Add plan'),
          ),
          const SizedBox(height: 8),
          const Text('Video durations allowed: 30, 45, 60 seconds only. Kinds: weekly, monthly, storyPack, video.', style: TextStyle(fontSize: 12, color: MarketplaceTheme.muted)),
        ]);
      },
    );
  }

  Future<void> _addPlanDialog(BuildContext context) async {
    final id = TextEditingController(), name = TextEditingController(), kind = TextEditingController(text: 'weekly'), price = TextEditingController(), dur = TextEditingController(), stories = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Add plan'),
        content: SingleChildScrollView(
          child: Column(children: [
            TextField(controller: id, decoration: const InputDecoration(labelText: 'Plan id (e.g. weekly)')),
            TextField(controller: name, decoration: const InputDecoration(labelText: 'Name')),
            TextField(controller: kind, decoration: const InputDecoration(labelText: 'Kind: weekly/monthly/storyPack/video')),
            TextField(controller: price, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Base price (empty = TBD)')),
            TextField(controller: dur, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Duration seconds (video only: 30/45/60)')),
            TextField(controller: stories, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Story count (storyPack only)')),
          ]),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Save'))],
      ),
    );
    if (ok != true || id.text.isEmpty) return;
    final d = int.tryParse(dur.text);
    if (kind.text == 'video' && d != null && d != 30 && d != 45 && d != 60) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Video duration must be 30, 45 or 60 seconds.')));
      return;
    }
    await FirestoreService.savePlan(id.text.trim(), {
      'name': name.text.trim(),
      'kind': kind.text.trim(),
      'basePrice': double.tryParse(price.text),
      'durationSeconds': d,
      'storyCount': int.tryParse(stories.text),
    });
  }
}

class _PlanEditor extends StatelessWidget {
  final Plan plan;
  const _PlanEditor({required this.plan});
  @override
  Widget build(BuildContext context) {
    final price = TextEditingController(text: plan.basePrice?.toString() ?? '');
    return Card(
      child: ListTile(
        title: Text('${plan.name} (${plan.kind}${plan.durationSeconds != null ? ' ${plan.durationSeconds}s' : ''}${plan.storyCount != null ? ' x${plan.storyCount}' : ''})'),
        subtitle: Row(children: [
          Expanded(child: TextField(controller: price, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Base price (empty = TBD)'))),
          IconButton(
            icon: const Icon(Icons.save),
            onPressed: () async {
              await FirestoreService.savePlan(plan.id, {'basePrice': double.tryParse(price.text)});
              if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Price saved.')));
            },
          ),
          IconButton(icon: const Icon(Icons.delete), onPressed: () => FirestoreService.deletePlan(plan.id)),
        ]),
      ),
    );
  }
}

class PaymentsPage extends StatefulWidget {
  const PaymentsPage({super.key});
  @override
  State<PaymentsPage> createState() => _PaymentsPageState();
}

/// Razorpay setup, exactly as the owner confirmed it:
/// - The KEY ID is entered here and saved into the `content/settings`
///   Firestore document. The booking app reads it from Firebase at runtime.
///   The key ID is a publishable checkout identifier, not a secret.
/// - The SECRET is never entered here, never saved in Firestore, never in
///   the repo or either app. It lives only as a Cloud Functions secret,
///   set by the owner with:
///     firebase functions:secrets:set RAZORPAY_SECRET
///   then `firebase deploy --only functions`.
/// Payment statuses flow: pending_payment -> paid / failed. `failed` is set
/// only by server signature verification; a dismissed checkout stays
/// pending_payment so the booker can retry. The owner can also confirm or
/// fail a payment manually here.
class _PaymentsPageState extends State<PaymentsPage> {
  final _key = TextEditingController();
  bool _keyLoaded = false;
  @override
  Widget build(BuildContext context) {
    return ListView(padding: const EdgeInsets.all(16), children: [
      const Text('Razorpay setup', style: TextStyle(fontWeight: FontWeight.bold)),
      StreamBuilder<AppSettings>(
        stream: FirestoreService.settingsStream(),
        builder: (c, s) {
          if (!_keyLoaded) {
            _key.text = s.data?.razorpayKeyId ?? '';
            _keyLoaded = true;
          }
          final set = s.data?.razorpayKeyId != null && s.data!.razorpayKeyId!.isNotEmpty;
          return Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Key ID status: ${set ? 'SET (booking app reads it from Firebase)' : 'NOT SET. Payments stay pending until you set it'}'),
                const SizedBox(height: 8),
                TextField(controller: _key, decoration: const InputDecoration(labelText: 'Razorpay Key ID (starts with rzp_)', border: OutlineInputBorder())),
                const SizedBox(height: 8),
                FilledButton(
                  onPressed: () async {
                    final v = _key.text.trim();
                    if (v.isEmpty || !v.startsWith('rzp_')) {
                      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Enter a Razorpay Key ID starting with rzp_.')));
                      return;
                    }
                    await FirestoreService.saveSettings({'razorpayKeyId': v});
                    if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Key ID saved to Firebase. The booking app picks it up at runtime, no rebuild needed.')));
                  },
                  child: const Text('Save Key ID to Firebase'),
                ),
                const SizedBox(height: 8),
                const Text('Secret: NEVER type it here. Set it once with `firebase functions:secrets:set RAZORPAY_SECRET` and deploy functions. The secret is used server-side only, for order creation and signature verification.', style: TextStyle(fontSize: 12, color: MarketplaceTheme.muted)),
              ]),
            ),
          );
        },
      ),
      const SizedBox(height: 16),
      const Text('UPI receipts to confirm',
          style: TextStyle(fontWeight: FontWeight.bold)),
      const Text(
          'UPI has no automatic confirmation. When a client pays by UPI, the attempt shows here. Confirm receipt only after the money actually arrived in the creator UPI account.',
          style: TextStyle(fontSize: 12, color: MarketplaceTheme.muted)),
      StreamBuilder<List<Booking>>(
        stream: FirestoreService.bookingsStream(),
        builder: (c, s) {
          final pending = (s.data ?? [])
              .where((b) =>
                  (b.upiStatus == 'initiated' ||
                      b.upiStatus == 'returned' ||
                      b.upiStatus == 'awaitingConfirmation') &&
                  b.paymentStatus == 'pending_payment')
              .toList();
          if (pending.isEmpty) {
            return const Padding(
                padding: EdgeInsets.all(16),
                child: Text('No UPI payments waiting for confirmation.'));
          }
          return Column(
            children: pending.map((b) => Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                        '${b.name}: total ${b.totalPrice == null ? 'TBD' : b.totalPrice.toString()}',
                        style: const TextStyle(fontWeight: FontWeight.bold)),
                    Text(
                        'UPI attempt: ${b.upiStatus} · ${b.slotDate} ${b.slotStart}',
                        style: const TextStyle(
                            color: MarketplaceTheme.muted, fontSize: 13)),
                    const SizedBox(height: 8),
                    // Buttons sit below the text: two side-by-side in a
                    // ListTile trailing they overflow and clip.
                    Wrap(
                      spacing: 8,
                      children: [
                        FilledButton(
                          onPressed: () async {
                            await FirestoreService.saveBookingPaymentDetails(
                                b.id, {
                              'paymentStatus': 'paid',
                              'paymentVerification': 'upi_creator_confirmed',
                            });
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                      content: Text(
                                          'UPI receipt confirmed. Booking is paid.')));
                            }
                          },
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(0, 36),
                            padding:
                                const EdgeInsets.symmetric(horizontal: 12),
                          ),
                          child: const Text('Confirm receipt',
                              softWrap: false),
                        ),
                        TextButton(
                          onPressed: () => FirestoreService
                              .setBookingPaymentStatus(b.id, 'failed'),
                          child: const Text('Mark failed'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            )).toList(),
          );
        },
      ),
      const SizedBox(height: 16),
      const Text('Payments by booking', style: TextStyle(fontWeight: FontWeight.bold)),
      StreamBuilder<List<Booking>>(
        stream: FirestoreService.bookingsStream(),
        builder: (c, s) {
          final bookings = s.data ?? [];
          if (bookings.isEmpty) return const Padding(padding: EdgeInsets.all(16), child: Text('No bookings yet.'));
          return Column(
            children: bookings.map((b) => Card(
              child: ListTile(
                title: Text('${b.name}: total ${b.totalPrice == null ? 'TBD' : b.totalPrice.toString()}'),
                subtitle: Text('Payment: ${b.paymentStatus}${b.razorpayPaymentId != null ? ' • pay id ${b.razorpayPaymentId}' : ''}${b.paymentVerification != null ? ' • ${b.paymentVerification}' : ''}'),
                trailing: PopupMenuButton<String>(
                  onSelected: (v) => FirestoreService.setBookingPaymentStatus(b.id, v),
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'paid', child: Text('Mark paid')),
                    PopupMenuItem(value: 'failed', child: Text('Mark failed')),
                    PopupMenuItem(value: 'pending_payment', child: Text('Back to pending')),
                  ],
                ),
              ),
            )).toList(),
          );
        },
      ),
    ]);
  }
}

class SmtpPage extends StatefulWidget {
  const SmtpPage({super.key});
  @override
  State<SmtpPage> createState() => _SmtpPageState();
}

/// SMTP configuration inside the admin app.
/// - Host, port, user, sender, owner email and test recipient are saved to
///   the `content/smtp` Firestore document (non-secret fields only).
/// - The SMTP account is sunmughan@gmail.com. The password field below is
///   used ONLY for the test send tapped right after typing it: it is sent
///   to the test-mail function for that one send and is never stored
///   anywhere (not in Firestore, not in the repo, not in the app).
/// - Booking notification mail does NOT use the typed password: it uses the
///   SMTP_PASS Cloud Functions secret, set by the owner with:
///     firebase functions:secrets:set SMTP_PASS
///   then `firebase deploy --only functions`.
/// - Test mail goes ONLY to the test recipient (default sunmughan@gmail.com).
///   Booking mail goes ONLY to the owner email, never to the test recipient.
class _SmtpPageState extends State<SmtpPage> {
  final _host = TextEditingController(), _port = TextEditingController(), _user = TextEditingController(), _from = TextEditingController(), _owner = TextEditingController(), _testTo = TextEditingController(), _pass = TextEditingController();
  bool _loaded = false;
  @override
  Widget build(BuildContext context) {
    return StreamBuilder<SmtpConfig?>(
      stream: FirestoreService.smtpStream(),
      builder: (c, s) {
        if (!_loaded) {
          final cfg = s.data;
          _host.text = cfg?.host ?? '';
          _port.text = cfg?.port?.toString() ?? '587';
          _user.text = cfg?.user ?? 'sunmughan@gmail.com';
          _from.text = cfg?.from ?? 'sunmughan@gmail.com';
          _owner.text = cfg?.ownerEmail ?? '';
          _testTo.text = cfg?.testRecipient ?? 'sunmughan@gmail.com';
          _loaded = true;
        }
        return ListView(padding: const EdgeInsets.all(16), children: [
          const Text('SMTP configuration (account: sunmughan@gmail.com)', style: TextStyle(fontWeight: FontWeight.bold)),
          TextField(controller: _host, decoration: const InputDecoration(labelText: 'SMTP host (e.g. smtp.gmail.com)')),
          TextField(controller: _port, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Port (587)')),
          TextField(controller: _user, decoration: const InputDecoration(labelText: 'SMTP user')),
          TextField(controller: _from, decoration: const InputDecoration(labelText: 'Sender address (from)')),
          TextField(controller: _owner, decoration: const InputDecoration(labelText: 'Owner email (booking notifications go here)')),
          TextField(controller: _testTo, decoration: const InputDecoration(labelText: 'Test recipient (test mail only)')),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: () async {
              await FirestoreService.saveSmtpConfig({
                'host': _host.text.trim(),
                'port': int.tryParse(_port.text) ?? 587,
                'user': _user.text.trim(),
                'from': _from.text.trim(),
                'ownerEmail': _owner.text.trim(),
                'testRecipient': _testTo.text.trim(),
              });
              if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('SMTP settings saved (non-secret fields only). Password is never saved.')));
            },
            child: const Text('Save SMTP settings'),
          ),
          const SizedBox(height: 16),
          const Text('SMTP password, test send only, never stored', style: TextStyle(fontWeight: FontWeight.bold)),
          TextField(controller: _pass, obscureText: true, decoration: const InputDecoration(labelText: 'SMTP password / app password (not saved anywhere)', border: OutlineInputBorder())),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: () async {
              try {
                final r = _pass.text.isEmpty
                    ? await FunctionsService.sendTestMail()
                    : await FunctionsService.sendTestMail({
                        'host': _host.text.trim(),
                        'port': int.tryParse(_port.text) ?? 587,
                        'user': _user.text.trim(),
                        'pass': _pass.text,
                        'from': _from.text.trim(),
                        'to': _testTo.text.trim(),
                      });
                if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Test mail result: ${r['sent'] == true ? 'sent to ${r['to']}' : r['status'] ?? r}')));
              } catch (e) {
                if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Test mail failed: $e')));
              }
            },
            child: const Text('Send test mail'),
          ),
          const SizedBox(height: 8),
          const Text('Booking mail uses the SMTP_PASS function secret, not the password typed above. Set it with `firebase functions:secrets:set SMTP_PASS` and deploy functions. Without it, booking mail is skipped and logged, never faked as sent.', style: TextStyle(fontSize: 12, color: MarketplaceTheme.muted)),
        ]);
      },
    );
  }
}

class BookingsPage extends StatelessWidget {
  final ViewAsCallback? onViewAs;
  const BookingsPage({super.key, this.onViewAs});

  Future<void> _setStatus(BuildContext context, Booking b, String status) async {
    // Postponed / rescheduled free the slot again, so the hour becomes
    // bookable; plain status changes do not touch the slot.
    if (status == 'postponed' || status == 'rescheduled') {
      await FirestoreService.postponeBooking(b.id, b.slotId, status);
    } else {
      await FirestoreService.setBookingStatus(b.id, status);
    }
    await MarketplaceService.notifyBookingChange(
      bookingId: b.id,
      creatorUid: b.creatorId,
      clientUid: b.clientUid,
      title: 'Booking $status',
      body: '${b.name} — ${b.slotDate} ${b.slotStart} is now $status.',
    );
  }

  Future<void> _setPayment(BuildContext context, Booking b, String status) async {
    await FirestoreService.setBookingPaymentStatus(b.id, status);
    await MarketplaceService.notifyBookingChange(
      bookingId: b.id,
      creatorUid: b.creatorId,
      clientUid: b.clientUid,
      title: 'Payment $status',
      body: '${b.name} — ${b.slotDate} ${b.slotStart} payment is now $status.',
    );
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<Booking>>(
      stream: FirestoreService.bookingsStream(),
      builder: (c, s) {
        final bookings = s.data ?? [];
        if (bookings.isEmpty) return const Center(child: Text('No bookings yet.'));
        return ListView(
          children: bookings.map((b) => Card(
            child: ListTile(
              title: Text('${b.name}: ${b.service ?? b.type} (${b.status})${b.urgent ? ' • URGENT' : ''}'),
              subtitle: Text('${b.slotDate} ${b.slotStart} • ${b.purpose} • urgency ${b.urgencyTier ?? 'n/a'} (${b.multiplier ?? 'n/a'}x) • total ${b.totalPrice == null ? 'TBD' : b.totalPrice.toString()} • payment ${b.paymentStatus}'),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                if (b.clientUid != null && onViewAs != null)
                  IconButton(
                    icon: const Icon(Icons.visibility),
                    tooltip: 'View as ${b.name}',
                    onPressed: () => onViewAs!(
                      targetUid: b.clientUid!,
                      targetLabel: b.name,
                      targetRole: AppRole.public,
                    ),
                  ),
                PopupMenuButton<String>(
                  onSelected: (v) => _setStatus(context, b, v),
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'confirmed', child: Text('Confirm')),
                    PopupMenuItem(value: 'done', child: Text('Done')),
                    PopupMenuItem(value: 'postponed', child: Text('Postpone (frees the slot)')),
                    PopupMenuItem(value: 'rescheduled', child: Text('Move to another time (frees the slot)')),
                    PopupMenuItem(value: 'new', child: Text('Back to New')),
                  ],
                ),
              ]),
              onTap: () => showDialog(
                context: context,
                builder: (_) => AlertDialog(
                  title: Text('Booking ${b.id}'),
                  content: Text('Name: ${b.name}\nPurpose: ${b.purpose}\nType: ${b.type}${b.storyCount != null ? ' x${b.storyCount}' : ''}${b.durationSeconds != null ? ' ${b.durationSeconds}s' : ''}\nService: ${b.service ?? 'n/a'}${b.urgent ? ' (URGENT, 3X)' : ''}\nPackage: ${b.packageKind ?? 'none'}\nSlot: ${b.slotDate} ${b.slotStart}\nUrgency: ${b.urgencyTier} x${b.multiplier}\nBase: ${b.basePrice ?? 'TBD'} Total: ${b.totalPrice ?? 'TBD'}\nPayment: ${b.paymentStatus}\nStatus: ${b.status}'),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
                    FilledButton(onPressed: () { _setStatus(context, b, 'confirmed'); Navigator.pop(context); }, child: const Text('Confirm')),
                    FilledButton(onPressed: () { _setStatus(context, b, 'done'); Navigator.pop(context); }, child: const Text('Done')),
                    TextButton(onPressed: () { _setPayment(context, b, 'paid'); Navigator.pop(context); }, child: const Text('Mark paid')),
                    TextButton(onPressed: () { _setPayment(context, b, 'failed'); Navigator.pop(context); }, child: const Text('Mark failed')),
                  ],
                ),
              ),
            ),
          )).toList(),
        );
      },
    );
  }
}

/// Connect Instagram card (admin Content tab).
///
/// The creator never sees, copies, or pastes a token: tapping Connect
/// opens the official Facebook/Instagram login in the browser, the
/// creator logs in and approves, and the browser hands the auth code
/// straight to the server callback, which exchanges it server-side and
/// stores the long-lived token where only the server can read it
/// (adminSecrets/instagram — firestore.rules deny all client access).
/// This card reads only the token-free status document
/// (content/instagramConnection), so the app itself never holds a token.
/// If the one-time owner setup (Meta App ID + callback URL, see README
/// "Connect Instagram") is missing, the card says so and offers the two
/// setup fields instead of a dead button.
class InstagramConnectCard extends StatefulWidget {
  const InstagramConnectCard({super.key});
  @override
  State<InstagramConnectCard> createState() => _InstagramConnectCardState();
}

class _InstagramConnectCardState extends State<InstagramConnectCard> {
  final _appId = TextEditingController(), _callback = TextEditingController();
  bool _setupLoaded = false;
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<AppSettings>(
      stream: FirestoreService.settingsStream(),
      builder: (c, ss) {
        final settings = ss.data;
        if (!_setupLoaded) {
          _appId.text = settings?.metaAppId ?? '';
          _callback.text = settings?.instagramCallbackUrl ?? '';
          _setupLoaded = true;
        }
        final setupDone = (settings?.metaAppId?.isNotEmpty ?? false) &&
            (settings?.instagramCallbackUrl?.isNotEmpty ?? false);
        return StreamBuilder<InstagramConnection?>(
          stream: FirestoreService.instagramConnectionStream(),
          builder: (c, s) {
            final conn = s.data;
            final connected = conn?.connected == true && !(conn?.isExpired ?? false);
            final needsReconnect =
                conn?.needsReconnect == true || (conn?.isExpired ?? false);
            return Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Instagram connection', style: TextStyle(fontWeight: FontWeight.bold)),
                    const SizedBox(height: 4),
                    if (!setupDone) ...[
                      const Text('One-time owner setup is missing: enter the Meta App ID and the deployed instagramOAuthCallback function URL (see README "Connect Instagram"). Until then the Connect button stays hidden. The creator is never asked for a token.'),
                      const SizedBox(height: 8),
                      TextField(controller: _appId, decoration: const InputDecoration(labelText: 'Meta App ID (public identifier, not a secret)', border: OutlineInputBorder())),
                      const SizedBox(height: 8),
                      TextField(controller: _callback, decoration: const InputDecoration(labelText: 'Callback function URL (from firebase functions:list)', border: OutlineInputBorder())),
                      const SizedBox(height: 8),
                      FilledButton(
                        onPressed: () async {
                          await FirestoreService.saveSettings({
                            'metaAppId': _appId.text.trim(),
                            'instagramCallbackUrl': _callback.text.trim(),
                          });
                          if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Instagram setup saved.')));
                        },
                        child: const Text('Save Instagram setup'),
                      ),
                    ] else if (connected) ...[
                      Text('Connected as @${conn!.username ?? 'unknown'} • Token valid until ${conn.expiresAtIso ?? 'unknown'}'),
                      const Text('Live stats refresh uses this connection. The token refreshes itself server-side before expiry; if it ever expires or is revoked, this card asks to connect again.', style: TextStyle(fontSize: 12, color: MarketplaceTheme.muted)),
                      const SizedBox(height: 8),
                      OutlinedButton(
                        onPressed: _busy
                            ? null
                            : () async {
                                setState(() => _busy = true);
                                try {
                                  await FunctionsService.disconnectInstagram();
                                  if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Instagram disconnected. Live refresh now reports "needs token" until you connect again.')));
                                } catch (e) {
                                  if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Disconnect failed: $e')));
                                } finally {
                                  if (mounted) setState(() => _busy = false);
                                }
                              },
                        child: const Text('Disconnect Instagram'),
                      ),
                    ] else ...[
                      Text(needsReconnect
                          ? 'Connection expired or revoked. Connect again. ${conn?.lastError ?? ''}'
                          : 'Not connected. Tap Connect, log in with the @_kya_bro_ Instagram account in the browser, and approve. No token to copy or paste.'),
                      const SizedBox(height: 8),
                      FilledButton(
                        onPressed: _busy
                            ? null
                            : () async {
                                setState(() => _busy = true);
                                try {
                                  final r = await FunctionsService.getInstagramConnectUrl();
                                  final url = r['url'] as String?;
                                  if (url == null || url.isEmpty) throw Exception('Server did not return a login URL.');
                                  final ok = await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
                                  if (!ok) throw Exception('Could not open the browser.');
                                  if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Browser opened: log in and approve, then return here. The connection appears automatically.')));
                                } catch (e) {
                                  if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Connect failed: $e')));
                                } finally {
                                  if (mounted) setState(() => _busy = false);
                                }
                              },
                        child: const Text('Connect Instagram'),
                      ),
                    ],
                    if (conn?.lastError != null && !connected)
                      Text('Last note: ${conn!.lastError}', style: const TextStyle(fontSize: 12, color: MarketplaceTheme.muted)),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }
}

class ContentPage extends StatefulWidget {
  const ContentPage({super.key});
  @override
  State<ContentPage> createState() => _ContentPageState();
}

class _ContentPageState extends State<ContentPage> {
  final _display = TextEditingController(), _creator = TextEditingController(), _handle = TextEditingController(), _city = TextEditingController(), _style = TextEditingController(), _followers = TextEditingController(), _phone = TextEditingController(), _email = TextEditingController(), _bio = TextEditingController();
  final _viralTitle = TextEditingController(), _viralUrl = TextEditingController(), _viralNote = TextEditingController();
  final _wViews = TextEditingController(), _wLikes = TextEditingController(), _wComments = TextEditingController(), _wShares = TextEditingController(), _mViews = TextEditingController(), _mLikes = TextEditingController(), _mComments = TextEditingController(), _mShares = TextEditingController();
  final _manualFollowers = TextEditingController();
  bool _loaded = false;
  @override
  Widget build(BuildContext context) {
    return ListView(padding: const EdgeInsets.all(16), children: [
      const Text('Real-time stats (Himanshu @_kya_bro_)', style: TextStyle(fontWeight: FontWeight.bold)),
      const InstagramConnectCard(),
      const SizedBox(height: 16),
      StreamBuilder<CreatorStats?>(
        stream: FirestoreService.statsStream(),
        builder: (c, s) {
          final st = s.data;
          return Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(st == null || st.isEmpty ? 'No stats stored yet.' : 'Followers: ${st.followersCount ?? 'n/a'} • Posts: ${st.mediaCount ?? 'n/a'} • Source: ${st.source ?? 'n/a'}${st.updatedAtIso != null ? ' • Updated: ${st.updatedAtIso}' : ''}'),
                if (st?.lastError != null) Text('Last refresh note: ${st!.lastError}', style: const TextStyle(fontSize: 12, color: MarketplaceTheme.muted)),
                const SizedBox(height: 8),
                // Button on its own line: beside the field it squeezes
                // both the label and the input to ~95px each.
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: () async {
                      try {
                        final r = await FunctionsService.refreshCreatorStats();
                        if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Stats refresh: ${r['status'] ?? r}')));
                      } catch (e) {
                        if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Stats refresh failed: $e')));
                      }
                    },
                    child: const Text('Refresh from Instagram'),
                  ),
                ),
                const SizedBox(height: 8),
                Row(children: [
                  Expanded(child: TextField(controller: _manualFollowers, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Manual followers', border: OutlineInputBorder()))),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: () async {
                      final v = int.tryParse(_manualFollowers.text);
                      if (v == null) {
                        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Enter a follower count first.')));
                        return;
                      }
                      await FirestoreService.saveStats({'followersCount': v, 'source': 'manual', 'updatedAt': DateTime.now().toIso8601String(), 'lastError': null});
                      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Manual followers saved and marked as owner-set.')));
                    },
                    child: const Text('Save manual'),
                  ),
                ]),
                const Text('Live fetch uses the Instagram connection above (Connect Instagram button). Without a connection the refresh reports "needs token" and writes nothing. Numbers are never guessed. Manual entries are always labelled as owner-set in the public app.', style: TextStyle(fontSize: 12, color: MarketplaceTheme.muted)),
              ]),
            ),
          );
        },
      ),
      const SizedBox(height: 16),
      const Text('Profile', style: TextStyle(fontWeight: FontWeight.bold)),
      TextField(controller: _display, decoration: const InputDecoration(labelText: 'Display name')),
      TextField(controller: _creator, decoration: const InputDecoration(labelText: 'Creator name')),
      TextField(controller: _handle, decoration: const InputDecoration(labelText: 'Handle')),
      TextField(controller: _city, decoration: const InputDecoration(labelText: 'City')),
      TextField(controller: _style, decoration: const InputDecoration(labelText: 'Content style')),
      TextField(controller: _followers, decoration: const InputDecoration(labelText: 'Followers text')),
      TextField(controller: _phone, decoration: const InputDecoration(labelText: 'Phone (public bio number)')),
      TextField(controller: _email, decoration: const InputDecoration(labelText: 'Email')),
      TextField(controller: _bio, decoration: const InputDecoration(labelText: 'Bio')),
      FilledButton(
        onPressed: () async {
          await FirestoreService.saveProfile({'displayName': _display.text, 'creatorName': _creator.text, 'handle': _handle.text, 'city': _city.text, 'contentStyle': _style.text, 'followersText': _followers.text, 'phone': _phone.text, 'email': _email.text, 'bio': _bio.text});
          if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Profile saved.')));
        },
        child: const Text('Save profile'),
      ),
      const SizedBox(height: 16),
      const Text('Viral pick', style: TextStyle(fontWeight: FontWeight.bold)),
      TextField(controller: _viralTitle, decoration: const InputDecoration(labelText: 'Title (empty = updated-by-owner state)')),
      TextField(controller: _viralUrl, decoration: const InputDecoration(labelText: 'Video URL')),
      TextField(controller: _viralNote, decoration: const InputDecoration(labelText: 'Note')),
      FilledButton(
        onPressed: () async {
          await FirestoreService.saveViral({'title': _viralTitle.text, 'videoUrl': _viralUrl.text, 'note': _viralNote.text});
          if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Viral pick saved.')));
        },
        child: const Text('Save viral pick'),
      ),
      const SizedBox(height: 8),
      FilledButton(
        onPressed: () async {
          if (_viralTitle.text.trim().isEmpty) {
            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Enter a title first.')));
            return;
          }
          await FirestoreService.saveViralPick({'title': _viralTitle.text.trim(), 'videoUrl': _viralUrl.text.trim(), 'note': _viralNote.text.trim(), 'source': 'manual'});
          if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Added to the viral videos list shown in the public app.')));
        },
        child: const Text('Add to viral videos list'),
      ),
      const SizedBox(height: 8),
      StreamBuilder<List<ViralPick>>(
        stream: FirestoreService.viralPicksStream(),
        builder: (c, s) {
          final picks = s.data ?? [];
          if (picks.isEmpty) return const Text('No viral videos in the list yet. Newest first; the public app shows the top 3.', style: TextStyle(fontSize: 12, color: MarketplaceTheme.muted));
          return Column(
            children: picks.map((v) => ListTile(
              title: Text(v.title ?? 'Untitled video'),
              subtitle: v.note == null || v.note!.isEmpty ? null : Text(v.note!),
              trailing: v.id == null ? null : IconButton(icon: const Icon(Icons.delete), onPressed: () => FirestoreService.deleteViralPick(v.id!)),
            )).toList(),
          );
        },
      ),
      const SizedBox(height: 16),
      const Text('Engagement, week / month (empty = updated-by-owner state, never guessed)', style: TextStyle(fontWeight: FontWeight.bold)),
      Row(children: [Expanded(child: TextField(controller: _wViews, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Week views'))), const SizedBox(width: 8), Expanded(child: TextField(controller: _wLikes, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Week likes')))]),
      Row(children: [Expanded(child: TextField(controller: _wComments, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Week comments'))), const SizedBox(width: 8), Expanded(child: TextField(controller: _wShares, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Week shares')))]),
      Row(children: [Expanded(child: TextField(controller: _mViews, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Month views'))), const SizedBox(width: 8), Expanded(child: TextField(controller: _mLikes, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Month likes')))]),
      Row(children: [Expanded(child: TextField(controller: _mComments, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Month comments'))), const SizedBox(width: 8), Expanded(child: TextField(controller: _mShares, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Month shares')))]),
      FilledButton(
        onPressed: () async {
          int? p(TextEditingController t) => int.tryParse(t.text);
          await FirestoreService.saveEngagement({'weekViews': p(_wViews), 'weekLikes': p(_wLikes), 'weekComments': p(_wComments), 'weekShares': p(_wShares), 'monthViews': p(_mViews), 'monthLikes': p(_mLikes), 'monthComments': p(_mComments), 'monthShares': p(_mShares)});
          if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Engagement saved.')));
        },
        child: const Text('Save engagement'),
      ),
      if (!_loaded) ...[
        const SizedBox(height: 8),
        const Text('Tip: fill fields from scratch, or tap Load starter profile content on Dashboard first, then edit here.', style: TextStyle(fontSize: 12, color: MarketplaceTheme.muted)),
      ],
    ]);
  }
}

class SlotsPage extends StatefulWidget {
  const SlotsPage({super.key});
  @override
  State<SlotsPage> createState() => _SlotsPageState();
}

class _SlotsPageState extends State<SlotsPage> {
  DateTime _day = DateTime.now();
  String? _creatorId;
  final _reason = TextEditingController();
  @override
  Widget build(BuildContext context) {
    final dayKey = '${_day.year}-${_day.month.toString().padLeft(2, '0')}-${_day.day.toString().padLeft(2, '0')}';
    return StreamBuilder<List<Creator>>(
      stream: MarketplaceService.creatorsStream(),
      builder: (c, snap) {
        final creators = snap.data ?? [];
        // Slots are per creator: one creator's booking never blocks
        // another creator's day.
        final creatorId =
            _creatorId ?? (creators.isNotEmpty ? creators.first.id : 'kya-bro');
        return ListView(padding: const EdgeInsets.all(16), children: [
      Row(children: [
        const Text('Creator: '),
        DropdownButton<String>(
          value: creators.any((x) => x.id == creatorId) ? creatorId : null,
          hint: const Text('Pick a creator'),
          items: creators
              .map((cr) => DropdownMenuItem(
                  value: cr.id, child: Text(cr.displayName)))
              .toList(),
          onChanged: (v) => setState(() => _creatorId = v),
        ),
      ]),
      Row(children: [
        Expanded(child: Text('Day: $dayKey')),
        TextButton(
          onPressed: () async {
            final d = await showDatePicker(context: context, initialDate: _day, firstDate: DateTime.now().subtract(const Duration(days: 30)), lastDate: DateTime.now().add(const Duration(days: 90)));
            if (d != null) setState(() => _day = d);
          },
          child: const Text('Change day'),
        ),
      ]),
      Row(children: [
        Expanded(child: TextField(controller: _reason, decoration: const InputDecoration(labelText: 'Block reason (optional)'))),
        const SizedBox(width: 8),
        FilledButton(
          onPressed: () async {
            await FirestoreService.blockDay(dayKey, _reason.text);
            if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Day blocked. Public app greys the whole day.')));
          },
          child: const Text('Block day'),
        ),
        TextButton(
          onPressed: () async {
            await FirestoreService.unblockDay(dayKey);
            if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Day unblocked.')));
          },
          child: const Text('Unblock'),
        ),
      ]),
      const SizedBox(height: 12),
      const Text('Slots for this creator on this day (status free/booked/blocked; booking via the public app creates booked slots automatically)', style: TextStyle(fontSize: 13)),
      StreamBuilder<List<Slot>>(
        stream: FirestoreService.slotsForDayStream(creatorId, _day),
        builder: (c, s) {
          final slots = s.data ?? [];
          if (slots.isEmpty) return const Padding(padding: EdgeInsets.all(16), child: Text('No slot documents yet for this day. Default day times (09:00 to 18:00) are bookable in the public app until booked or blocked.'));
          return Column(
            children: slots.map((slot) => ListTile(
              title: Text('${slot.startTime}: ${slot.status}'),
              subtitle: slot.blockReason == null ? null : Text(slot.blockReason!),
              trailing: PopupMenuButton<String>(
                onSelected: (v) => FirestoreService.setSlot(slot.id, {'status': v}),
                itemBuilder: (_) => const [PopupMenuItem(value: 'free', child: Text('Free')), PopupMenuItem(value: 'blocked', child: Text('Blocked')), PopupMenuItem(value: 'booked', child: Text('Booked'))],
              ),
            )).toList(),
          );
        },
      ),
        ]);
      },
    );
  }
}

// ---------------- Admin: Campaigns ----------------

/// Creator-side campaign management. Every action writes to Firestore and
/// notifies the client inbox (the FCM push itself comes from the
/// onNotificationCreated trigger once functions are deployed).
class AdminCampaignsPage extends StatelessWidget {
  const AdminCampaignsPage({super.key});

  Future<void> _act(BuildContext context, Campaign cp, String action) async {
    try {
      switch (action) {
        case 'accept':
          await MarketplaceService.updateCampaign(cp.id, {
            'status': 'in_progress',
            'acceptedAt': FieldValue.serverTimestamp(),
          });
          if (cp.clientUid != null) {
            await MarketplaceService.writeNotification(
              title: 'Creator accepted your brief',
              body: '${cp.creatorName} accepted the ${cp.title} brief.',
              screen: 'chat',
              refId: cp.id,
              role: 'client',
              uid: cp.clientUid!,
            );
          }
        case 'waiting_client':
          await MarketplaceService.updateCampaign(
              cp.id, {'status': 'waiting_client'});
          if (cp.clientUid != null) {
            await MarketplaceService.writeNotification(
              title: 'Creator is waiting on you',
              body: '${cp.creatorName} needs something from you for ${cp.title}.',
              screen: 'campaign',
              refId: cp.id,
              role: 'client',
              uid: cp.clientUid!,
            );
          }
        case 'waiting_creator':
          await MarketplaceService.updateCampaign(
              cp.id, {'status': 'waiting_creator'});
        case 'delivered':
          await MarketplaceService.markDelivered(cp.id);
          if (cp.clientUid != null) {
            await MarketplaceService.writeNotification(
              title: 'Delivery ready to review',
              body: '${cp.creatorName} delivered ${cp.title}.',
              screen: 'campaign',
              refId: cp.id,
              role: 'client',
              uid: cp.clientUid!,
            );
          }
      }
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Updated.')));
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Update failed: $e')));
      }
    }
  }

  Future<void> _newDateDialog(BuildContext context, Campaign cp) async {
    final d = await showDatePicker(
      context: context,
      initialDate: DateTime.now().add(const Duration(days: 2)),
      firstDate: DateTime.now(),
      lastDate: DateTime.now().add(const Duration(days: 60)),
    );
    if (d == null || !context.mounted) return;
    final note = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Post a new delivery date'),
        content: TextField(
            controller: note,
            decoration: const InputDecoration(
                labelText: 'Note to client (e.g. shoot moved, new date)')),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Save')),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    try {
      await MarketplaceService.postNewDeliveryDate(
          cp.id, d, note.text.trim());
      if (cp.clientUid != null) {
        await MarketplaceService.writeNotification(
          title: 'Delay alert: ${cp.title}',
          body:
              '${cp.creatorName} moved delivery to ${d.day}/${d.month}. Tap to see the updated timeline and reply.',
          screen: 'campaign',
          refId: cp.id,
          role: 'client',
          uid: cp.clientUid!,
        );
      }
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('New date posted.')));
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Failed: $e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<Campaign>>(
      stream: MarketplaceService.campaignsStream(),
      builder: (c, s) {
        final campaigns = s.data ?? [];
        if (campaigns.isEmpty) {
          return const Center(
              child: Text('No campaigns yet. Bookings from the public app appear here.'));
        }
        return ListView(
          padding: const EdgeInsets.all(16),
          children: campaigns.map((cp) {
            final st = cp.effectiveStatus(DateTime.now());
            return Card(
              child: ListTile(
                title: Text('${cp.title}: ${cp.creatorName}'),
                subtitle: Text(
                    '${campaignStatusLabel(st)} · Due ${cp.deliveryDue == null ? 'n/a' : '${cp.deliveryDue!.day}/${cp.deliveryDue!.month}'} · Payment ${cp.paymentStatus} · ${cp.clientName}'),
                trailing: PopupMenuButton<String>(
                  onSelected: (v) {
                    if (v == 'new_date') {
                      _newDateDialog(context, cp);
                    } else if (v == 'chat') {
                      Navigator.of(context).push(MaterialPageRoute(
                          builder: (_) => ChatThreadPage(
                              campaignId: cp.id,
                              title: cp.clientName,
                              subtitle: 'Booking ${cp.bookingId} · ${cp.type}',
                              sender: 'creator')));
                    } else if (v == 'deliverables') {
                      Navigator.of(context).push(MaterialPageRoute(
                          builder: (_) =>
                              _DeliverablesPage(campaign: cp)));
                    } else {
                      _act(context, cp, v);
                    }
                  },
                  itemBuilder: (_) => [
                    const PopupMenuItem(value: 'accept', child: Text('Accept brief')),
                    const PopupMenuItem(value: 'waiting_client', child: Text('Waiting on client')),
                    const PopupMenuItem(value: 'waiting_creator', child: Text('Waiting on creator')),
                    const PopupMenuItem(value: 'delivered', child: Text('Mark delivered')),
                    const PopupMenuItem(value: 'new_date', child: Text('Post new date')),
                    const PopupMenuItem(value: 'deliverables', child: Text('Deliverables')),
                    // Chat initiation rule: the creator may only reply
                    // once the client has messaged; the thread page
                    // composer gate is the backstop even if reached.
                    PopupMenuItem(
                        value: 'chat',
                        enabled: cp.clientMessaged,
                        child: Text(cp.clientMessaged
                            ? 'Message client'
                            : 'Message client (client messages first)')),
                  ],
                ),
              ),
            );
          }).toList(),
        );
      },
    );
  }
}

class _DeliverablesPage extends StatefulWidget {
  final Campaign campaign;
  const _DeliverablesPage({required this.campaign});
  @override
  State<_DeliverablesPage> createState() => _DeliverablesPageState();
}

class _DeliverablesPageState extends State<_DeliverablesPage> {
  final _newItem = TextEditingController();
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('Deliverables: ${widget.campaign.title}')),
      body: StreamBuilder<Campaign?>(
        stream:
            MarketplaceService.campaignStream(widget.campaign.id),
        builder: (c, s) {
          final cp = s.data ?? widget.campaign;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              ...cp.deliverables.asMap().entries.map((e) => Card(
                    child: CheckboxListTile(
                      value: e.value['done'] == true,
                      onChanged: (v) =>
                          MarketplaceService.setDeliverableDone(
                              cp.id, e.key, v ?? false),
                      title: Text('${e.value['title'] ?? ''}'),
                    ),
                  )),
              const SizedBox(height: 12),
              Row(children: [
                Expanded(
                    child: TextField(
                        controller: _newItem,
                        decoration: const InputDecoration(
                            labelText: 'New checklist item',
                            border: OutlineInputBorder()))),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: () async {
                    final title = _newItem.text.trim();
                    if (title.isEmpty) return;
                    final items = [
                      ...cp.deliverables,
                      {'title': title, 'done': false},
                    ];
                    await MarketplaceService.updateCampaign(
                        cp.id, {'deliverables': items});
                    _newItem.clear();
                  },
                  child: const Text('Add'),
                ),
              ]),
              const SizedBox(height: 8),
              const Text(
                  'Checked items show as done on the client campaign screen.',
                  style:
                      TextStyle(fontSize: 12, color: MarketplaceTheme.muted)),
            ],
          );
        },
      ),
    );
  }
}

// ---------------- Admin: Creators ----------------

/// Creator management: identity, engagement, UPI settings with live QR
/// preview, payout settings, Featured plans and purchase, and UPI receipt
/// confirmation. Everything here writes to the creators collection the
/// public app reads — no values are hardcoded.
class CreatorsPage extends StatefulWidget {
  final ViewAsCallback? onViewAs;
  const CreatorsPage({super.key, this.onViewAs});
  @override
  State<CreatorsPage> createState() => _CreatorsPageState();
}

class _CreatorsPageState extends State<CreatorsPage> {
  String? _selectedId;
  final _display = TextEditingController(),
      _creator = TextEditingController(),
      _handle = TextEditingController(),
      _city = TextEditingController(),
      _style = TextEditingController(),
      _bio = TextEditingController(),
      _followers = TextEditingController(),
      _phone = TextEditingController(),
      _upiId = TextEditingController(),
      _upiName = TextEditingController(),
      _upiPhone = TextEditingController(),
      _payoutUpi = TextEditingController(),
      _payoutBank = TextEditingController();
  // Category is picked from the canonical list, never free text, so
  // the admin editor and registration can never drift apart.
  String? _selectedCategory;
  final _wViews = TextEditingController(),
      _wLikes = TextEditingController(),
      _wComments = TextEditingController(),
      _wShares = TextEditingController(),
      _mViews = TextEditingController(),
      _mLikes = TextEditingController(),
      _mComments = TextEditingController(),
      _mShares = TextEditingController();
  // Public stats shown on the profile + ranking. completedCount grows
  // automatically on delivery; rating comes from server-verified
  // ratings. The owner sets these here only for legacy creators whose
  // history predates the aggregates.
  final _completed = TextEditingController(),
      _ratingAvg = TextEditingController(),
      _ratingCount = TextEditingController();
  bool _loadedFor = false;
  String _loadedId = '';

  void _fill(Creator cr) {
    if (_loadedFor && _loadedId == cr.id) return;
    _loadedFor = true;
    _loadedId = cr.id;
    _display.text = cr.displayName;
    _creator.text = cr.creatorName;
    _handle.text = cr.handle;
    _city.text = cr.city;
    final existingCategory = canonicalCreatorCategory(cr.category);
    _selectedCategory = existingCategory.isEmpty ? null : existingCategory;
    _style.text = cr.contentStyle;
    _bio.text = cr.bio ?? '';
    _followers.text = cr.followersText ?? '';
    _phone.text = cr.phone ?? '';
    _upiId.text = cr.upiId ?? '';
    _upiName.text = cr.upiName ?? '';
    _upiPhone.text = cr.upiPhone ?? '';
    _payoutUpi.text = cr.payoutUpiId ?? '';
    _payoutBank.text = cr.payoutBank ?? '';
    _wViews.text = cr.weekViews?.toString() ?? '';
    _wLikes.text = cr.weekLikes?.toString() ?? '';
    _wComments.text = cr.weekComments?.toString() ?? '';
    _wShares.text = cr.weekShares?.toString() ?? '';
    _mViews.text = cr.monthViews?.toString() ?? '';
    _mLikes.text = cr.monthLikes?.toString() ?? '';
    _mComments.text = cr.monthComments?.toString() ?? '';
    _mShares.text = cr.monthShares?.toString() ?? '';
    _completed.text = cr.completedCount.toString();
    _ratingAvg.text = cr.ratingAvg > 0 ? cr.ratingAvg.toStringAsFixed(1) : '';
    _ratingCount.text = cr.ratingCount > 0 ? cr.ratingCount.toString() : '';
  }

  Future<void> _save(String id) async {
    final upi = _upiId.text.trim();
    if (upi.isNotEmpty && !isValidUpiId(upi)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('UPI ID looks wrong. It should read like name@bank.')));
      return;
    }
    int? n(TextEditingController t) => int.tryParse(t.text);
    await MarketplaceService.saveCreator(id, {
      'displayName': _display.text.trim(),
      'creatorName': _creator.text.trim(),
      'handle': _handle.text.trim(),
      'city': _city.text.trim(),
      'category': _selectedCategory ?? '',
      'contentStyle': _style.text.trim(),
      'bio': _bio.text.trim(),
      'followersText': _followers.text.trim(),
      'phone': _phone.text.trim(),
      'upiId': upi.isEmpty ? null : upi,
      'upiName': _upiName.text.trim(),
      'upiPhone': _upiPhone.text.trim(),
      'payoutUpiId': _payoutUpi.text.trim(),
      'payoutBank': _payoutBank.text.trim(),
      'weekViews': n(_wViews),
      'weekLikes': n(_wLikes),
      'weekComments': n(_wComments),
      'weekShares': n(_wShares),
      'monthViews': n(_mViews),
      'monthLikes': n(_mLikes),
      'monthComments': n(_mComments),
      'monthShares': n(_mShares),
      'completedCount': n(_completed) ?? 0,
      'ratingAvg': double.tryParse(_ratingAvg.text) ?? 0,
      'ratingCount': n(_ratingCount) ?? 0,
    });
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Creator saved.')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<Creator>>(
      stream: MarketplaceService.creatorsStream(),
      builder: (c, s) {
        final creators = s.data ?? [];
        final selected = _selectedId == null
            ? null
            : creators.where((x) => x.id == _selectedId).firstOrNull;
        if (selected != null) _fill(selected);
        return ListView(padding: const EdgeInsets.all(16), children: [
          const Text('Creators',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          if (creators.isEmpty)
            const Card(
              child: ListTile(
                title: Text('No creators yet'),
                subtitle: Text(
                    'Load the Kya Bro creator below. Other creators join by creating their creator document. Nothing is invented here.'),
              ),
            )
          else
            ...creators.map((cr) => Card(
                  color: _selectedId == cr.id
                      ? MarketplaceTheme.card2
                      : MarketplaceTheme.card,
                  child: ListTile(
                    leading: CreatorAvatar(initials: cr.initials),
                    title: Text(cr.displayName),
                    subtitle: Text(
                        '${cr.handle} · ${cr.city}${cr.isFeatured ? ' · Featured until ${cr.featuredUntil!.day}/${cr.featuredUntil!.month}' : ''}'),
                    trailing: cr.hasUpi
                        ? const MPBadge('UPI set', amber: false)
                        : const Text('No UPI',
                            style: TextStyle(
                                color: MarketplaceTheme.muted)),
                    onTap: () => setState(() {
                      _selectedId = cr.id;
                      _loadedFor = false;
                    }),
                  ),
                )),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: () async {
              await MarketplaceService.seedKyaBroCreator();
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                    content: Text(
                        'Kya Bro creator loaded (identity only). Fill engagement, prices and UPI below.')));
              }
              setState(() => _selectedId = 'kya-bro');
            },
            child: const Text('Load Kya Bro creator'),
          ),
          if (selected != null) ...[
            const SizedBox(height: 16),
            Text('Edit ${selected.displayName}',
                style:
                    const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            if (widget.onViewAs != null) ...[
              const SizedBox(height: 8),
              OutlinedButton.icon(
                icon: const Icon(Icons.visibility),
                label: Text('View as ${selected.displayName}'),
                onPressed: () => widget.onViewAs!(
                  targetUid: selected.id,
                  targetLabel: selected.displayName,
                  targetRole: AppRole.creator,
                ),
              ),
              const Text('Opens this creator account exactly as they see it. Every action is audited.',
                  style: TextStyle(fontSize: 12, color: MarketplaceTheme.muted)),
            ],
            TextField(controller: _display, decoration: const InputDecoration(labelText: 'Display name')),
            TextField(controller: _creator, decoration: const InputDecoration(labelText: 'Creator name')),
            TextField(controller: _handle, decoration: const InputDecoration(labelText: 'Handle')),
            TextField(controller: _city, decoration: const InputDecoration(labelText: 'City')),
            DropdownButtonFormField<String>(
              initialValue: _selectedCategory,
              decoration: const InputDecoration(labelText: 'Category'),
              hint: const Text('Pick a category'),
              isExpanded: true,
              items: creatorCategoryOptions(_selectedCategory)
                  .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                  .toList(),
              onChanged: (v) => setState(() => _selectedCategory = v),
            ),
            TextField(controller: _style, decoration: const InputDecoration(labelText: 'Content style')),
            TextField(controller: _bio, decoration: const InputDecoration(labelText: 'Bio')),
            TextField(controller: _followers, decoration: const InputDecoration(labelText: 'Followers text (e.g. 32.4K followers)')),
            TextField(controller: _phone, decoration: const InputDecoration(labelText: 'Phone (public bio number)')),
            const SizedBox(height: 12),
            const Text('Engagement (owner-entered, shown as-is)',
                style: TextStyle(fontWeight: FontWeight.bold)),
            Row(children: [Expanded(child: TextField(controller: _wViews, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Week views'))), const SizedBox(width: 8), Expanded(child: TextField(controller: _wLikes, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Week likes')))]),
            Row(children: [Expanded(child: TextField(controller: _wComments, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Week comments'))), const SizedBox(width: 8), Expanded(child: TextField(controller: _wShares, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Week shares')))]),
            Row(children: [Expanded(child: TextField(controller: _mViews, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Month views'))), const SizedBox(width: 8), Expanded(child: TextField(controller: _mLikes, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Month likes')))]),
            Row(children: [Expanded(child: TextField(controller: _mComments, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Month comments'))), const SizedBox(width: 8), Expanded(child: TextField(controller: _mShares, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Month shares')))]),
            const SizedBox(height: 12),
            const Text('UPI settings: money goes to this UPI ID',
                style: TextStyle(fontWeight: FontWeight.bold)),
            TextField(controller: _upiId, decoration: const InputDecoration(labelText: 'UPI ID (e.g. name@okhdfc)')),
            TextField(controller: _upiName, decoration: const InputDecoration(labelText: 'Name on UPI account')),
            TextField(controller: _upiPhone, decoration: const InputDecoration(labelText: 'UPI mobile number')),
            const SizedBox(height: 8),
            if (isValidUpiId(_upiId.text))
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(children: [
                    const Text('Your payment QR preview',
                        style: TextStyle(fontWeight: FontWeight.bold)),
                    const SizedBox(height: 8),
                    Container(
                      color: Colors.white,
                      padding: const EdgeInsets.all(8),
                      child: QrImageView(
                        data:
                            'upi://pay?pa=${Uri.encodeComponent(_upiId.text.trim())}&pn=${Uri.encodeComponent(_upiName.text.trim().isEmpty ? selected.displayName : _upiName.text.trim())}&cu=INR',
                        version: QrVersions.auto,
                        size: 140,
                        backgroundColor: Colors.white,
                      ),
                    ),
                    const Text(
                        'Clients see this QR with the booking amount filled in.',
                        style: TextStyle(
                            color: MarketplaceTheme.muted, fontSize: 12)),
                  ]),
                ),
              ),
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: () async {
                final upi = _upiId.text.trim();
                if (!isValidUpiId(upi)) {
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                      content: Text('Enter a valid UPI ID first.')));
                  return;
                }
                final uri = buildUpiUri(
                    upiId: upi, amount: 1, note: 'Kya Bro UPI test');
                final ok = await launchUpi(uri);
                if (!ok && mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                      content: Text('No UPI app found on this phone.')));
                }
              },
              child: const Text('Send test payment ₹1'),
            ),
            const SizedBox(height: 12),
            const Text('Payout settings',
                style: TextStyle(fontWeight: FontWeight.bold)),
            TextField(controller: _payoutUpi, decoration: const InputDecoration(labelText: 'Payout UPI ID')),
            TextField(controller: _payoutBank, decoration: const InputDecoration(labelText: 'Bank account (e.g. HDFC Bank, ending 4821)')),
            const SizedBox(height: 12),
            const Text('Listing fee + public stats',
                style: TextStyle(fontWeight: FontWeight.bold)),
            SwitchListTile(
              title: Text(selected.listingPaid ? 'Listing fee: paid' : 'Listing fee: not paid'),
              subtitle: const Text('Manual override. Normally set by a verified Razorpay payment, never by the creator.'),
              value: selected.listingPaid,
              onChanged: (v) async {
                await MarketplaceService.saveCreator(selected.id, {'listingPaid': v});
              },
            ),
            Row(children: [Expanded(child: TextField(controller: _completed, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Bookings done'))), const SizedBox(width: 8), Expanded(child: TextField(controller: _ratingAvg, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Rating avg (0-5)'))), const SizedBox(width: 8), Expanded(child: TextField(controller: _ratingCount, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Ratings count')))]),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: () => _save(selected.id),
              child: const Text('Save creator'),
            ),
            const SizedBox(height: 16),
            _FeaturedSection(creatorId: selected.id),
          ],
        ]);
      },
    );
  }
}

/// Featured plans (owner-set prices) + purchase via Razorpay. Featured is
/// paid visibility only: it never changes the rank. Purchase is verified
/// server-side; only a verified payment sets featuredUntil.
class _FeaturedSection extends StatefulWidget {
  final String creatorId;
  const _FeaturedSection({required this.creatorId});
  @override
  State<_FeaturedSection> createState() => _FeaturedSectionState();
}

class _FeaturedSectionState extends State<_FeaturedSection> {
  final _name = TextEditingController();
  final _days = TextEditingController(text: '14');
  final _price = TextEditingController();
  bool _paying = false;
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

  Future<void> _buy(FeaturedPlan plan) async {
    if (plan.price == null || plan.price! <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('This plan has no price yet. Set one first.')));
      return;
    }
    setState(() => _paying = true);
    try {
      final order = await FunctionsService.createFeaturedOrder(
          creatorId: widget.creatorId, planId: plan.id);
      final orderId = order['orderId'] as String?;
      final keyId = order['keyId'] as String?;
      if (orderId == null || keyId == null) {
        throw Exception('Server did not return an order. Deploy Cloud Functions first (see README).');
      }
      _payment.onSuccess = (pid, oid, sig) async {
        try {
          final v = await FunctionsService.verifyFeaturedPayment(
            creatorId: widget.creatorId,
            planId: plan.id,
            paymentId: pid,
            orderId: oid,
            signature: sig,
          );
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                content: Text(v['verified'] == true
                    ? 'Featured is live.'
                    : 'Payment could not be verified. Featured not activated.')));
          }
        } catch (e) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text('Verification pending: $e')));
          }
        } finally {
          if (mounted) setState(() => _paying = false);
        }
      };
      _payment.onFailure = (m) {
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text('Payment: $m')));
        }
        if (mounted) setState(() => _paying = false);
      };
      final opened = _payment.openCheckoutWithOrder(
        keyId: keyId,
        orderId: orderId,
        amountInr: plan.price!,
        bookingId: 'featured_${plan.id}',
        name: 'Kya Bro Featured',
      );
      if (!opened && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Checkout could not open.')));
        setState(() => _paying = false);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Featured buy failed: $e')));
      }
      if (mounted) setState(() => _paying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<Creator?>(
      stream: MarketplaceService.creatorStream(widget.creatorId),
      builder: (c, csnap) {
        final cr = csnap.data;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Featured',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            if (cr?.isFeatured == true)
              Card(
                child: ListTile(
                  title: const Text('Featured is live'),
                  subtitle: Text(
                      'Ends ${cr!.featuredUntil!.day}/${cr.featuredUntil!.month} · ${cr.featuredUntil!.difference(DateTime.now()).inDays} days left'),
                ),
              )
            else
              const Card(
                child: ListTile(
                  title: Text('Not featured'),
                  subtitle: Text(
                      'Featured cards show first in browse with the badge. It never changes the rank.'),
                ),
              ),
            const SizedBox(height: 8),
            StreamBuilder<List<FeaturedPlan>>(
              stream: MarketplaceService.featuredPlansStream(),
              builder: (c, s) {
                final plans = s.data ?? [];
                if (plans.isEmpty) {
                  return const Text(
                      'No Featured plans yet. Add one below. Prices are set by the owner, never hardcoded.',
                      style: TextStyle(color: MarketplaceTheme.muted));
                }
                return Column(
                  children: plans.map((p) => Card(
                    child: ListTile(
                      title: Text('${p.name} · ${p.days} days'),
                      subtitle: Text(p.price == null
                          ? 'Price not set'
                          : inr(p.price)),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          FilledButton(
                            onPressed: _paying
                                ? null
                                : () => _buy(p),
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(0, 36),
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 12),
                            ),
                            child: Text(
                                p.price == null
                                    ? 'Set price'
                                    : 'Pay ${inr(p.price)}',
                                softWrap: false),
                          ),
                          IconButton(
                            icon: const Icon(Icons.delete),
                            onPressed: () =>
                                MarketplaceService.deleteFeaturedPlan(p.id),
                          ),
                        ],
                      ),
                    ),
                  )).toList(),
                );
              },
            ),
            const SizedBox(height: 8),
            const Text('Add a Featured plan',
                style: TextStyle(fontWeight: FontWeight.bold)),
            TextField(controller: _name,
                decoration: const InputDecoration(labelText: 'Plan name (e.g. 14 days)')),
            Row(children: [
              Expanded(
                  child: TextField(
                      controller: _days,
                      keyboardType: TextInputType.number,
                      decoration:
                          const InputDecoration(labelText: 'Days'))),
              const SizedBox(width: 8),
              Expanded(
                  child: TextField(
                      controller: _price,
                      keyboardType: TextInputType.number,
                      decoration:
                          const InputDecoration(labelText: 'Price ₹'))),
            ]),
            const SizedBox(height: 8),
            FilledButton(
              onPressed: () async {
                final days = int.tryParse(_days.text) ?? 0;
                if (_name.text.trim().isEmpty || days <= 0) {
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                      content: Text('Enter a plan name and days.')));
                  return;
                }
                await MarketplaceService.saveFeaturedPlan(
                    _name.text.trim().toLowerCase().replaceAll(' ', '_'), {
                  'name': _name.text.trim(),
                  'days': days,
                  'price': double.tryParse(_price.text),
                });
                _name.clear();
                _price.clear();
              },
              child: const Text('Save plan'),
            ),
          ],
        );
      },
    );
  }
}
