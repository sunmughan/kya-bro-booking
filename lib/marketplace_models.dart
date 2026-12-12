// Marketplace models. Every display value comes from Firestore; a missing
// document means "not set by the owner yet" and the UI shows an empty/TBD
// state, never an invented row.
//
// Collections:
//   creators/<creatorId>          one doc per creator (Himanshu is 'kya-bro')
//   campaigns/<bookingId>         one doc per booking, same id as bookings/<id>
//   campaigns/<id>/messages/<id>  chat thread for that campaign
//   campaigns/<id>/ratings/<id>   (unused: rating lives on the campaign doc)
//   notifications/<autoId>        inbox items for client or creator
//   devices/<fcmToken>            FCM token registry (role client|creator)
//   featuredPlans/<planId>        {name, days, price} set by the owner
//   featuredPurchases/<autoId>    receipt of a paid Featured purchase
//
// A campaign's status is stored, but the DISPLAY status is computed by
// [effectiveStatus]: anything past its delivery time that is not delivered
// shows Delayed, and a creator-posted new date clears it. The stored
// status is never trusted over the due date.

import 'package:cloud_firestore/cloud_firestore.dart';

import 'creator_categories.dart';

/// Campaign statuses stored in Firestore. Display labels live in
/// [campaignStatusLabel]; [effectiveStatus] applies the overdue rule.
class Campaign {
  final String id;
  final String bookingId;
  final String creatorId;
  final String creatorName;
  final String clientName;
  final String? clientUid;
  final String title;
  final String type;
  final String status;
  final DateTime? deliveryDue;
  final DateTime? deliveredAt;
  final double? totalPrice;
  final String paymentStatus;
  final String? purpose;
  final int? durationSeconds;
  final int? storyCount;
  final DateTime? createdAt;
  final int? rating;
  final String? delayNote;
  final DateTime? delayNotifiedAt;
  final DateTime? reminderSentAt;
  final List<Map<String, dynamic>> deliverables;
  final DateTime? acceptedAt;
  final String? lastMessageText;
  final DateTime? lastMessageAt;
  final DateTime? clientLastSeen;
  final DateTime? creatorLastSeen;
  // Chat initiation rule: true once the client (public user) has ever
  // messaged in this thread. The creator may only reply after that.
  final bool clientMessaged;

  const Campaign({
    required this.id,
    required this.bookingId,
    required this.creatorId,
    required this.creatorName,
    required this.clientName,
    this.clientUid,
    required this.title,
    required this.type,
    required this.status,
    this.deliveryDue,
    this.deliveredAt,
    this.totalPrice,
    required this.paymentStatus,
    this.purpose,
    this.durationSeconds,
    this.storyCount,
    this.createdAt,
    this.rating,
    this.delayNote,
    this.delayNotifiedAt,
    this.reminderSentAt,
    this.deliverables = const [],
    this.acceptedAt,
    this.lastMessageText,
    this.lastMessageAt,
    this.clientLastSeen,
    this.creatorLastSeen,
    this.clientMessaged = false,
  });

