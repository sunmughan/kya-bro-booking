// YouTube channel stats via YouTube Data API v3, using the creator's own
// OAuth access token from Sign in with Google (youtube.readonly scope).
// No API key, no server, no secret. Cost: 1 quota unit per channels.list
// call; default quota is 10,000 units/day per Google Cloud project, free,
// resetting at midnight Pacific Time (verified Dec 2026). subscriberCount
// is null when the channel hides it — never guessed.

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
}
