import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'admin_ui.dart';
import 'animations.dart';
import 'campaigns_ui.dart';
import 'config.dart';
import 'creator_registration.dart';
import 'device_calendar_service.dart';
import 'firestore_service.dart';
import 'functions_service.dart';
import 'marketplace.dart';
import 'marketplace_models.dart';
import 'marketplace_service.dart';
import 'marketplace_theme.dart';
import 'models.dart';
import 'notification_service.dart';
import 'payment_service.dart';
import 'roles.dart';
import 'splash.dart';
import 'upi_service.dart';
import 'urgency.dart';

final appNavigatorKey = GlobalKey<NavigatorState>();

/// Stopwatch started at main() entry: the first-frame and backend-ready
/// timings below print to logcat so a real cold start can be measured on
/// a device (look for the STARTUP lines).
final _startupStopwatch = Stopwatch()..start();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
  // Booking navigation for the marketplace screens (no import cycle:
  // marketplace.dart only holds the callback).
  MarketplaceNavigation.openBooking =
      (context, creatorId, creatorName, {String? service}) =>
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => BookingPage(
                creatorId: creatorId,
                creatorName: creatorName,
                initialService: service,
              ),
            ),
          );
  // First frame first: runApp immediately so the splash paints without
  // waiting on the network. Backend init runs behind the splash (see
  // StartupGate); it used to block the first frame and left a black
  // screen for seconds on slow mobile data.
  runApp(const KyaBroApp());
}

/// Backend init that used to run before runApp: Firebase, anonymous
/// sign-in (a Firebase ID token for the Worker), FCM registration.
/// Same steps, same best-effort catches, only later: it now runs while
/// the splash is on screen instead of before the first frame.
Future<void> _initBackend() async {
  if (AppConfig.firebaseConfigured) {
    try {
      await Firebase.initializeApp(
        options: FirebaseOptions(
          apiKey: AppConfig.firebaseApiKey,
          appId: AppConfig.firebaseAppId,
          messagingSenderId: AppConfig.firebaseMessagingSenderId,
          projectId: AppConfig.firebaseProjectId,
          storageBucket: AppConfig.firebaseStorageBucket,
        ),
      );
      FirestoreService.available = true;
      // Anonymous sign-in is best-effort: it gives the app a Firebase ID
      // token to present to the Cloudflare Worker (see functions_service).
      try {
        await FirebaseAuth.instance.signInAnonymously();
      } catch (_) {}
      // FCM registration is best-effort: the inbox works without push.
      try {
        await NotificationService.init(role: 'client');
      } catch (_) {}
    } catch (_) {
      FirestoreService.available = false;
    }
  }
  debugPrint(
      'STARTUP backend ready after ${_startupStopwatch.elapsedMilliseconds}ms');
}

const _daySlots = ['09:00', '10:00', '11:00', '12:00', '13:00', '14:00', '15:00', '16:00', '17:00', '18:00'];

class KyaBroApp extends StatelessWidget {
  const KyaBroApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'हमर Creators',
        theme: MarketplaceTheme.theme,
        navigatorKey: appNavigatorKey,
        home: const StartupGate(child: HomeShell()),
      );
}

/// Shows the branded splash until backend init finishes (and at least
/// 1200ms, so the splash never flashes). HomeShell mounts only after
/// init, exactly as before, so RoleService never touches Firebase
/// before it exists. The first frame is the splash itself: no black
/// screen while the network init runs.
class StartupGate extends StatefulWidget {
  final Widget child;
  const StartupGate({super.key, required this.child});
  @override
  State<StartupGate> createState() => _StartupGateState();
}

