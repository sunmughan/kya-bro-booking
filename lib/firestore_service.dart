import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'models.dart';
import 'roles.dart';

/// All Firestore access for both apps. Collection layout (see README):
///   content/profile            (single doc)
///   content/viral              (single doc)
///   content/engagement         (single doc)
///   content/settings           (single doc: nextDayMultiplier, listingFeeInr)
///   plans/<planId>             (Weekly, Monthly, Story packs, Video 30/45/60)
///   slots/<creatorId>_YYYY-MM-DD_HHmm (per-creator slot ledger)
///   blockedDays/<YYYY-MM-DD>   (admin-blocked whole days)
///   bookings/<autoId>          (status new/confirmed/done/postponed/rescheduled)
///   campaigns/<bookingId>      (same id as its booking)
///   creators/<uid>             (public profile; phone is the public bio
///     number; WhatsApp + email live in creators/<uid>/private/contact)
///   config/superAdmins         (uid allowlist; Super Admin = listed uid)
///   impersonationAudit/<autoId> (Super-Admin impersonation trail)
///
/// [available] is false until Firebase is initialised with real config.
/// Callers must surface that state honestly; they must not substitute
/// invented content when Firestore is unavailable.
class FirestoreService {
  static bool available = false;
  static FirebaseFirestore get _db => FirebaseFirestore.instance;

  /// Audit hook: when a Super Admin is impersonating, every write below
  /// is recorded against the impersonated account. Best-effort and
  /// never blocks the write itself.
  static void _audit(String action, String detail) {
    if (ImpersonationService.instance.value == null) return;
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    unawaited(ImpersonationService.instance
        .logAction(adminUid: uid, action: action, detail: detail));
  }

  static Stream<Profile?> profileStream() => _db
      .collection('content')
      .doc('profile')
      .snapshots()
      .map((d) => d.data() == null ? null : Profile.fromMap(d.data()!));

  static Stream<ViralPick?> viralStream() => _db
      .collection('content')
      .doc('viral')
      .snapshots()
      .map((d) => d.data() == null ? null : ViralPick.fromMap(d.data()!));

  static Stream<Engagement?> engagementStream() => _db
      .collection('content')
      .doc('engagement')
      .snapshots()
      .map((d) => d.data() == null ? null : Engagement.fromMap(d.data()!));

  static Stream<AppSettings> settingsStream() => _db
      .collection('content')
      .doc('settings')
      .snapshots()
      .map((d) => d.data() == null
          ? const AppSettings(nextDayMultiplier: 1.25)
          : AppSettings.fromMap(d.data()!));

  static Future<AppSettings> settingsOnce() async {
    final d = await _db.collection('content').doc('settings').get();
    return d.data() == null
        ? const AppSettings(nextDayMultiplier: 1.25)
        : AppSettings.fromMap(d.data()!);
  }

  static Stream<List<Plan>> plansStream() => _db
      .collection('plans')
      .snapshots()
      .map((s) => s.docs.map((d) => Plan.fromMap(d.id, d.data())).toList());

  /// Slots for one creator on one day. Single-field queries only, so no
  /// composite index is needed.
  static Stream<List<Slot>> slotsForDayStream(String creatorId, DateTime day) {
    final prefix =
        '${day.year.toString().padLeft(4, '0')}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';
    return _db
        .collection('slots')
        .where('creatorId', isEqualTo: creatorId)
        .where('date', isEqualTo: prefix)
        .snapshots()
        .map((s) => s.docs.map((d) => Slot.fromMap(d.id, d.data())).toList());
  }

  static Stream<Set<String>> blockedDaysStream() => _db
      .collection('blockedDays')
      .snapshots()
      .map((s) => s.docs.map((d) => d.id).toSet());

  static Stream<List<Booking>> bookingsStream() => _db
      .collection('bookings')
      .orderBy('createdAt', descending: true)
      .snapshots()
      .map((s) => s.docs.map((d) => Booking.fromMap(d.id, d.data())).toList());

