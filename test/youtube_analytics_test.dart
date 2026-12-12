// Pure parsing test for YouTube Analytics reports.query responses:
// column positions come from columnHeaders, totals sum the daily rows,
// and a missing column reads as zero. No network, no token.

import 'package:flutter_test/flutter_test.dart';
import 'package:kya_bro_booking/youtube_service.dart';

void main() {
  group('YoutubeAnalytics.fromJson', () {
    test('parses two daily rows and totals them', () {
      final a = YoutubeAnalytics.fromJson({
        'columnHeaders': [
          {'name': 'day'},
          {'name': 'views'},
          {'name': 'estimatedMinutesWatched'},
          {'name': 'likes'},
          {'name': 'comments'},
          {'name': 'shares'},
          {'name': 'subscribersGained'},
          {'name': 'subscribersLost'},
          {'name': 'videosAddedToPlaylists'},
          {'name': 'averageViewDuration'},
        ],
        'rows': [
          ['2026-12-10', 1000, 5000, 100, 10, 5, 20, 2, 3, 300.0],
          ['2026-12-11', 2000, 9000, 200, 20, 7, 30, 5, 4, 270.0],
        ],
      });
      expect(a.days.length, 2);
      expect(a.days.first.date, '2026-12-10');
      expect(a.views, 3000);
      expect(a.watchMinutes, 14000);
      expect(a.likes, 300);
      expect(a.comments, 30);
      expect(a.shares, 12);
      expect(a.subscribersGained, 50);
      expect(a.subscribersLost, 7);
      expect(a.netSubscribers, 43);
      expect(a.addedToPlaylists, 7);
      // View-weighted mean: (300*1000 + 270*2000) / 3000 = 280.
      expect(a.averageViewSeconds, 280.0);
      expect(a.asDailyMaps.length, 2);
      expect(a.asDailyMaps.first['views'], 1000);
    });

    test('missing columns read as zero, empty rows give zero totals', () {
      final a = YoutubeAnalytics.fromJson({
        'columnHeaders': [
          {'name': 'day'},
          {'name': 'views'},
        ],
        'rows': [
          ['2026-12-10', 500],
        ],
      });
      expect(a.views, 500);
      expect(a.likes, 0);
      expect(a.watchMinutes, 0);
      final empty = YoutubeAnalytics.fromJson({'columnHeaders': [], 'rows': []});
      expect(empty.days, isEmpty);
      expect(empty.views, 0);
      expect(empty.averageViewSeconds, 0);
    });
  });
}