class _StartupGateState extends State<StartupGate> {
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      debugPrint(
          'STARTUP first frame after ${_startupStopwatch.elapsedMilliseconds}ms');
    });
    Future.wait([
      _initBackend(),
      Future<void>.delayed(const Duration(milliseconds: 1200)),
    ]).then((_) {
      if (mounted) setState(() => _ready = true);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready) {
      return const Material(
        color: MarketplaceTheme.bg,
        child: SplashView(),
      );
    }
    return widget.child;
  }
}

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});
  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _tab = 0;
  AppRole _role = AppRole.public;
  StreamSubscription<AppRole>? _roleSub;

  @override
  void initState() {
    super.initState();
    MarketplaceNavigation.openBrowse =
        (_) => setState(() => _tab = 0);
    NotificationService.onTap = openScreen;
    // A notification that launched the app from terminated state arrives
    // before this shell exists; consume it once here.
    final pending = NotificationService.consumePendingTap();
    if (pending != null) {
      WidgetsBinding.instance.addPostFrameCallback(
          (_) => openScreen(pending.screen, pending.refId));
    }
    // Role comes from server state (allowlist doc + creator doc), never
    // from a client-settable field. The Admin tab appears only for the
    // Super Admin; everyone else sees the public tabs.
    _roleSub = RoleService().stream().listen((r) {
      if (mounted) setState(() => _role = r);
    });
  }

  @override
  void dispose() {
    _roleSub?.cancel();
    super.dispose();
  }

  /// Super Admin "View as": opens the target account exactly as that
  /// role sees it. Audited server-side; the target's credentials are
  /// never touched.
  Future<void> _viewAs({
    required String targetUid,
    required String targetLabel,
    required AppRole targetRole,
  }) async {
    final adminUid = FirebaseAuth.instance.currentUser?.uid;
    if (adminUid == null) return;
    await ImpersonationService.instance.start(
      adminUid: adminUid,
      targetUid: targetUid,
      targetLabel: targetLabel,
      targetRole: targetRole,
    );
  }

  Future<void> _exitImpersonation() async {
    final adminUid = FirebaseAuth.instance.currentUser?.uid;
    if (adminUid == null) return;
    await ImpersonationService.instance.stop(adminUid: adminUid);
    if (mounted) setState(() => _tab = 4);
  }

  /// Deep-link routing for notification taps (FCM data payload and inbox
  /// items share these values). Unknown screens open the campaigns list;
  /// a missing refId opens the list for that screen.
  void openScreen(String screen, String? refId) {
    if (!mounted) return;
    void push(Widget page) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        Navigator.of(context)
            .push(MaterialPageRoute(builder: (_) => page));
      });
    }
    switch (screen) {
      case 'chat':
        setState(() => _tab = 2);
        if (refId != null && refId.isNotEmpty) {
          push(ChatThreadPage(
            campaignId: refId,
            title: 'Chat',
            subtitle: 'Booking $refId',
            sender: 'client',
          ));
        }
      case 'campaign':
      case 'booking':
      case 'payment':
        setState(() => _tab = 1);
        if (refId != null && refId.isNotEmpty) {
          push(CampaignDetailPage(campaignId: refId));
        }
      case 'ranking':
        setState(() => _tab = 3);
        push(RankingPage(onOpen: openScreen));
      case 'notifications':
        setState(() => _tab = 3);
        push(NotificationsPage(onOpen: openScreen));
      case 'browse':
      default:
        setState(() => _tab = 0);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ImpersonatedSession?>(
      valueListenable: ImpersonationService.instance,
      builder: (context, session, _) {
        if (session != null) return _buildImpersonationView(session);
        final isAdmin = _role == AppRole.superAdmin;
        final pages = <Widget>[
          BrowsePage(onOpen: openScreen),
          const CampaignsPage(),
          const ChatListPage(),
          MorePage(onOpen: openScreen),
          if (isAdmin) AdminHome(onViewAs: _viewAs),
        ];
        final tab = _tab >= pages.length ? 0 : _tab;
        // No AppBar on any tab: every tab carries its own functional
        // header ("Browse creators" + bell, "My campaigns", "Messages",
        // "More"). No brand title bar anywhere in the shell.
        return Scaffold(
          body: SafeArea(
            top: true,
            bottom: false,
            child: Column(children: [
            if (!FirestoreService.available)
              Container(
                width: double.infinity,
                color: MarketplaceTheme.card2,
                padding: const EdgeInsets.all(10),
                child: const Text(
                  'Firebase is not connected yet. Content shows TBD / updated-by-owner states until the owner completes the Firebase console step (see README). No fake data is shown.',
                  style: TextStyle(
                      fontSize: 13, color: MarketplaceTheme.text),
                ),
              ),
            Expanded(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 250),
                child: Container(key: ValueKey(tab), child: pages[tab]),
              ),
            ),
            ]),
          ),
          bottomNavigationBar: BottomNavigationBar(
            currentIndex: tab,
            onTap: (i) => setState(() => _tab = i),
            items: [
              const BottomNavigationBarItem(icon: Icon(Icons.home), label: 'Home'),
              const BottomNavigationBarItem(icon: Icon(Icons.grid_view), label: 'Campaigns'),
              const BottomNavigationBarItem(icon: Icon(Icons.chat_bubble_outline), label: 'Chat'),
              const BottomNavigationBarItem(icon: Icon(Icons.menu), label: 'More'),
              if (isAdmin)
                const BottomNavigationBarItem(icon: Icon(Icons.admin_panel_settings), label: 'Admin'),
            ],
          ),
        );
      },
    );
  }

  /// The impersonated account's own view, under a red banner that says
  /// exactly whose account this is. Exiting returns to the Admin tab.
  Widget _buildImpersonationView(ImpersonatedSession session) {
    final Widget body;
    if (session.targetRole == AppRole.creator) {
      body = StreamBuilder<Creator?>(
        stream: MarketplaceService.creatorStream(session.targetUid),
        builder: (c, snap) {
          final cr = snap.data;
          if (cr == null) {
            return const Center(
                child: Text('Creator not found.'));
          }
          return CreatorDashboardPage(
            uid: session.targetUid,
            creator: cr,
            onOpen: openScreen,
          );
        },
      );
    } else {
      body = ClientBookingsView(
        clientUid: session.targetUid,
        clientLabel: session.targetLabel,
      );
    }
    return Scaffold(
      body: Column(children: [
        Container(
          width: double.infinity,
          color: const Color(0xFF5A1F1F),
          padding:
              const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(children: [
            const Icon(Icons.visibility, color: Colors.white, size: 18),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Viewing as ${session.targetLabel} (${session.targetRole.name}) — every action is audited.',
                style: const TextStyle(
                    color: Colors.white, fontWeight: FontWeight.bold),
              ),
            ),
            TextButton(
              onPressed: _exitImpersonation,
              child: const Text('Exit',
                  style: TextStyle(color: Colors.white)),
            ),
          ]),
        ),
        Expanded(child: body),
      ]),
    );
  }
}