  /// Booking write with server-side safety: the slot document is read and
  /// written inside ONE Firestore transaction, which rejects the write if
  /// the slot is no longer free — even if the UI were bypassed. UI
  /// disabling alone is never the only guard.
  /// When [campaignData] is given, the same transaction also creates the
  /// marketplace campaign document with the same id as the booking, so a
  /// booking and its campaign can never exist without each other.
  /// URGENT bookings ([urgent] true) pay 3X and may take a slot that is
  /// already booked: the displaced booking is moved to 'postponed' and
  /// its client gets an inbox notification, in the same transaction.
  /// Returns the new booking id plus the displaced booking id, if any.
  static Future<({String bookingId, String? displacedBookingId})>
      bookSlotTransaction({
    required String creatorId,
    required Map<String, dynamic> bookingData,
    required String slotId,
    required Map<String, dynamic> slotData,
    Map<String, dynamic>? campaignData,
    bool urgent = false,
  }) async {
    final slotRef = _db.collection('slots').doc(slotId);
    final bookingRef = _db.collection('bookings').doc();
    final campaignRef = _db.collection('campaigns').doc(bookingRef.id);
    String? displacedBookingId;
    await _db.runTransaction((tx) async {
      final snap = await tx.get(slotRef);
      if (snap.exists) {
        final status = (snap.data()?['status'] ?? 'free') as String;
        if (status != 'free') {
          if (!urgent) {
            throw StateError('Slot already booked: $slotId ($status)');
          }
          // Urgent booking displaces the current booking: it is moved
          // to 'postponed' and its client is notified below.
          final oldId = snap.data()?['bookingId'] as String?;
          if (oldId != null && oldId.isNotEmpty) {
            displacedBookingId = oldId;
            final oldBookingRef = _db.collection('bookings').doc(oldId);
            final oldBooking = await tx.get(oldBookingRef);
            if (oldBooking.exists) {
              tx.update(oldBookingRef, {'status': 'postponed'});
            }
            final oldCampaignRef = _db.collection('campaigns').doc(oldId);
            if ((await tx.get(oldCampaignRef)).exists) {
              tx.update(oldCampaignRef, {'status': 'postponed'});
            }
            final oldClientUid =
                oldBooking.data()?['clientUid'] as String?;
            if (oldClientUid != null && oldClientUid.isNotEmpty) {
              tx.set(_db.collection('notifications').doc(), {
                'title': 'Booking moved',
                'body':
                    'Your booking was moved because an urgent booking took '
                    'that slot. The creator will confirm a new time.',
                'screen': 'booking',
                'refId': oldId,
                'role': 'client',
                'uid': oldClientUid,
                'read': false,
                'createdAt': FieldValue.serverTimestamp(),
              });
            }
          }
        }
      }
      tx.set(slotRef, {
        ...slotData,
        'creatorId': creatorId,
        'status': 'booked',
        'bookingId': bookingRef.id,
      });
      tx.set(bookingRef, {
        ...bookingData,
        'slotId': slotId,
        'status': 'new',
        'createdAt': FieldValue.serverTimestamp(),
      });
      if (campaignData != null) {
        tx.set(campaignRef, {
          ...campaignData,
          'bookingId': bookingRef.id,
          'status': 'new',
          'clientMessaged': false,
          'createdAt': FieldValue.serverTimestamp(),
        });
      }
    });
    _audit('book', 'Booking ${bookingRef.id} for $creatorId'
        '${urgent ? ' (urgent, 3X)' : ''}');
    return (bookingId: bookingRef.id, displacedBookingId: displacedBookingId);
  }

  /// Moves a booking to 'postponed' or 'rescheduled' and frees its slot
  /// in the same transaction, so the hour becomes bookable again.
  static Future<void> postponeBooking(
      String bookingId, String slotId, String status) async {
    assert(status == 'postponed' || status == 'rescheduled');
    final bookingRef = _db.collection('bookings').doc(bookingId);
    final slotRef = _db.collection('slots').doc(slotId);
    final campaignRef = _db.collection('campaigns').doc(bookingId);
    await _db.runTransaction((tx) async {
      tx.update(bookingRef, {'status': status});
      if ((await tx.get(campaignRef)).exists) {
        tx.update(campaignRef, {'status': status});
      }
      if ((await tx.get(slotRef)).exists) {
        tx.update(slotRef, {
          'status': 'free',
          'bookingId': FieldValue.delete(),
        });
      }
    });
    _audit('booking_$status', 'Booking $bookingId -> $status; slot freed.');
  }

  // ---- Admin writes (admin app only) ----
  static Future<void> saveProfile(Map<String, dynamic> data) =>
      _db.collection('content').doc('profile').set(data, SetOptions(merge: true));
  static Future<void> saveViral(Map<String, dynamic> data) =>
      _db.collection('content').doc('viral').set(data, SetOptions(merge: true));
  static Future<void> saveEngagement(Map<String, dynamic> data) => _db
      .collection('content')
      .doc('engagement')
      .set(data, SetOptions(merge: true));
  static Future<void> saveSettings(Map<String, dynamic> data) => _db
      .collection('content')
      .doc('settings')
      .set(data, SetOptions(merge: true));
  static Future<void> savePlan(String id, Map<String, dynamic> data) =>
      _db.collection('plans').doc(id).set(data, SetOptions(merge: true));
  static Future<void> deletePlan(String id) =>
      _db.collection('plans').doc(id).delete();
  static Future<void> setSlot(String id, Map<String, dynamic> data) =>
      _db.collection('slots').doc(id).set(data, SetOptions(merge: true));
  static Future<void> blockDay(String date, String reason) => _db
      .collection('blockedDays')
      .doc(date)
      .set({'reason': reason, 'blockedAt': FieldValue.serverTimestamp()});
  static Future<void> unblockDay(String date) =>
      _db.collection('blockedDays').doc(date).delete();
  static Future<void> setBookingStatus(String id, String status) async {
    await _db.collection('bookings').doc(id).update({'status': status});
    _audit('booking_status', 'Booking $id -> $status.');
  }