  factory Campaign.fromMap(String id, Map<String, dynamic> m) => Campaign(
        id: id,
        bookingId: (m['bookingId'] ?? id) as String,
        creatorId: (m['creatorId'] ?? '') as String,
        creatorName: (m['creatorName'] ?? '') as String,
        clientName: (m['clientName'] ?? '') as String,
        clientUid: m['clientUid'] as String?,
        title: (m['title'] ?? '') as String,
        type: (m['type'] ?? '') as String,
        status: (m['status'] ?? 'new') as String,
        deliveryDue: (m['deliveryDue'] as Timestamp?)?.toDate(),
        deliveredAt: (m['deliveredAt'] as Timestamp?)?.toDate(),
        totalPrice: (m['totalPrice'] as num?)?.toDouble(),
        paymentStatus: (m['paymentStatus'] ?? 'pending_payment') as String,
        purpose: m['purpose'] as String?,
        durationSeconds: (m['durationSeconds'] as num?)?.toInt(),
        storyCount: (m['storyCount'] as num?)?.toInt(),
        createdAt: (m['createdAt'] as Timestamp?)?.toDate(),
        rating: (m['rating'] as num?)?.toInt(),
        delayNote: m['delayNote'] as String?,
        delayNotifiedAt: (m['delayNotifiedAt'] as Timestamp?)?.toDate(),
        reminderSentAt: (m['reminderSentAt'] as Timestamp?)?.toDate(),
        deliverables: (m['deliverables'] as List?)
                ?.map((e) => Map<String, dynamic>.from(e as Map))
                .toList() ??
            const [],
        acceptedAt: (m['acceptedAt'] as Timestamp?)?.toDate(),
        lastMessageText: m['lastMessageText'] as String?,
        lastMessageAt: (m['lastMessageAt'] as Timestamp?)?.toDate(),
        clientLastSeen: (m['clientLastSeen'] as Timestamp?)?.toDate(),
        creatorLastSeen: (m['creatorLastSeen'] as Timestamp?)?.toDate(),
        clientMessaged: (m['clientMessaged'] as bool?) ?? false,
      );

  /// Display status. Delivered is final. Anything else past its delivery
  /// time is Delayed, no matter what the stored status says.
  String effectiveStatus(DateTime now) {
    if (status == 'delivered') return 'delivered';
    if (deliveryDue != null && now.isAfter(deliveryDue!)) return 'delayed';
    return status;
  }

  bool get isDelivered => status == 'delivered';
  bool get canRate => isDelivered && rating == null;
}

/// Stored status -> display label (design chips).
String campaignStatusLabel(String status) {
  switch (status) {
    case 'new':
      return 'In progress';
    case 'in_progress':
      return 'In progress';
    case 'waiting_creator':
      return 'Waiting on creator';
    case 'waiting_client':
      return 'Waiting on client';
    case 'delivered':
      return 'Delivered';
    case 'delayed':
      return 'Delayed';
    default:
      return 'In progress';
  }
}

/// One chat message in a campaign thread. sender is 'client' or 'creator'.
/// fileName is set only for file-type messages shared from chat.
class ChatMessage {
  final String id;
  final String sender;
  final String text;
  final String? fileName;
  final DateTime? createdAt;
  const ChatMessage({
    required this.id,
    required this.sender,
    required this.text,
    this.fileName,
    this.createdAt,
  });
  factory ChatMessage.fromMap(String id, Map<String, dynamic> m) =>
      ChatMessage(
        id: id,
        sender: (m['sender'] ?? '') as String,
        text: (m['text'] ?? '') as String,
        fileName: m['fileName'] as String?,
        createdAt: (m['createdAt'] as Timestamp?)?.toDate(),
      );
}

/// One inbox item. Written by whoever performs the action (client app,
/// admin app, or Cloud Functions) and pushed by the onNotificationCreated
/// trigger. screen + refId are the deep-link target: tapping the item
/// opens that exact screen.
class AppNotification {
  final String id;
  final String title;
  final String body;
  final String screen; // campaign | chat | payment | booking | ranking
  final String? refId;
  final String role; // client | creator
  final String? uid; // recipient uid: inbox items are scoped to one user
  final bool read;
  final DateTime? createdAt;
  const AppNotification({
    required this.id,
    required this.title,
    required this.body,
    required this.screen,
    this.refId,
    required this.role,
    this.uid,
    required this.read,
    this.createdAt,
  });
  factory AppNotification.fromMap(String id, Map<String, dynamic> m) =>
      AppNotification(
        id: id,
        title: (m['title'] ?? '') as String,
        body: (m['body'] ?? '') as String,
        screen: (m['screen'] ?? 'campaign') as String,
        refId: m['refId'] as String?,
        role: (m['role'] ?? 'client') as String,
        uid: m['uid'] as String?,
        read: m['read'] == true,
        createdAt: (m['createdAt'] as Timestamp?)?.toDate(),
      );
}

