// YouTube channel stats via YouTube Data API v3, using the creator's own
// OAuth access token from Sign in with Google (youtube.readonly scope).
// No API key, no server, no secret. Cost: 1 quota unit per channels.list
// call; default quota is 10,000 units/day per Google Cloud project, free,
// resetting at midnight Pacific Time (verified Dec 2026). subscriberCount
// is null when the channel hides it — never guessed.
//
// Channel analytics via YouTube Analytics API v2 (reports.query), same
// token, needs the yt-analytics.readonly scope IN ADDITION to
// youtube.readonly. Cost: 1 quota unit per query, same free pool.
// Metrics: views, estimatedMinutesWatched (watch time), likes,
// comments, shares, subscribersGained/Lost, videosAddedToPlaylists,
// averageViewDuration — by day, so growth over time is real data.
// HONEST GAP: YouTube exposes NO saves metric; videosAddedToPlaylists
// (added to any playlist) is the closest thing and is labelled as such.
// Analytics data lags ~24-48h behind the Data API's live counts.

import 'dart:convert';

import 'package:http/http.dart' as http;

class YoutubeChannelStats {
  final String channelId;
  final String title;
  final int? subscribers;
  final int? totalViews;
  const YoutubeChannelStats({
    required this.channelId,
    required this.title,
    this.subscribers,
    this.totalViews,
  });

  factory YoutubeChannelStats.fromJson(Map<String, dynamic> json) {
    final stats = (json['statistics'] as Map?) ?? {};
    final snippet = (json['snippet'] as Map?) ?? {};
    int? count(String key) {
      final v = stats[key];
      if (v == null) return null;
      return int.tryParse('$v');
    }

    return YoutubeChannelStats(
      channelId: (json['id'] ?? '') as String,
      title: (snippet['title'] ?? '') as String,
      subscribers: count('subscriberCount'),
      totalViews: count('viewCount'),
    );
  }
}

class YoutubeService {
  static Future<YoutubeChannelStats> fetchMyChannel(
    String accessToken,
  ) async {
    final uri = Uri.https('www.googleapis.com', '/youtube/v3/channels', {
      'part': 'snippet,statistics',
      'mine': 'true',
    });
    final res = await http.get(
      uri,
      headers: {'Authorization': 'Bearer $accessToken'},
    );
    if (res.statusCode != 200) {
      throw StateError(
        'YouTube API returned ${res.statusCode}. ${res.body.length > 200 ? res.body.substring(0, 200) : res.body}',
      );
    }
    final body = jsonDecode(res.body) as Map<String, dynamic>;
    final items = (body['items'] as List?) ?? [];
    if (items.isEmpty) {
      throw StateError(
        'No YouTube channel found on this Google account.',
      );
    }
    return YoutubeChannelStats.fromJson(
      items.first as Map<String, dynamic>,
    );
  }

  /// Daily channel analytics for [start]..[end] inclusive
  /// (YYYY-MM-DD). One reports.query call, 1 quota unit. Throws when
  /// the token lacks the yt-analytics.readonly scope (older sign-ins
  /// granted only youtube.readonly) — the caller saves the channel
  /// stats anyway and says so.
  static Future<YoutubeAnalytics> fetchChannelAnalytics(
    String accessToken, {
    required DateTime start,
    required DateTime end,
  }) async {
    String fmt(DateTime d) =>
        '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    final uri = Uri.https(
      'youtubeanalytics.googleapis.com',
      '/v2/reports',
      {
        'ids': 'channel==MINE',
        'startDate': fmt(start),
        'endDate': fmt(end),
        'metrics':
            'views,estimatedMinutesWatched,likes,comments,shares,subscribersGained,subscribersLost,videosAddedToPlaylists,averageViewDuration',
        'dimensions': 'day',
        'sort': 'day',
      },
    );
    final res = await http.get(
      uri,
      headers: {'Authorization': 'Bearer $accessToken'},
    );
    if (res.statusCode != 200) {
      throw StateError(
        'YouTube Analytics returned ${res.statusCode}. ${res.body.length > 200 ? res.body.substring(0, 200) : res.body}',
      );
    }
    return YoutubeAnalytics.fromJson(
      jsonDecode(res.body) as Map<String, dynamic>,
    );
  }
}