// ---------------- Booking ----------------

/// What a public client sees of their own data: their bookings with
/// status + payment state. Used for the Super Admin "View as" client view.
class ClientBookingsView extends StatelessWidget {
  final String clientUid;
  final String clientLabel;
  const ClientBookingsView({
    super.key,
    required this.clientUid,
    required this.clientLabel,
  });
  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<Booking>>(
      stream: FirestoreService.clientBookingsStream(clientUid),
      builder: (c, snap) {
        final bookings = (snap.data ?? [])
          ..sort((a, b) => b.slotDate.compareTo(a.slotDate));
        if (bookings.isEmpty) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text('$clientLabel has no bookings yet.'),
            ),
          );
        }
        return ListView(padding: const EdgeInsets.all(16), children: [
          Text('$clientLabel — bookings',
              style:
                  const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          ...bookings.map((b) => Card(
                child: ListTile(
                  title: Text('${b.slotDate} ${b.slotStart}'),
                  subtitle: Text(
                    '${b.service ?? b.type} · ${b.purpose}\n'
                    'Status: ${b.status} · Payment: ${b.paymentStatus}'
                    '${b.urgent ? ' · Urgent (3X)' : ''}',
                  ),
                  isThreeLine: true,
                ),
              )),
        ]);
      },
    );
  }
}

class BookingPage extends StatefulWidget {
  final String creatorId;
  final String creatorName;
  final String? initialService;
  const BookingPage({
    super.key,
    this.creatorId = 'kya-bro',
    this.creatorName = 'Kya Bro',
    this.initialService,
  });
  @override
  State<BookingPage> createState() => _BookingPageState();
}