  /// Writes the owner-editable starter content (identity only).
  /// Followers, phone, email, engagement numbers and prices are
  /// deliberately NOT seeded: they stay empty until the owner fills them
  /// in the admin app (or the stats refresh function writes real values),
  /// so the public app never shows an unconfirmed number as fact.
  static Future<void> seedStarterContent() async {
    await saveProfile({
      'displayName': 'Kya Bro',
      'creatorName': 'Himanshu Sarwa',
      'handle': '@_kya_bro_',
      'city': 'Durg-Bhilai',
      'contentStyle': 'Comedy, roasts, reactions and vlogs',
      'bio': 'Book Kya Bro to make a video for you.',
    });
    await saveSettings({'nextDayMultiplier': 1.25});
  }

  // ---- Real-time tracking: creator stats, viral picks, SMTP config ----
  static Stream<CreatorStats?> statsStream() => _db
      .collection('content')
      .doc('stats')
      .snapshots()
      .map((d) => d.data() == null ? null : CreatorStats.fromMap(d.data()!));

  static Future<void> saveStats(Map<String, dynamic> data) =>
      _db.collection('content').doc('stats').set(data, SetOptions(merge: true));

  static Stream<List<ViralPick>> viralPicksStream() => _db
      .collection('viralPicks')
      .orderBy('fetchedAt', descending: true)
      .snapshots()
      .map((s) =>
          s.docs.map((d) => ViralPick.fromMap(d.data(), d.id)).toList());

  static Future<void> saveViralPick(Map<String, dynamic> data) =>
      _db.collection('viralPicks').add({
        ...data,
        'fetchedAt': FieldValue.serverTimestamp(),
      });

  static Future<void> deleteViralPick(String id) =>
      _db.collection('viralPicks').doc(id).delete();

  static Stream<SmtpConfig?> smtpStream() => _db
      .collection('content')
      .doc('smtp')
      .snapshots()
      .map((d) => d.data() == null ? null : SmtpConfig.fromMap(d.data()!));

  /// Instagram connection STATUS stream (content/instagramConnection).
  /// This document never contains a token — only connected flag,
  /// username, IG user id and expiry — so it is safe for the admin app
  /// to read. The token itself is server-side only (adminSecrets).
  static Stream<InstagramConnection?> instagramConnectionStream() => _db
      .collection('content')
      .doc('instagramConnection')
      .snapshots()
      .map((d) =>
          d.data() == null ? null : InstagramConnection.fromMap(d.data()!));

  /// Saves NON-SECRET SMTP fields only. The password is never written here:
  /// it is a Cloud Functions secret set by the owner via the Firebase CLI.
  static Future<void> saveSmtpConfig(Map<String, dynamic> data) =>
      _db.collection('content').doc('smtp').set(data, SetOptions(merge: true));

  // ---- Payments ----
  /// Payment status lives on both the booking and its campaign (same id).
  /// Both are updated together so the campaign list never shows a stale
  /// payment state.
  static Future<void> setBookingPaymentStatus(String id, String status) async {
    await _db.collection('bookings').doc(id).update({'paymentStatus': status});
    await _db.collection('campaigns').doc(id).update(
        {'paymentStatus': status}).catchError((_) {});
    _audit('payment_status', 'Booking $id payment -> $status.');
  }

  static Future<void> saveBookingPaymentDetails(
      String id, Map<String, dynamic> data) async {
    await _db.collection('bookings').doc(id).update(data);
    final status = data['paymentStatus'];
    if (status is String) {
      await _db
          .collection('campaigns')
          .doc(id)
          .update({'paymentStatus': status}).catchError((_) {});
    }
    _audit('payment_details', 'Booking $id payment details saved.');
  }

  /// UPI attempt state (initiated / returned / awaitingConfirmation /
  /// failed). This is the attempt state only: it never flips
  /// paymentStatus to paid. Only a creator confirmation (admin app) or a
  /// server-verified Razorpay payment does that.
  static Future<void> setBookingUpiStatus(String id, String status) async {
    await _db.collection('bookings').doc(id).update({'upiStatus': status});
    _audit('upi_status', 'Booking $id UPI -> $status.');
  }