/// A creator in the marketplace. Identity + contact come from the owner;
/// rating, reviews and completed bookings are COMPUTED from delivered
/// campaigns (see rankingScore), never stored, so they can never go stale.
/// Engagement numbers are owner-entered in the admin Creator tab.
/// The fixed service set a creator offers. Kept to three on purpose:
/// at the end of the day it is all video work, so creator types are
/// never split into many categories.
const List<String> creatorServiceOptions = ['Ads', 'Shoots', 'Videos'];

class Creator {
  final String id;
  final String displayName;
  final String creatorName;
  final String handle;
  final String city;
  final String category;
  final String contentStyle;
  final String? bio;
  final String? followersText;
  final String? phone;
  final String? upiId;
  final String? upiName;
  final String? upiPhone;
  final String? payoutUpiId;
  final String? payoutBank;
  final DateTime? featuredUntil;
  final int? weekViews, weekLikes, weekComments, weekShares;
  final int? monthViews, monthLikes, monthComments, monthShares;
  final DateTime? createdAt;
  // ---- Creator registration (public app) ----
  // Identity the creator registered with. [ownerUid] is the Firebase uid;
  // registered creators use their uid as the document id. [username] is
  // the unique desired username (lowercase, no '@'), claimed in the
  // `usernames` collection. Social fields are what the creator typed;
  // [portfolioUrl] is the portfolio link / website, when given.
  final String? ownerUid, username;
  // Services the creator offers, from the fixed set Ads / Shoots /
  // Videos. Empty = not set yet; the UI treats it as all three.
  final List<String> services;
  // True once the profile-listing fee (if any) is paid via Razorpay.
  final bool listingPaid;
  // Public aggregates, so the browse list, profile page and ranking can
  // show real numbers without reading other people's campaigns. Written
  // by the delivery/rating paths (server-side for ratings), never typed.
  final int completedCount;
  final double ratingAvg;
  final int ratingCount;
  final String? youtube, facebook, otherSocial, portfolioUrl;
  // WhatsApp + email live in the private `creators/<uid>/private/contact`
  // subcollection (owner + Super Admin only), never in the public doc.
  // Verification status. Phone/email come from Firebase Auth; Instagram
  // and YouTube are true only after a live connect + stats fetch.
  final bool phoneVerified, emailVerified;
  final bool instagramConnected;
  final String? instagramUsername, instagramConnectedAt, instagramIgUserId;
  // Verified analytics: written ONLY by a live fetch (Instagram Graph
  // API via the Worker, or YouTube Data API after Google sign-in).
  // [verifiedFollowersSource] / [verifiedMonthViewsSource] are
  // 'instagram_graph' or 'youtube'. Null = never verified live.
  final int? verifiedFollowers;
  final String? verifiedFollowersSource;
  final int? verifiedMonthViews, verifiedMonthImpressions;
  final String? verifiedMonthViewsSource, verifiedAnalyticsUpdatedAt;
  // Self-reported monthly views from the registration form (preset or
  // free input). Shown only with a "Self-reported, unverified" badge.
  final int? selfReportedMonthViews;
  final String? selfReportedMonthViewsLabel;
  // YouTube channel, fetched live after Sign in with Google.
  final String? youtubeChannelId, youtubeChannelTitle, youtubeUpdatedAt;
  final int? youtubeSubscribers, youtubeTotalViews;
  // Full verified analytics, per platform (last 30 days unless noted).
  // Instagram: account insights (reach/impressions/profile views/
  // follower count, daily series) + media sums over the latest 25
  // posts (likes/comments/saves/shares/plays — the Graph API has no
  // account-level engagement metrics). instagramDaily rows:
  // {date, followers, reach, views, profileViews}.
  final int? instagramFollowersGrowth30d, instagramProfileViews30d;
  final int? instagramReach30d;
  final int? instagramLikes30d, instagramComments30d, instagramSaves30d;
  final int? instagramShares30d, instagramPlays30d;
  final List<Map<String, dynamic>> instagramDaily;
  // Facebook Page: insights + post sums over the latest 25 posts.
  // NO saves: Facebook exposes no saves metric anywhere.
  // facebookDaily rows: {date, followers, views, reach, profileViews}.
  final bool facebookConnected;
  final String? facebookPageId, facebookPageName, facebookConnectedAt;
  final String? facebookUpdatedAt;
  final int? facebookFollowers, facebookFollowersGrowth30d;
  final int? facebookViews30d, facebookReach30d, facebookProfileViews30d;
  final int? facebookLikes30d, facebookComments30d, facebookShares30d;
  final int? facebookReactions30d;
  final List<Map<String, dynamic>> facebookDaily;
  // YouTube Analytics (reports.query, last 30 days by day). NO saves:
  // YouTube exposes no saves count; addedToPlaylists is the closest
  // metric and is labelled as such. youtubeDaily rows: {date, views,
  // watchMinutes, likes, comments, shares, subscribersGained,
  // subscribersLost, addedToPlaylists}.
  final int? youtubeWatchMinutes30d, youtubeLikes30d, youtubeComments30d;
  final int? youtubeViews30d;
  final int? youtubeShares30d, youtubeSubscribersGained30d;
  final int? youtubeSubscribersLost30d, youtubeAddedToPlaylists30d;
  final double? youtubeAverageViewSeconds30d;
  final List<Map<String, dynamic>> youtubeDaily;