class _BookingPageState extends State<BookingPage> {
  String _type = 'Video';
  // One simple service, not a split into many creator types: at the end
  // of the day it is all video work.
  String _service = 'Videos';
  bool _urgent = false;
  int _storyCount = 1;
  int _duration = 30; // seconds: 30, 45 or 60 ONLY
  String? _package; // Weekly | Monthly | null
  final _name = TextEditingController();
  final _purpose = TextEditingController();
  DateTime _slotDay = DateTime.now().add(const Duration(days: 1));
  String? _slotTime;
  DateTime? _deliveryDue;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    if (widget.initialService != null &&
        ['Ads', 'Shoots', 'Videos'].contains(widget.initialService)) {
      _service = widget.initialService!;
    }
  }

  DateTime _slotDateTime() {
    final t = (_slotTime ?? '09:00').split(':');
    return DateTime(_slotDay.year, _slotDay.month, _slotDay.day, int.parse(t[0]), int.parse(t[1]));
  }

  double? _basePrice(List<Plan> plans) {
    Plan? byKind(String kind) {
      for (final p in plans) {
        if (p.kind == kind) return p;
      }
      return null;
    }
    if (_package == 'Weekly') return byKind('weekly')?.basePrice;
    if (_package == 'Monthly') return byKind('monthly')?.basePrice;
    if (_type == 'Video') {
      for (final p in plans) {
        if (p.kind == 'video' && p.durationSeconds == _duration) return p.basePrice;
      }
    }
    if (_type == 'Story') {
      for (final p in plans) {
        if (p.kind == 'storyPack' && p.storyCount == _storyCount) return p.basePrice;
      }
    }
    return null;
  }

  Future<void> _submit(List<Plan> plans, double nextDayMultiplier) async {
    if (!FirestoreService.available) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Firebase is not connected yet. Complete the Firebase console step in the README, then book again.')));
      return;
    }
    if (_name.text.trim().isEmpty || _purpose.text.trim().isEmpty || _slotTime == null || _deliveryDue == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Fill name, business/purpose, a slot and a delivery time.')));
      return;
    }
    setState(() => _submitting = true);
    try {
      final orderedAt = DateTime.now();
      // Urgent booking: 3X the base price, no delivery-urgency math.
      final urgency = _urgent
          ? const UrgencyResult(
              'Urgent', urgentMultiplier, 'Urgent booking: 3x base price')
          : calculateUrgency(orderedAt: orderedAt, deliveryDue: _deliveryDue!, nextDayMultiplier: nextDayMultiplier);
      final base = _basePrice(plans);
      final total = urgencyTotal(basePrice: base, multiplier: urgency.multiplier);
      final slotId = Slot.docIdFor(widget.creatorId, _slotDay, _slotTime!);
      final slotStart = _slotDateTime();
      final clientUid = FirebaseAuth.instance.currentUser?.uid;
      final bookingData = <String, dynamic>{
        'creatorId': widget.creatorId,
        'creatorName': widget.creatorName,
        'clientUid': clientUid,
        'name': _name.text.trim(),
        'purpose': _purpose.text.trim(),
        'type': _type,
        'service': _service,
        'urgent': _urgent,
        'storyCount': _type == 'Story' ? _storyCount : null,
        'durationSeconds': _type == 'Video' ? _duration : null,
        'packageKind': _package,
        'slotDate': '${_slotDay.year}-${_slotDay.month.toString().padLeft(2, '0')}-${_slotDay.day.toString().padLeft(2, '0')}',
        'slotStart': _slotTime,
        'slotEnd': Slot.endTimeFor(_slotTime!),
        'deliveryDue': _deliveryDue!.toIso8601String(),
        'urgencyTier': urgency.tierName,
        'multiplier': urgency.multiplier,
        'basePrice': base,
        'totalPrice': total,
        'paymentStatus': 'pending_payment',
      };
      // The marketplace campaign for this booking: same id, created in the
      // same transaction, so a booking and its campaign never exist apart.
      final campaignData = <String, dynamic>{
        'creatorId': widget.creatorId,
        'creatorName': widget.creatorName,
        'clientName': _name.text.trim(),
        'clientUid': clientUid,
        'title': _purpose.text.trim(),
        'type': _type,
        'deliveryDue': Timestamp.fromDate(_deliveryDue!),
        'totalPrice': total,
        'paymentStatus': 'pending_payment',
        'purpose': _purpose.text.trim(),
        'durationSeconds': _type == 'Video' ? _duration : null,
        'storyCount': _type == 'Story' ? _storyCount : null,
        'deliverables': [
          {'title': 'Script received from client', 'done': false},
          {'title': 'Draft video from creator', 'done': false},
          {'title': 'Final post live on profile', 'done': false},
        ],
      };
      final result = await FirestoreService.bookSlotTransaction(
        creatorId: widget.creatorId,
        bookingData: bookingData,
        slotId: slotId,
        slotData: {'date': bookingData['slotDate'], 'startTime': _slotTime, 'endTime': Slot.endTimeFor(_slotTime!), 'status': 'booked'},
        campaignData: campaignData,
        urgent: _urgent,
      );
      final id = result.bookingId;
      if (result.displacedBookingId != null) {
        // The displaced client was notified inside the transaction; tell
        // the creator too, so the moved booking is on their radar.
        await MarketplaceService.notifyBookingChange(
          bookingId: id,
          creatorUid: widget.creatorId,
          title: 'Urgent booking',
          body:
              'An urgent booking took ${bookingData['slotDate']} ${_slotTime}. The previous booking was moved to postponed.',
        );
      }
      if (!mounted) return;
      Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => ConfirmationPage(
          bookingId: id,
          creatorId: widget.creatorId,
          creatorName: widget.creatorName,
          name: _name.text.trim(),
          type: _type,
          storyCount: _type == 'Story' ? _storyCount : null,
          durationSeconds: _type == 'Video' ? _duration : null,
          packageKind: _package,
          slotStart: slotStart,
          deliveryDue: _deliveryDue!,
          urgency: urgency,
          basePrice: base,
          totalPrice: total,
        ),
      ));
    } on StateError catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Booking failed: $e')));
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!FirestoreService.available) {
      return const Center(child: Padding(padding: EdgeInsets.all(24), child: Text('Booking needs Firebase. Complete the Firebase console step in the README, then this form books a real slot.')));
    }
    return StreamBuilder<List<Plan>>(
      stream: FirestoreService.plansStream(),
      builder: (c, planSnap) {
        final plans = planSnap.data ?? [];
        return StreamBuilder<AppSettings>(
          stream: FirestoreService.settingsStream(),
          builder: (c, setSnap) {
            final mult = setSnap.data?.nextDayMultiplier ?? 1.25;
            final base = _basePrice(plans);
            final urgency = _urgent
                ? const UrgencyResult(
                    'Urgent', urgentMultiplier, 'Urgent booking: 3x base price')
                : (_deliveryDue == null
                    ? null
                    : calculateUrgency(orderedAt: DateTime.now(), deliveryDue: _deliveryDue!, nextDayMultiplier: mult));
            final total = urgency == null ? null : urgencyTotal(basePrice: base, multiplier: urgency.multiplier);
            return StreamBuilder<Set<String>>(
              stream: FirestoreService.blockedDaysStream(),
              builder: (c, blockSnap) {
                final blocked = blockSnap.data ?? {};
                return StreamBuilder<List<Slot>>(
                  stream: FirestoreService.slotsForDayStream(widget.creatorId, _slotDay),
                  builder: (c, slotSnap) {
                    final byTime = {for (final s in slotSnap.data ?? []) s.startTime: s};
                    final dayKey = '${_slotDay.year}-${_slotDay.month.toString().padLeft(2, '0')}-${_slotDay.day.toString().padLeft(2, '0')}';
                    final dayBlocked = blocked.contains(dayKey);
                    return ListView(padding: const EdgeInsets.all(16), children: [
                      FadeSlideIn(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          const Text('Booking type', style: TextStyle(fontWeight: FontWeight.bold)),
                          Wrap(spacing: 8, children: ['Story', 'Video', 'Post', 'Carousel'].map((t) => ChoiceChip(label: Text(t), selected: _type == t, onSelected: (_) => setState(() => _type = t))).toList()),
                        ]),
                      ),
                      FadeSlideIn(
                        delayMs: 30,
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          const SizedBox(height: 12),
                          const Text('Service', style: TextStyle(fontWeight: FontWeight.bold)),
                          Wrap(spacing: 8, children: ['Ads', 'Shoots', 'Videos'].map((s) => ChoiceChip(label: Text(s), selected: _service == s, onSelected: (_) => setState(() => _service = s))).toList()),
                          SwitchListTile(
                            title: const Text('Urgent booking — 3X price'),
                            subtitle: const Text('Takes the slot even if it is booked. The current booking is moved to postponed and its client is notified.'),
                            value: _urgent,
                            onChanged: (v) => setState(() => _urgent = v),
                          ),
                        ]),
                      ),
                      if (_type == 'Story') FadeSlideIn(
                        delayMs: 60,
                        child: Column(children: [
                          const SizedBox(height: 12),
                          Row(children: [
                            const Text('How many stories: '),
                            IconButton(icon: const Icon(Icons.remove), onPressed: _storyCount > 1 ? () => setState(() => _storyCount--) : null),
                            Text('$_storyCount'),
                            IconButton(icon: const Icon(Icons.add), onPressed: () => setState(() => _storyCount++)),
                          ]),
                        ]),
                      ),
                      if (_type == 'Video') FadeSlideIn(
                        delayMs: 60,
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          const SizedBox(height: 12),
                          const Text('Video duration', style: TextStyle(fontWeight: FontWeight.bold)),
                          Wrap(spacing: 8, children: [30, 45, 60].map((d) => ChoiceChip(label: Text('${d}s'), selected: _duration == d, onSelected: (_) => setState(() => _duration = d))).toList()),
                        ]),
                      ),
                      FadeSlideIn(
                        delayMs: 120,
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          const SizedBox(height: 12),
                          const Text('Package', style: TextStyle(fontWeight: FontWeight.bold)),
                          Wrap(spacing: 8, children: [
                            ChoiceChip(label: const Text('No package'), selected: _package == null, onSelected: (_) => setState(() => _package = null)),
                            ChoiceChip(label: const Text('Weekly'), selected: _package == 'Weekly', onSelected: (_) => setState(() => _package = 'Weekly')),
                            ChoiceChip(label: const Text('Monthly'), selected: _package == 'Monthly', onSelected: (_) => setState(() => _package = 'Monthly')),
                          ]),
                        ]),
                      ),
                      FadeSlideIn(
                        delayMs: 180,
                        child: Column(children: [
                          const SizedBox(height: 12),
                          TextField(controller: _name, decoration: const InputDecoration(labelText: 'Your name', border: OutlineInputBorder())),
                          const SizedBox(height: 12),
                          TextField(controller: _purpose, decoration: const InputDecoration(labelText: 'Business / purpose', border: OutlineInputBorder())),
                        ]),
                      ),
                      FadeSlideIn(
                        delayMs: 240,
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          const SizedBox(height: 16),
                          const Text('Pick a day and time (booked slots are greyed and cannot be selected, unless this is an urgent booking)', style: TextStyle(fontWeight: FontWeight.bold)),
                          if (_urgent)
                            const Text('Urgent booking can take a booked slot. The current booking is moved to postponed and its client is notified.', style: TextStyle(color: Colors.red)),
                          const SizedBox(height: 8),
                          Row(children: [
                            Expanded(child: Text('Day: $dayKey${dayBlocked ? ' (blocked by owner)' : ''}')),
                            TextButton(
                              onPressed: () async {
                                final picked = await showDatePicker(context: context, initialDate: _slotDay, firstDate: DateTime.now(), lastDate: DateTime.now().add(const Duration(days: 60)));
                                if (picked != null) setState(() { _slotDay = picked; _slotTime = null; });
                              },
                              child: const Text('Change day'),
                            ),
                          ]),
                          if (dayBlocked)
                            const Text('This day is blocked by the owner. Pick another day.', style: TextStyle(color: Colors.red))
                          else
                            Wrap(spacing: 8, runSpacing: 8, children: _daySlots.map((t) {
                              final slot = byTime[t];
                              final occupied = slot != null && !slot.bookable;
                              final selected = _slotTime == t;
                              return ChoiceChip(
                                label: Text(occupied ? (_urgent ? '$t (booked — urgent)' : '$t (booked)') : t),
                                selected: selected,
                                selectedColor: MarketplaceTheme.amber,
                                disabledColor: MarketplaceTheme.card2,
                                onSelected: (occupied && !_urgent) ? null : (_) => setState(() => _slotTime = t),
                              );
                            }).toList()),
                        ]),
                      ),
                      FadeSlideIn(
                        delayMs: 300,
                        child: Column(children: [
                          const SizedBox(height: 16),
                          Row(children: [
                            Expanded(child: Text(_deliveryDue == null ? 'Delivery needed by: not set' : 'Delivery needed by: ${_deliveryDue.toString()}')),
                            TextButton(
                              onPressed: () async {
                                final d = await showDatePicker(context: context, initialDate: DateTime.now().add(const Duration(days: 3)), firstDate: DateTime.now(), lastDate: DateTime.now().add(const Duration(days: 60)));
                                if (d == null) return;
                                final tod = await showTimePicker(context: context, initialTime: const TimeOfDay(hour: 18, minute: 0));
                                if (tod == null) return;
                                setState(() => _deliveryDue = DateTime(d.year, d.month, d.day, tod.hour, tod.minute));
                              },
                              child: const Text('Set delivery'),
                            ),
                          ]),
                        ]),
                      ),
                      FadeSlideIn(
                        delayMs: 360,
                        child: Column(children: [
                          const SizedBox(height: 12),
                          Card(
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                const Text('Price breakdown', style: TextStyle(fontWeight: FontWeight.bold)),
                                Text('Base price: ${base == null ? 'TBD (set by owner)' : base.toStringAsFixed(0)}'),
                                if (urgency != null) ...[
                                  Text('Urgency tier: ${urgency.tierName}'),
                                  Text('Multiplier: ${urgency.multiplier}x'),
                                  Text('Formula: ${urgency.formula}'),
                                  Text('Total: ${total == null ? 'TBD until a base price is set' : total.toStringAsFixed(0)}'),
                                ] else
                                  const Text('Set a delivery time to see the urgency tier.'),
                              ]),
                            ),
                          ),
                        ]),
                      ),
                      FadeSlideIn(
                        delayMs: 420,
                        child: Column(children: [
                          const SizedBox(height: 16),
                          AnimatedPress(
                            child: FilledButton(
                              onPressed: _submitting || dayBlocked ? null : () => _submit(plans, mult),
                              child: Text(_submitting ? 'Booking…' : 'Confirm booking'),
                            ),
                          ),
                          const SizedBox(height: 8),
                          const Text('Payment: if no Razorpay key is configured, the booking is saved as pending payment and the owner confirms it. No payment is faked.', style: TextStyle(fontSize: 12, color: MarketplaceTheme.muted)),
                        ]),
                      ),
                    ]);
                  },
                );
              },
            );
          },
        );
      },
    );
  }
}

