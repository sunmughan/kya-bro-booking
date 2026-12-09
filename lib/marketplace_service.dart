// Firestore access for the marketplace collections. Same rules as the
// existing FirestoreService: public reads, writes from the app that owns
// the action. Queries are single-field orderBy only, so no composite
// indexes are needed (firestore.indexes.json stays empty).
//
//   creators/<creatorId>          one doc per creator
//   campaigns/<bookingId>         one doc per booking (same id as bookings)
//   campaigns/<id>/messages/<id>  chat thread for that campaign
//   notifications/<autoId>        inbox items, role client|creator
//   devices/<fcmToken>            FCM token registry
//   featuredPlans/<planId>        {name, days, price} set by the owner
//   featuredPurchases/<autoId>    receipt of a paid Featured purchase

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'marketplace_models.dart';

class MarketplaceService {
  static FirebaseFirestore get _db => FirebaseFirestore.instance;

  // ---- Creators ----
  static Stream<List<Creator>> creatorsStream() => _db
      .collection('creators')
      .snapshots()
      .map((s) => s.docs.map((d) => Creator.fromMap(d.id, d.data())).toList());

  static Stream<Creator?> creatorStream(String id) => _db
      .collection('creators')
      .doc(id)
      .snapshots()
      .map((d) => d.data() == null ? null : Creator.fromMap(d.id, d.data()!));

  static Future<Creator?> creatorOnce(String id) async {
    final d = await _db.collection('creators').doc(id).get();
    return d.data() == null ? null : Creator.fromMap(d.id, d.data()!);
  }

  /// Writes the creator doc. Identity fields only here; engagement and
  /// UPI are saved by the admin Creator tab with the same call.
  static Future<void> saveCreator(String id, Map<String, dynamic> data) =>
      _db.collection('creators').doc(id).set(data, SetOptions(merge: true));

  /// Seeds Himanshu as the first real creator. Identity only — followers,
  /// engagement, prices and UPI stay empty until the owner fills them, so
  /// the browse list never shows an unconfirmed number as fact.
  static Future<void> seedKyaBroCreator() => saveCreator('kya-bro', {
        'displayName': 'Kya Bro',
        'creatorName': 'Himanshu Sarwa',
        'handle': '@_kya_bro_',
        'city': 'Durg-Bhilai',
        'category': 'Comedy',
        'contentStyle': 'Comedy, roasts, reactions and vlogs',
        'bio': 'Book Kya Bro to make a video for you.',
        'createdAt': FieldValue.serverTimestamp(),
      });

  // ---- Campaigns ----
  static Stream<List<Campaign>> campaignsStream() => _db
      .collection('campaigns')
      .orderBy('createdAt', descending: true)
      .snapshots()
      .map((s) => s.docs.map((d) => Campaign.fromMap(d.id, d.data())).toList());

  static Stream<Campaign?> campaignStream(String id) => _db
      .collection('campaigns')
      .doc(id)
      .snapshots()
      .map((d) => d.data() == null ? null : Campaign.fromMap(d.id, d.data()!));

  static Future<void> updateCampaign(
          String id, Map<String, dynamic> data) =>
      _db.collection('campaigns').doc(id).update(data);

  /// Marks a campaign delivered. Only the creator (admin app) calls this;
  /// the client sees it live. Sets deliveredAt, which is what the ranking
  /// on-time rate is computed from.
  static Future<void> markDelivered(String id) => updateCampaign(id, {
        'status': 'delivered',
        'deliveredAt': FieldValue.serverTimestamp(),
      });

  /// Creator posts a new delivery date after a delay. Clears the delay
  /// note so the campaign stops showing Delayed once the date moves.
  static Future<void> postNewDeliveryDate(
          String id, DateTime newDue, String note) =>
      updateCampaign(id, {
        'deliveryDue': Timestamp.fromDate(newDue),
        'status': 'in_progress',
        'delayNote': note,
        'delayNotifiedAt': null,
      });

  /// Client rates a delivered campaign, once. Only a delivered campaign
  /// with no rating yet can be rated; the UI enforces the same rule.
  static Future<void> rateCampaign(String id, int stars) {
    if (stars < 1 || stars > 5) {
      throw ArgumentError('Rating must be 1 to 5 stars.');
    }
    return _db.collection('campaigns').doc(id).update({'rating': stars});
  }

  /// Toggles one deliverable checklist item. Index-based so the admin app
  /// and the client always see the same list.
  static Future<void> setDeliverableDone(
      String campaignId, int index, bool done) async {
    final ref = _db.collection('campaigns').doc(campaignId);
    final d = await ref.get();
    final items = (d.data()?['deliverables'] as List?)
            ?.map((e) => Map<String, dynamic>.from(e as Map))
            .toList() ??
        [];
    if (index < 0 || index >= items.length) return;
    items[index]['done'] = done;
    await ref.update({'deliverables': items});
  }

