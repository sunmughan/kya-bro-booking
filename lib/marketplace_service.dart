// Firestore access for the marketplace collections. Reads are scoped
// by the rules in firestore.rules (party + ownership), never public
// except for creator profiles, plans and content: a creator or client
// sees only their own campaigns, bookings and notifications; the
// Super Admin sees everything. Queries are single-field orderBy only,
// so no composite indexes are needed (firestore.indexes.json stays
// empty).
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
import 'functions_service.dart';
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

  /// The signed-in user's own campaigns, either side of them. One OR
  /// query (two equality legs, no composite index needed). The rules
  /// only ever return campaigns the caller is a party to, so the list
  /// can never leak another user's bookings. Sorted client-side.
  static Stream<List<Campaign>> campaignsForUserStream(String uid) => _db
      .collection('campaigns')
      .where(Filter.or(
        Filter('creatorId', isEqualTo: uid),
        Filter('clientUid', isEqualTo: uid),
      ))
      .snapshots()
      .map((s) => s.docs.map((d) => Campaign.fromMap(d.id, d.data())).toList()
        ..sort((a, b) => (b.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0))
            .compareTo(
                a.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0))));

  static Stream<Campaign?> campaignStream(String id) => _db
      .collection('campaigns')
      .doc(id)
      .snapshots()
      .map((d) => d.data() == null ? null : Campaign.fromMap(d.id, d.data()!));

  static Future<Campaign?> campaignOnce(String id) async {
    final d = await _db.collection('campaigns').doc(id).get();
    return d.data() == null ? null : Campaign.fromMap(d.id, d.data()!);
  }

  static Future<void> updateCampaign(
          String id, Map<String, dynamic> data) =>
      _db.collection('campaigns').doc(id).update(data);

  /// Marks a campaign delivered. Only the creator (admin app) calls this;
  /// the client sees it live. Sets deliveredAt, which is what the ranking
  /// on-time rate is computed from.
  /// Creator (or admin) marks a campaign delivered. Also bumps the
  /// creator's public completedCount — only on the first delivery, so a
  /// repeated tap never double-counts.
  static Future<void> markDelivered(String id) async {
    final ref = _db.collection('campaigns').doc(id);
    final d = await ref.get();
    final alreadyDelivered = d.data()?['status'] == 'delivered';
    await updateCampaign(id, {
      'status': 'delivered',
      'deliveredAt': FieldValue.serverTimestamp(),
    });
    if (!alreadyDelivered) {
      final creatorId = d.data()?['creatorId'] as String?;
      if (creatorId != null && creatorId.isNotEmpty) {
        await _db.collection('creators').doc(creatorId).set(
          {'completedCount': FieldValue.increment(1)},
          SetOptions(merge: true),
        );
      }
    }
  }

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

  /// Client rates a delivered campaign, once. Server-side (Worker): the
  /// Worker checks the caller is the campaign's client, the campaign is
  /// delivered and unrated, then writes the rating and updates the
  /// creator's public rating aggregate. The client never writes the
  /// creator doc directly, because the rules forbid it.
  static Future<void> rateCampaign(String id, int stars) {
    if (stars < 1 || stars > 5) {
      throw ArgumentError('Rating must be 1 to 5 stars.');
    }
    return FunctionsService.submitCampaignRating(
        campaignId: id, stars: stars);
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
    final batch = _db.batch();
    final msgRef = _db
        .collection('campaigns')
        .doc(campaignId)
        .collection('messages')
        .doc();
    batch.set(msgRef, {
      'sender': sender,
      'text': trimmed,
      'fileName': fileName,
      'createdAt': FieldValue.serverTimestamp(),
    });
    // The other side's unread state is derived from lastSeen below.
    // clientMessaged is the chat initiation flag: only the client can
    // ever set it, and only to true (see firestore.rules). It is set
    // in the same batch as the client's first message, so the creator
    // can reply immediately after without a second write.
    final campaignUpdate = <String, dynamic>{
      'lastMessageAt': FieldValue.serverTimestamp(),
      'lastMessageText': trimmed.isEmpty ? fileName : trimmed,
    };
    if (sender == 'client') campaignUpdate['clientMessaged'] = true;
    batch.update(
        _db.collection('campaigns').doc(campaignId), campaignUpdate);
    await batch.commit();
  }

  /// Chat initiation rule (pure, unit-tested): the client (public user)
  /// always starts a thread; the creator may only reply once the
  /// client has messaged.
  static bool creatorMaySend(Campaign campaign) => campaign.clientMessaged;

  /// The side the signed-in user chats as in this campaign. The creator
  /// chats as 'creator', the client as 'client'. Anyone else (Super
  /// Admin viewing) keeps the passed fallback side.
  static String senderForUser({
    required String uid,
    required Campaign campaign,
    required String fallback,
  }) {
    if (uid == campaign.creatorId) return 'creator';
    if (campaign.clientUid != null && uid == campaign.clientUid) {
      return 'client';
    }
    return fallback;
  }

  /// One-time healing for threads created before the initiation flag
  /// existed: if the thread already holds a message from the client,
  /// mark the campaign so the creator can reply. Called when the
  /// client opens a thread. Never called by the creator side.
  static Future<void> healClientMessagedFlag(String campaignId) async {
    final snap = await _db
        .collection('campaigns')
        .doc(campaignId)
        .collection('messages')
        .where('sender', isEqualTo: 'client')
        .limit(1)
        .get();
    if (snap.docs.isNotEmpty) {
      await _db.collection('campaigns').doc(campaignId).update({
        'clientMessaged': true,
      });
    }
  }

  /// Marks the thread seen by one side. Unread badges count messages from
  /// the other side created after this timestamp.
  static Future<void> markThreadSeen(String campaignId, String side) =>
      _db.collection('campaigns').doc(campaignId).update({
        side == 'client' ? 'clientLastSeen' : 'creatorLastSeen':
            FieldValue.serverTimestamp(),
      });

  // ---- Notifications ----
  /// Inbox for ONE user only. The query filters by recipient uid
  /// server-side (single-field query, sorted client-side, so no composite
  /// index is needed); the rules refuse any read outside the recipient
  /// (or Super Admin). Role is filtered client-side. Notifications are
  /// few per user at this scale.
  static Stream<List<AppNotification>> notificationsStream(
          String role, String uid) =>
      _db
          .collection('notifications')
          .where('uid', isEqualTo: uid)
          .snapshots()
          .map((s) => s.docs
              .map((d) => AppNotification.fromMap(d.id, d.data()))
              .where((n) => n.role == role)
              .toList()
            ..sort((a, b) => (b.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0))
                .compareTo(a.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0))));

  static Future<void> writeNotification({
    required String title,
    required String body,
    required String screen,
    String? refId,
    required String role,
    required String uid,
  }) =>
      _db.collection('notifications').add({
        'title': title,
        'body': body,
        'screen': screen,
        'refId': refId,
        'role': role,
        'uid': uid,
        'read': false,
        'createdAt': FieldValue.serverTimestamp(),
      });

  /// Booking status / payment change, told to both sides. No-ops for a
  /// side whose uid is unknown (old bookings predate clientUid).
  static Future<void> notifyBookingChange({
    required String bookingId,
    String? creatorUid,
    String? clientUid,
    required String title,
    required String body,
  }) async {
    if (creatorUid != null && creatorUid.isNotEmpty) {
      await writeNotification(
        title: title,
        body: body,
        screen: 'booking',
        refId: bookingId,
        role: 'creator',
        uid: creatorUid,
      );
    }
    if (clientUid != null && clientUid.isNotEmpty) {
      await writeNotification(
        title: title,
        body: body,
        screen: 'booking',
        refId: bookingId,
        role: 'client',
        uid: clientUid,
      );
    }
  }

  static Future<void> markNotificationRead(String id) =>
      _db.collection('notifications').doc(id).update({'read': true});

  static Future<void> markAllNotificationsRead(String role, String uid) async {
    final q = await _db
        .collection('notifications')
        .where('uid', isEqualTo: uid)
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