// ---------------- Confirmation ----------------

class ConfirmationPage extends StatefulWidget {
  final String bookingId, name, type;
  final String creatorId, creatorName;
  final int? storyCount, durationSeconds;
  final String? packageKind;
  final DateTime slotStart, deliveryDue;
  final UrgencyResult urgency;
  final double? basePrice, totalPrice;
  const ConfirmationPage({
    super.key,
    required this.bookingId,
    required this.creatorId,
    required this.creatorName,
    required this.name,
    required this.type,
    this.storyCount,
    this.durationSeconds,
    this.packageKind,
    required this.slotStart,
    required this.deliveryDue,
    required this.urgency,
    this.basePrice,
    this.totalPrice,
  });
  @override
  State<ConfirmationPage> createState() => _ConfirmationPageState();
}

class _ConfirmationPageState extends State<ConfirmationPage> {
  String? _calendarNote;
  bool _paying = false;
  String _paymentStatus = 'pending_payment';
  String? _paymentNote;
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

  Future<void> _refreshPaymentStatus() async {
    final d = await FirebaseFirestore.instance.collection('bookings').doc(widget.bookingId).get();
    final s = (d.data()?['paymentStatus'] as String?) ?? 'pending_payment';
    if (mounted) setState(() => _paymentStatus = s);
  }