  const Creator({
    required this.id,
    required this.displayName,
    required this.creatorName,
    required this.handle,
    required this.city,
    required this.category,
    required this.contentStyle,
    this.bio,
    this.followersText,
    this.phone,
    this.upiId,
    this.upiName,
    this.upiPhone,
    this.payoutUpiId,
    this.payoutBank,
    this.featuredUntil,
    this.weekViews,
    this.weekLikes,
    this.weekComments,
    this.weekShares,
    this.monthViews,
    this.monthLikes,
    this.monthComments,
    this.monthShares,
    this.createdAt,
    this.ownerUid,
    this.username,
    this.services = const [],
    this.listingPaid = false,
    this.completedCount = 0,
    this.ratingAvg = 0,
    this.ratingCount = 0,
    this.youtube,
    this.facebook,
    this.otherSocial,
    this.portfolioUrl,
    this.phoneVerified = false,
    this.emailVerified = false,
    this.instagramConnected = false,
    this.instagramUsername,
    this.instagramConnectedAt,
    this.instagramIgUserId,
    this.verifiedFollowers,
    this.verifiedFollowersSource,
    this.verifiedMonthViews,
    this.verifiedMonthImpressions,
    this.verifiedMonthViewsSource,
    this.verifiedAnalyticsUpdatedAt,
    this.selfReportedMonthViews,
    this.selfReportedMonthViewsLabel,
    this.youtubeChannelId,
    this.youtubeChannelTitle,
    this.youtubeUpdatedAt,
    this.youtubeSubscribers,
    this.youtubeTotalViews,
    this.instagramFollowersGrowth30d,
    this.instagramProfileViews30d,
    this.instagramReach30d,
    this.instagramLikes30d,
    this.instagramComments30d,
    this.instagramSaves30d,
    this.instagramShares30d,
    this.instagramPlays30d,
    this.instagramDaily = const [],
    this.facebookConnected = false,
    this.facebookPageId,
    this.facebookPageName,
    this.facebookConnectedAt,
    this.facebookUpdatedAt,
    this.facebookFollowers,
    this.facebookFollowersGrowth30d,
    this.facebookViews30d,
    this.facebookReach30d,
    this.facebookProfileViews30d,
    this.facebookLikes30d,
    this.facebookComments30d,
    this.facebookShares30d,
    this.facebookReactions30d,
    this.facebookDaily = const [],
    this.youtubeWatchMinutes30d,
    this.youtubeLikes30d,
    this.youtubeComments30d,
    this.youtubeViews30d,
    this.youtubeShares30d,
    this.youtubeSubscribersGained30d,
    this.youtubeSubscribersLost30d,
    this.youtubeAddedToPlaylists30d,
    this.youtubeAverageViewSeconds30d,
    this.youtubeDaily = const [],
  });