  // ---- Chat ----
  static Stream<List<ChatMessage>> messagesStream(String campaignId) => _db
      .collection('campaigns')
      .doc(campaignId)
      .collection('messages')
      .orderBy('createdAt')
      .snapshots()
      .map((s) =>
          s.docs.map((d) => ChatMessage.fromMap(d.id, d.data())).toList());

  static Future<void> sendMessage({
    required String campaignId,
    required String sender,
    required String text,
    String? fileName,
  }) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty && (fileName == null || fileName.isEmpty)) return;
    await _db
        .collection('campaigns')
        .doc(campaignId)
        .collection('messages')
        .add({
      'sender': sender,
      'text': trimmed,
      'fileName': fileName,
      'createdAt': FieldValue.serverTimestamp(),
    });
    // The other side's unread state is derived from lastSeen below.
    await _db.collection('campaigns').doc(campaignId).update({
      'lastMessageAt': FieldValue.serverTimestamp(),
      'lastMessageText': trimmed.isEmpty ? fileName : trimmed,
    });
  }

  /// Marks the thread seen by one side. Unread badges count messages from
  /// the other side created after this timestamp.
  static Future<void> markThreadSeen(String campaignId, String side) =>
      _db.collection('campaigns').doc(campaignId).update({
        side == 'client' ? 'clientLastSeen' : 'creatorLastSeen':
            FieldValue.serverTimestamp(),
      });

  // ---- Notifications ----
  /// Single-field query only (no composite index needed): role is
  /// filtered client-side. Notifications are few per user at this scale.
  static Stream<List<AppNotification>> notificationsStream(String role) =>
      _db
          .collection('notifications')
          .orderBy('createdAt', descending: true)
          .snapshots()
          .map((s) => s.docs
              .map((d) => AppNotification.fromMap(d.id, d.data()))
              .where((n) => n.role == role)
              .toList());

  static Future<void> writeNotification({
    required String title,
    required String body,
    required String screen,
    String? refId,
    required String role,
  }) =>
      _db.collection('notifications').add({
        'title': title,
        'body': body,
        'screen': screen,
        'refId': refId,
        'role': role,
        'read': false,
        'createdAt': FieldValue.serverTimestamp(),
      });

  static Future<void> markNotificationRead(String id) =>
      _db.collection('notifications').doc(id).update({'read': true});

  static Future<void> markAllNotificationsRead(String role) async {
    final q = await _db
        .collection('notifications')
        .where('read', isEqualTo: false)
        .get();
    final batch = _db.batch();
    for (final d in q.docs) {
      if ((d.data()['role'] ?? '') == role) {
        batch.update(d.reference, {'read': true});
      }
    }
    await batch.commit();
  }

  // ---- Featured ----
  static Stream<List<FeaturedPlan>> featuredPlansStream() => _db
      .collection('featuredPlans')
      .snapshots()
      .map((s) =>
          s.docs.map((d) => FeaturedPlan.fromMap(d.id, d.data())).toList());

  static Future<void> saveFeaturedPlan(
          String id, Map<String, dynamic> data) =>
      _db.collection('featuredPlans').doc(id).set(data, SetOptions(merge: true));

  static Future<void> deleteFeaturedPlan(String id) =>
      _db.collection('featuredPlans').doc(id).delete();

  static Future<void> recordFeaturedPurchase(Map<String, dynamic> data) =>
      _db.collection('featuredPurchases').add({
        ...data,
        'createdAt': FieldValue.serverTimestamp(),
      });

  // ---- Follow (per device, keyed by the FCM token we already register) ----
  static Stream<bool> followStream(String creatorId) async* {
    final key = await FirebaseMessaging.instance.getToken();
    if (key == null || key.isEmpty) {
      yield false;
      return;
    }
    yield* _db
        .collection('devices')
        .doc(key)
        .collection('follows')
        .doc(creatorId)
        .snapshots()
        .map((d) => d.exists);
  }

  static Future<void> toggleFollow(String creatorId, bool follow) async {
    final key = await FirebaseMessaging.instance.getToken();
    if (key == null || key.isEmpty) {
      throw StateError(
          'Follow needs notifications set up on this device first.');
    }
    final ref = _db
        .collection('devices')
        .doc(key)
        .collection('follows')
        .doc(creatorId);
    if (follow) {
      await ref.set({'createdAt': FieldValue.serverTimestamp()});
    } else {
      await ref.delete();
    }
  }

  // ---- FCM device registry ----
  /// Registers this device's FCM token so Cloud Functions can push to it.
  /// The token is a device address, not a secret; the doc id IS the token.
  static Future<void> registerDeviceToken({
    required String token,
    required String role,
  }) =>
      _db.collection('devices').doc(token).set({
        'token': token,
        'role': role,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
}