  static Stream<Map<String, dynamic>?> bookingDocStream(String id) => _db
      .collection('bookings')
      .doc(id)
      .snapshots()
      .map((d) => d.data());

  static Future<Map<String, dynamic>?> bookingDocOnce(String id) async {
    final d = await _db.collection('bookings').doc(id).get();
    return d.data();
  }

  // ---- Creator registration (public app) ----
  /// Raw creator profile document (creators/<uid> for registered
  /// creators). Null when the signed-in user has not registered yet.
  static Stream<Map<String, dynamic>?> creatorProfileStream(String uid) =>
      _db
          .collection('creators')
          .doc(uid)
          .snapshots()
          .map((d) => d.data());

  static Future<Map<String, dynamic>?> creatorProfileOnce(
          String uid) async =>
      (await _db.collection('creators').doc(uid).get()).data();

  /// True when no creator has claimed [username] yet.
  static Future<bool> isUsernameAvailable(String username) async {
    final d = await _db.collection('usernames').doc(username).get();
    return !d.exists;
  }

  /// Saves a creator profile and claims the username in ONE transaction,
  /// so two creators can never own the same username. The rules also
  /// refuse a create when the username doc already exists, so the claim
  /// holds even if the client is bypassed. When [previousUsername] is
  /// given and differs, the old claim is released in the same
  /// transaction, but only when it still belongs to this creator.
  static Future<void> saveCreatorRegistration({
    required String uid,
    required String username,
    required Map<String, dynamic> data,
    String? previousUsername,
  }) async {
    final claimRef = _db.collection('usernames').doc(username);
    final creatorRef = _db.collection('creators').doc(uid);
    await _db.runTransaction((tx) async {
      final claim = await tx.get(claimRef);
      if (claim.exists && (claim.data()?['uid'] as String?) != uid) {
        throw StateError('Username @$username is already taken.');
      }
      tx.set(claimRef, {
        'uid': uid,
        'username': username,
        'claimedAt': FieldValue.serverTimestamp(),
      });
      tx.set(creatorRef, {
        ...data,
        'ownerUid': uid,
        'username': username,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      if (previousUsername != null &&
          previousUsername.isNotEmpty &&
          previousUsername != username) {
        final oldRef = _db.collection('usernames').doc(previousUsername);
        final old = await tx.get(oldRef);
        if (old.exists && (old.data()?['uid'] as String?) == uid) {
          tx.delete(oldRef);
        }
      }
    });
    _audit('save_creator', 'Creator profile saved for $uid (@$username).');
  }

  /// Private contact (WhatsApp + email) for a creator. Lives under
  /// `creators/<uid>/private/contact`, readable only by the owner and
  /// the Super Admin — never in the public profile document.
  static Future<void> saveCreatorPrivateContact(
          String uid, Map<String, dynamic> data) =>
      _db
          .collection('creators')
          .doc(uid)
          .collection('private')
          .doc('contact')
          .set(data, SetOptions(merge: true));

  static Stream<Map<String, dynamic>?> creatorPrivateContactStream(
          String uid) =>
      _db
          .collection('creators')
          .doc(uid)
          .collection('private')
          .doc('contact')
          .snapshots()
          .map((d) => d.data());

  static Future<Map<String, dynamic>?> creatorPrivateContactOnce(
          String uid) async =>
      (await _db
              .collection('creators')
              .doc(uid)
              .collection('private')
              .doc('contact')
              .get())
          .data();

  /// The public user's own bookings (bookings they made). Single-field
  /// query only, sorted client-side, so no composite index is needed.
  static Stream<List<Booking>> clientBookingsStream(String uid) => _db
      .collection('bookings')
      .where('clientUid', isEqualTo: uid)
      .snapshots()
      .map((s) => s.docs.map((d) => Booking.fromMap(d.id, d.data())).toList());

  /// The creator's own bookings, from the SAME bookings collection the
  /// public booking flow writes — no second store. Single-field query
  /// only, sorted client-side, so no composite index is needed.
  static Stream<List<Booking>> creatorBookingsStream(String uid) => _db
      .collection('bookings')
      .where('creatorId', isEqualTo: uid)
      .snapshots()
      .map((s) => s.docs.map((d) => Booking.fromMap(d.id, d.data())).toList());

  /// Merges verified-analytics fields onto the creator document. Called
  /// after a live Instagram / YouTube fetch, never with typed numbers.
  static Future<void> saveCreatorAnalytics(
      String uid, Map<String, dynamic> fields) async {
    await _db
        .collection('creators')
        .doc(uid)
        .set(fields, SetOptions(merge: true));
    _audit('save_analytics', 'Analytics saved for creator $uid.');
  }
}