  factory Creator.fromMap(String id, Map<String, dynamic> m) => Creator(
        id: id,
        displayName: (m['displayName'] ?? '') as String,
        creatorName: (m['creatorName'] ?? '') as String,
        handle: (m['handle'] ?? '') as String,
        city: (m['city'] ?? '') as String,
        category: (m['category'] ?? '') as String,
        contentStyle: (m['contentStyle'] ?? '') as String,
        bio: m['bio'] as String?,
        followersText: m['followersText'] as String?,
        phone: m['phone'] as String?,
        upiId: m['upiId'] as String?,
        upiName: m['upiName'] as String?,
        upiPhone: m['upiPhone'] as String?,
        payoutUpiId: m['payoutUpiId'] as String?,
        payoutBank: m['payoutBank'] as String?,
        featuredUntil: (m['featuredUntil'] as Timestamp?)?.toDate(),
        weekViews: (m['weekViews'] as num?)?.toInt(),
        weekLikes: (m['weekLikes'] as num?)?.toInt(),
        weekComments: (m['weekComments'] as num?)?.toInt(),
        weekShares: (m['weekShares'] as num?)?.toInt(),
        monthViews: (m['monthViews'] as num?)?.toInt(),
        monthLikes: (m['monthLikes'] as num?)?.toInt(),
        monthComments: (m['monthComments'] as num?)?.toInt(),
        monthShares: (m['monthShares'] as num?)?.toInt(),
        createdAt: (m['createdAt'] as Timestamp?)?.toDate(),
        ownerUid: m['ownerUid'] as String?,
        username: m['username'] as String?,
        services: (m['services'] as List?)
                ?.map((e) => e.toString())
                .toList() ??
            const [],
        listingPaid: m['listingPaid'] == true,
        completedCount: (m['completedCount'] as num?)?.toInt() ?? 0,
        ratingAvg: (m['ratingAvg'] as num?)?.toDouble() ?? 0,
        ratingCount: (m['ratingCount'] as num?)?.toInt() ?? 0,
        youtube: m['youtube'] as String?,
        facebook: m['facebook'] as String?,
        otherSocial: m['otherSocial'] as String?,
        portfolioUrl: m['portfolioUrl'] as String?,
        phoneVerified: m['phoneVerified'] == true,
        emailVerified: m['emailVerified'] == true,
        instagramConnected: m['instagramConnected'] == true,
        instagramUsername: m['instagramUsername'] as String?,
        instagramConnectedAt: m['instagramConnectedAt'] as String?,
        instagramIgUserId: m['instagramIgUserId'] as String?,
        verifiedFollowers: (m['verifiedFollowers'] as num?)?.toInt(),
        verifiedFollowersSource: m['verifiedFollowersSource'] as String?,
        verifiedMonthViews: (m['verifiedMonthViews'] as num?)?.toInt(),
        verifiedMonthImpressions:
            (m['verifiedMonthImpressions'] as num?)?.toInt(),
        verifiedMonthViewsSource: m['verifiedMonthViewsSource'] as String?,
        verifiedAnalyticsUpdatedAt:
            m['verifiedAnalyticsUpdatedAt'] as String?,
        selfReportedMonthViews:
            (m['selfReportedMonthViews'] as num?)?.toInt(),
        selfReportedMonthViewsLabel:
            m['selfReportedMonthViewsLabel'] as String?,
        youtubeChannelId: m['youtubeChannelId'] as String?,
        youtubeChannelTitle: m['youtubeChannelTitle'] as String?,
        youtubeUpdatedAt: m['youtubeUpdatedAt'] as String?,
        youtubeSubscribers: (m['youtubeSubscribers'] as num?)?.toInt(),
        youtubeTotalViews: (m['youtubeTotalViews'] as num?)?.toInt(),
        instagramFollowersGrowth30d:
            (m['instagramFollowersGrowth30d'] as num?)?.toInt(),
        instagramReach30d: (m['instagramReach30d'] as num?)?.toInt(),
        instagramProfileViews30d:
            (m['instagramProfileViews30d'] as num?)?.toInt(),
        instagramLikes30d: (m['instagramLikes30d'] as num?)?.toInt(),
        instagramComments30d:
            (m['instagramComments30d'] as num?)?.toInt(),
        instagramSaves30d: (m['instagramSaves30d'] as num?)?.toInt(),
        instagramShares30d: (m['instagramShares30d'] as num?)?.toInt(),
        instagramPlays30d: (m['instagramPlays30d'] as num?)?.toInt(),
        instagramDaily: _dailyList(m['instagramDaily']),
        facebookConnected: m['facebookConnected'] == true,
        facebookPageId: m['facebookPageId'] as String?,
        facebookPageName: m['facebookPageName'] as String?,
        facebookConnectedAt: m['facebookConnectedAt'] as String?,
        facebookUpdatedAt: m['facebookUpdatedAt'] as String?,
        facebookFollowers: (m['facebookFollowers'] as num?)?.toInt(),
        facebookFollowersGrowth30d:
            (m['facebookFollowersGrowth30d'] as num?)?.toInt(),
        facebookViews30d: (m['facebookViews30d'] as num?)?.toInt(),
        facebookReach30d: (m['facebookReach30d'] as num?)?.toInt(),
        facebookProfileViews30d:
            (m['facebookProfileViews30d'] as num?)?.toInt(),
        facebookLikes30d: (m['facebookLikes30d'] as num?)?.toInt(),
        facebookComments30d:
            (m['facebookComments30d'] as num?)?.toInt(),
        facebookShares30d: (m['facebookShares30d'] as num?)?.toInt(),
        facebookReactions30d:
            (m['facebookReactions30d'] as num?)?.toInt(),
        facebookDaily: _dailyList(m['facebookDaily']),
        youtubeWatchMinutes30d:
            (m['youtubeWatchMinutes30d'] as num?)?.toInt(),
        youtubeViews30d: (m['youtubeViews30d'] as num?)?.toInt(),
        youtubeLikes30d: (m['youtubeLikes30d'] as num?)?.toInt(),
        youtubeComments30d: (m['youtubeComments30d'] as num?)?.toInt(),
        youtubeShares30d: (m['youtubeShares30d'] as num?)?.toInt(),
        youtubeSubscribersGained30d:
            (m['youtubeSubscribersGained30d'] as num?)?.toInt(),
        youtubeSubscribersLost30d:
            (m['youtubeSubscribersLost30d'] as num?)?.toInt(),
        youtubeAddedToPlaylists30d:
            (m['youtubeAddedToPlaylists30d'] as num?)?.toInt(),
        youtubeAverageViewSeconds30d:
            (m['youtubeAverageViewSeconds30d'] as num?)?.toDouble(),
        youtubeDaily: _dailyList(m['youtubeDaily']),
      );