/// One day of YouTube Analytics: every metric the reports.query call
/// asked for, in the column order Google returned.
class YoutubeAnalyticsDay {
  final String date;
  final int views;
  final int watchMinutes;
  final int likes;
  final int comments;
  final int shares;
  final int subscribersGained;
  final int subscribersLost;
  final int addedToPlaylists;
  final double averageViewSeconds;
  const YoutubeAnalyticsDay({
    required this.date,
    required this.views,
    required this.watchMinutes,
    required this.likes,
    required this.comments,
    required this.shares,
    required this.subscribersGained,
    required this.subscribersLost,
    required this.addedToPlaylists,
    required this.averageViewSeconds,
  });
}

/// Parsed reports.query response: rows grouped by day, plus totals.
/// fromJson reads column positions from columnHeaders, never assumes
/// an order; a missing column reads as zero.
class YoutubeAnalytics {
  final List<YoutubeAnalyticsDay> days;
  const YoutubeAnalytics(this.days);

  int get views => _sum((d) => d.views);
  int get watchMinutes => _sum((d) => d.watchMinutes);
  int get likes => _sum((d) => d.likes);
  int get comments => _sum((d) => d.comments);
  int get shares => _sum((d) => d.shares);
  int get subscribersGained => _sum((d) => d.subscribersGained);
  int get subscribersLost => _sum((d) => d.subscribersLost);
  int get addedToPlaylists => _sum((d) => d.addedToPlaylists);
  int get netSubscribers => subscribersGained - subscribersLost;

  /// Mean view duration across the range, weighted by views.
  double get averageViewSeconds {
    if (views == 0) return 0;
    var weighted = 0.0;
    for (final d in days) {
      weighted += d.averageViewSeconds * d.views;
    }
    return weighted / views;
  }

  int _sum(int Function(YoutubeAnalyticsDay) f) =>
      days.fold(0, (sum, d) => sum + f(d));

  factory YoutubeAnalytics.fromJson(Map<String, dynamic> json) {
    final headers = (json['columnHeaders'] as List? ?? [])
        .map((h) => (h as Map)['name'] as String? ?? '')
        .toList();
    int at(String name) => headers.indexOf(name);
    num cell(List row, String name) {
      final i = at(name);
      if (i < 0 || i >= row.length) return 0;
      return (row[i] as num?) ?? 0;
    }

    final days = <YoutubeAnalyticsDay>[];
    for (final r in (json['rows'] as List? ?? [])) {
      final row = r as List;
      final dateIndex = at('day');
      days.add(YoutubeAnalyticsDay(
        date: dateIndex >= 0 && dateIndex < row.length
            ? '${row[dateIndex]}'
            : '',
        views: cell(row, 'views').toInt(),
        watchMinutes: cell(row, 'estimatedMinutesWatched').toInt(),
        likes: cell(row, 'likes').toInt(),
        comments: cell(row, 'comments').toInt(),
        shares: cell(row, 'shares').toInt(),
        subscribersGained: cell(row, 'subscribersGained').toInt(),
        subscribersLost: cell(row, 'subscribersLost').toInt(),
        addedToPlaylists: cell(row, 'videosAddedToPlaylists').toInt(),
        averageViewSeconds: cell(row, 'averageViewDuration').toDouble(),
      ));
    }
    return YoutubeAnalytics(days);
  }

  /// Stored on the creator doc as plain maps (Firestore-safe).
  List<Map<String, dynamic>> get asDailyMaps => days
      .map((d) => <String, dynamic>{
            'date': d.date,
            'views': d.views,
            'watchMinutes': d.watchMinutes,
            'likes': d.likes,
            'comments': d.comments,
            'shares': d.shares,
            'subscribersGained': d.subscribersGained,
            'subscribersLost': d.subscribersLost,
            'addedToPlaylists': d.addedToPlaylists,
          })
      .toList();
}