  /// Full payment flow (see PaymentService doc):
  /// server order -> checkout -> server signature verification -> paid.
  /// Without deployed functions: direct checkout fallback, booking stays
  /// pending_payment with payment ids recorded for owner confirmation.
  /// Verification failure -> failed. Gateway dismiss/failure -> stays
  /// pending_payment so the booker can retry; nothing is faked as paid.
  Future<void> _pay() async {
    if (widget.totalPrice == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Total is TBD until the owner sets a price. Payment opens once a price exists.')));
      return;
    }
    setState(() => _paying = true);
    final payment = _payment;
    try {
      Map<String, dynamic>? order;
      try {
        order = await FunctionsService.createRazorpayOrder(bookingId: widget.bookingId);
      } catch (_) {
        order = null; // functions not deployed yet -> fallback below
      }
      if (order != null && order['orderId'] != null && order['keyId'] != null) {
        payment.onSuccess = (pid, oid, sig) async {
          try {
            final v = await FunctionsService.verifyRazorpayPayment(
              bookingId: widget.bookingId,
              paymentId: pid,
              orderId: oid,
              signature: sig,
            );
            if (v['verified'] == true) {
              if (mounted) setState(() { _paymentStatus = 'paid'; _paymentNote = null; });
              if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Payment verified and successful.')));
            } else {
              await FirestoreService.setBookingPaymentStatus(widget.bookingId, 'failed');
              if (mounted) setState(() { _paymentStatus = 'failed'; _paymentNote = 'Signature verification failed on the server.'; });
              if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Payment could not be verified. Status: failed.')));
            }
          } catch (e) {
            if (mounted) setState(() => _paymentNote = 'Payment received but verification is pending: $e');
            if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Payment received, verification pending: $e')));
          } finally {
            if (mounted) setState(() => _paying = false);
          }
        };
        payment.onFailure = (m) {
          if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Payment: $m')));
          if (mounted) setState(() => _paying = false);
        };
        final opened = payment.openCheckoutWithOrder(
          keyId: order['keyId'] as String,
          orderId: order['orderId'] as String,
          amountInr: widget.totalPrice!,
          bookingId: widget.bookingId,
          name: widget.name,
        );
        if (!opened) {
          if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Checkout could not open. Booking stays pending payment.')));
          if (mounted) setState(() => _paying = false);
        }
        return;
      }
      // Fallback: functions not deployed. Direct checkout with the
      // owner-set key (admin Payments tab) or the build-time key.
      final settings = await FirestoreService.settingsOnce();
      final keyId = PaymentService.effectiveKeyId(settings.razorpayKeyId);
      if (keyId == null) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('No Razorpay key configured yet and Cloud Functions are not deployed. Booking stays pending payment; the owner confirms it in the admin app.')));
        if (mounted) setState(() => _paying = false);
        return;
      }
      payment.onSuccess = (pid, oid, sig) async {
        await FirestoreService.saveBookingPaymentDetails(widget.bookingId, {
          'razorpayPaymentId': pid,
          'razorpayOrderId': oid,
          'razorpaySignature': sig,
          'paymentVerification': 'pending_owner_confirmation',
        });
        if (mounted) setState(() => _paymentNote = 'Payment received. Awaiting owner confirmation in the admin app (deploy Cloud Functions for automatic verification).');
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Payment received. Owner confirms it in the admin app.')));
        if (mounted) setState(() => _paying = false);
      };
      payment.onFailure = (m) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Payment: $m')));
        if (mounted) setState(() => _paying = false);
      };
      final opened = payment.openCheckoutDirect(
        keyId: keyId,
        amountInr: widget.totalPrice!,
        bookingId: widget.bookingId,
        name: widget.name,
      );
      if (!opened) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Checkout could not open. Booking stays pending payment.')));
        if (mounted) setState(() => _paying = false);
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Payment error: $e')));
      if (mounted) setState(() => _paying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Booking summary')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        FadeSlideIn(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Booking saved: ${widget.bookingId}', style: const TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            Text('Name: ${widget.name}'),
            Text('Type: ${widget.type}${widget.storyCount != null ? ' x ${widget.storyCount}' : ''}${widget.durationSeconds != null ? ' (${widget.durationSeconds}s)' : ''}'),
            if (widget.packageKind != null) Text('Package: ${widget.packageKind}'),
            Text('Slot: ${widget.slotStart}'),
            Text('Delivery needed by: ${widget.deliveryDue}'),
            Text('Urgency: ${widget.urgency.tierName} (${widget.urgency.multiplier}x)'),
            Text('Formula: ${widget.urgency.formula}'),
            Text('Base price: ${widget.basePrice == null ? 'TBD (set by owner)' : widget.basePrice.toString()}'),
            Text('Total: ${widget.totalPrice == null ? 'TBD until a base price is set' : widget.totalPrice.toString()}'),
          ]),
        ),
        FadeSlideIn(
          delayMs: 80,
          child: Column(children: [
            const SizedBox(height: 8),
            Row(children: [
              Expanded(child: Text('Payment status: $_paymentStatus', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold))),
              TextButton(onPressed: _refreshPaymentStatus, child: const Text('Refresh')),
            ]),
            if (_paymentNote != null) Text(_paymentNote!, style: const TextStyle(fontSize: 13)),
          ]),
        ),
        FadeSlideIn(
          delayMs: 160,
          child: Column(children: [
            const SizedBox(height: 16),
            AnimatedPress(
              child: FilledButton(
                onPressed: _paying ? null : _pay,
                child: const Text('Pay now (Razorpay)'),
              ),
            ),
            const SizedBox(height: 8),
            OutlinedButton(
          onPressed: () async {
            if (widget.totalPrice == null) {
              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Total is TBD until the owner sets a price. Payment opens once a price exists.')));
              return;
            }
            final creator =
                await MarketplaceService.creatorOnce(widget.creatorId);
            final upiId = creator?.upiId;
            if (!mounted) return;
            if (upiId == null || !isValidUpiId(upiId)) {
              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('This creator has not set a UPI ID yet. Pay by Razorpay instead, or ask the creator to add UPI in the admin app.')));
              return;
            }
            Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => UpiPaymentPage(
                bookingId: widget.bookingId,
                creatorId: widget.creatorId,
                creatorName: widget.creatorName,
                upiId: upiId,
                amount: widget.totalPrice!,
              ),
            ));
          },
          child: const Text('Pay by UPI (to creator directly)'),
        ),
        const SizedBox(height: 8),
        OutlinedButton(
          onPressed: () async {
            final ok = await DeviceCalendarService().addConfirmedBooking(
              title: 'हमर Creators booking: ${widget.type}',
              start: widget.slotStart,
              end: widget.slotStart.add(const Duration(hours: 1)),
              description: 'Booking ${widget.bookingId} for ${widget.name}. Delivery by ${widget.deliveryDue}.',
            );
            setState(() => _calendarNote = ok ? 'Added to your phone calendar.' : 'Could not add to calendar. Check calendar permission and try again.');
          },
          child: const Text('Add to my phone calendar'),
        ),
        if (_calendarNote != null) Text(_calendarNote!),
        const SizedBox(height: 12),
        const Text('Email note: an email to Himanshu is sent by a server-side sender (see README). Until that backend step is done, this summary is shown here for manual sending. No email is claimed as sent from the app itself.', style: TextStyle(fontSize: 12, color: MarketplaceTheme.muted)),
          ]),
        ),
      ]),
    );
  }
}