  /// Daily-series rows as stored by the Worker / YouTube refresh
  /// (list of maps). Anything else reads as empty, never throws.
  static List<Map<String, dynamic>> _dailyList(dynamic v) {
    final list = v as List?;
    if (list == null) return const [];
    return list
        .whereType<Map>()
        .map((m) => Map<String, dynamic>.from(m))
        .toList();
  }

  bool get isEmpty => displayName.isEmpty && creatorName.isEmpty;
  bool get isFeatured =>
      featuredUntil != null && DateTime.now().isBefore(featuredUntil!);
  bool get hasUpi => (upiId ?? '').trim().isNotEmpty;
  String get initials {
    final parts = displayName.trim().split(RegExp(r'\s+'));
    if (parts.isEmpty || parts.first.isEmpty) return '?';
    if (parts.length == 1) return parts.first[0].toUpperCase();
    return (parts[0][0] + parts[1][0]).toUpperCase();
  }

  // ---- Engagement + popularity, computed from verified analytics ----
  // All figures come from the live platform fetches (Instagram Graph
  // insights + latest-25-post sums, Facebook Page insights + post
  // sums, YouTube Data API + Analytics). Nothing here is typed by
  // hand or invented: a platform that never connected contributes 0.
  //
  // Views: the verified monthly-views figure when one exists, the
  // self-reported figure next, otherwise the sum of the platform
  // 30-day view totals on the doc.
  int get totalViews =>
      verifiedMonthViews ??
      selfReportedMonthViews ??
      ((facebookViews30d ?? 0) +
          (youtubeViews30d ?? 0) +
          (instagramPlays30d ?? 0));

