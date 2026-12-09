// Firebase Cloud Messaging (free tier) + deep-link routing.
//
// Every notification carries a data payload {screen, refId} and tapping it
// opens the app straight to that screen. The payload fields are the same
// values the Notifications screen shows in its "Opens:" line, so the push
// and the inbox always agree.
//
// Routing goes through [onTap], which the app sets at startup to its real
// navigator. No route is faked: an unknown screen value opens the
// campaigns list, and a missing refId opens the list for that screen.

import 'package:firebase_messaging/firebase_messaging.dart';
import 'marketplace_service.dart';

/// FCM data payload contract (server functions and the app both use it):
///   screen: campaign | chat | payment | booking | ranking | browse
///   refId: campaign/booking id, or empty
typedef NotificationTapHandler = void Function(String screen, String? refId);

class NotificationService {
  static NotificationTapHandler? onTap;
  static bool _initialized = false;
  static ({String screen, String? refId})? _pendingTap;

  /// A tap that arrived before the app shell registered its handler
  /// (terminated-state launch). The shell consumes it once at startup.
  static ({String screen, String? refId})? consumePendingTap() {
    final p = _pendingTap;
    _pendingTap = null;
    return p;
  }

  /// Must run after Firebase.initializeApp. Registers the device token
  /// (role client in the public app, creator in the admin app) so Cloud
  /// Functions can push to this device, and wires tap handling for
  /// terminated / background / foreground states.
  static Future<void> init({required String role}) async {
    if (_initialized) return;
    _initialized = true;
    final messaging = FirebaseMessaging.instance;
    await messaging.requestPermission(alert: true, badge: true, sound: true);
    final token = await messaging.getToken();
    if (token != null && token.isNotEmpty) {
      try {
        await MarketplaceService.registerDeviceToken(token: token, role: role);
      } catch (_) {
        // Token registration is best-effort: the inbox still works without
        // push, and the next launch retries. Never block startup on it.
      }
    }
    messaging.onTokenRefresh.listen((t) {
      MarketplaceService.registerDeviceToken(token: t, role: role);
    });
    // App opened from a terminated state by tapping a notification.
    final initial = await messaging.getInitialMessage();
    if (initial != null) _handleMessage(initial.data);
    // App in background, opened by tapping a notification.
    FirebaseMessaging.onMessageOpenedApp.listen((m) => _handleMessage(m.data));
    // App in foreground: FCM shows nothing by itself on Android, so the
    // inbox stream (Notifications screen) is the visible surface. The
    // data payload is still routed when the user taps the inbox item.
    FirebaseMessaging.onMessage.listen((_) {});
  }

  static void _handleMessage(Map<String, dynamic> data) {
    final screen = (data['screen'] ?? 'campaign') as String;
    final refId = data['refId'] as String?;
    if (onTap != null) {
      onTap!(screen, refId);
    } else {
      // Shell not built yet (terminated-state launch): hold it for the
      // shell to consume once. Nothing is dropped silently.
      _pendingTap = (screen: screen, refId: refId);
    }
  }
}

/// Background message handler. Must be a top-level function. It does no
/// UI work: the notification document in Firestore is the inbox surface,
/// and tapping the system notification reopens the app through
/// getInitialMessage / onMessageOpenedApp above.
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  // Intentionally empty: delivery is via the system tray + Firestore
  // inbox. No silent background writes, no fake read receipts.
}