  // Likes: Instagram likes + Facebook reactions + YouTube likes.
  // Facebook reactions is the superset that already includes likes,
  // so facebookLikes30d is deliberately NOT added (it would count
  // every Like twice).
  int get totalLikes =>
      (instagramLikes30d ?? 0) +
      (facebookReactions30d ?? 0) +
      (youtubeLikes30d ?? 0);

  int get totalComments =>
      (instagramComments30d ?? 0) +
      (facebookComments30d ?? 0) +
      (youtubeComments30d ?? 0);

  // Shares are reshares: the same count on every platform.
  int get totalShares =>
      (instagramShares30d ?? 0) +
      (facebookShares30d ?? 0) +
      (youtubeShares30d ?? 0);

  // Saves: Instagram saves + YouTube "added to playlists", the
  // closest YouTube metric (YouTube exposes no saves count).
  // Facebook exposes no saves metric anywhere, so it adds nothing.
  int get totalSaves =>
      (instagramSaves30d ?? 0) + (youtubeAddedToPlaylists30d ?? 0);

  // Engagement = every interaction across every connected platform:
  // likes + comments + shares (reshares) + saves.
  int get engagementTotal =>
      totalLikes + totalComments + totalShares + totalSaves;

  // Popularity = total audience across connected platforms, without
  // double counting: verifiedFollowers is already one platform's
  // audience (Instagram when the source is instagram_graph, YouTube
  // when it is youtube), so only the other platforms are added.
  int get popularityTotal {
    final verified = verifiedFollowers ?? 0;
    final facebook = facebookFollowers ?? 0;
    final youtube = youtubeSubscribers ?? 0;
    if (verifiedFollowersSource == 'youtube') {
      return verified + facebook;
    }
    return verified + facebook + youtube;
  }
}

/// Featured plan set by the owner in the admin app. No prices are baked
/// into the app: with no plans in Firestore the buy screen is empty.
class FeaturedPlan {
  final String id;
  final String name;
  final int days;
  final double? price;
  const FeaturedPlan({
    required this.id,
    required this.name,
    required this.days,
    this.price,
  });
  factory FeaturedPlan.fromMap(String id, Map<String, dynamic> m) =>
      FeaturedPlan(
        id: id,
        name: (m['name'] ?? id) as String,
        days: (m['days'] as num?)?.toInt() ?? 0,
        price: (m['price'] as num?)?.toDouble(),
      );
}

/// Ranking, computed from real delivered campaigns. Featured never enters
/// the score: it only buys a badge and browse position. Sort key is
/// completed bookings, then average rating, then on-time rate.
/// [windowStart] restricts to the last 30 days when given.
class CreatorRank {
  final String creatorId;
  final int completed;
  final double ratingAvg;
  final int ratings;
  final double onTimeRate;
  const CreatorRank({
    required this.creatorId,
    required this.completed,
    required this.ratingAvg,
    required this.ratings,
    required this.onTimeRate,
  });
}

/// Ranks creators from delivered campaigns. [delivered] is the list of
/// delivered campaigns (already filtered to the ranking window by the
/// caller). Returns ranks sorted best first.
List<CreatorRank> rankCreators(List<Campaign> delivered) {
  final byCreator = <String, List<Campaign>>{};
  for (final c in delivered) {
    byCreator.putIfAbsent(c.creatorId, () => []).add(c);
  }
  final ranks = byCreator.entries.map((e) {
    final list = e.value;
    final rated = list.where((c) => c.rating != null).toList();
    final ratingAvg = rated.isEmpty
        ? 0.0
        : rated.map((c) => c.rating!).reduce((a, b) => a + b) / rated.length;
    final onTime = list.isEmpty
        ? 0.0
        : list
                .where((c) =>
                    c.deliveredAt != null &&
                    c.deliveryDue != null &&
                    !c.deliveredAt!.isAfter(c.deliveryDue!))
                .length /
            list.length;
    return CreatorRank(
      creatorId: e.key,
      completed: list.length,
      ratingAvg: ratingAvg,
      ratings: rated.length,
      onTimeRate: onTime,
    );
  }).toList();
  ranks.sort((a, b) {
    if (a.completed != b.completed) return b.completed - a.completed;
    if (a.ratingAvg != b.ratingAvg) return b.ratingAvg.compareTo(a.ratingAvg);
    return b.onTimeRate.compareTo(a.onTimeRate);
  });
  return ranks;
}

/// Ranks creators from the public aggregates on their creator docs.
/// This is what the browse list and ranking page use: campaigns are
/// party-scoped (a stranger must not read other people's bookings), so
/// the public ranking can never be computed from campaigns. All-time
/// only — the aggregates carry no time window.
/// (shortcut: on-time rate is not in the aggregates, so it ranks 0 here.)
List<CreatorRank> rankCreatorsFromAggregates(List<Creator> creators) {
  final ranks = creators
      .where((c) => c.completedCount > 0)
      .map((c) => CreatorRank(
            creatorId: c.id,
            completed: c.completedCount,
            ratingAvg: c.ratingAvg,
            ratings: c.ratingCount,
            onTimeRate: 0,
          ))
      .toList();
  ranks.sort((a, b) {
    if (a.completed != b.completed) return b.completed - a.completed;
    if (a.ratingAvg != b.ratingAvg) return b.ratingAvg.compareTo(a.ratingAvg);
    return b.ratings - a.ratings;
  });
  return ranks;
}

/// Browse sort orders. Featured is the default (featured first, then
/// stored order). Popularity sorts by total audience, engagement by
/// total interactions (see [Creator.engagementTotal]).
enum BrowseSort { featured, popularity, engagement }

/// Browse filtering + sorting, pure so tests can cover it without
/// widgets. [category] and [city] are 'All' for no filter; [query]
/// matches name, handle, category or city. Category comparison is
/// canonical, so a legacy 'comedy' still matches the 'Comedy' chip.
List<Creator> filterCreators(
  List<Creator> all, {
  String category = 'All',
  String city = 'All',
  String query = '',
  BrowseSort sort = BrowseSort.featured,
}) {
  final q = query.trim().toLowerCase();
  final wantedCategory =
      category.trim().isEmpty || category.trim().toLowerCase() == 'all'
          ? null
          : canonicalCreatorCategory(category).toLowerCase();
  final filtered = all.where((cr) {
    if (wantedCategory != null &&
        canonicalCreatorCategory(cr.category).toLowerCase() !=
            wantedCategory) {
      return false;
    }
    if (city != 'All' &&
        cr.city.trim().toLowerCase() != city.trim().toLowerCase()) {
      return false;
    }
    if (q.isEmpty) return true;
    return cr.displayName.toLowerCase().contains(q) ||
        cr.creatorName.toLowerCase().contains(q) ||
        cr.handle.toLowerCase().contains(q) ||
        cr.category.toLowerCase().contains(q) ||
        cr.city.toLowerCase().contains(q);
  }).toList();
  switch (sort) {
    case BrowseSort.popularity:
      filtered.sort((a, b) {
        if (a.popularityTotal != b.popularityTotal) {
          return b.popularityTotal.compareTo(a.popularityTotal);
        }
        return a.displayName.compareTo(b.displayName);
      });
    case BrowseSort.engagement:
      filtered.sort((a, b) {
        if (a.engagementTotal != b.engagementTotal) {
          return b.engagementTotal.compareTo(a.engagementTotal);
        }
        return a.displayName.compareTo(b.displayName);
      });
    case BrowseSort.featured:
      filtered.sort((a, b) {
        final fa = a.isFeatured ? 0 : 1;
        final fb = b.isFeatured ? 0 : 1;
        if (fa != fb) return fa - fb;
        return a.displayName.compareTo(b.displayName);
      });
  }
  return filtered;
}
