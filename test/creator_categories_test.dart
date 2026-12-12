import 'package:flutter_test/flutter_test.dart';
import 'package:kya_bro_booking/creator_categories.dart';
import 'package:kya_bro_booking/marketplace_models.dart';

Creator _creator({
  required String id,
  required String name,
  String category = 'Comedy',
  String city = 'Durg',
  DateTime? featuredUntil,
  int? verifiedFollowers,
  String? verifiedFollowersSource,
  int? verifiedMonthViews,
  int? selfReportedMonthViews,
  int? facebookFollowers,
  int? youtubeSubscribers,
  int? instagramLikes30d,
  int? instagramComments30d,
  int? instagramSaves30d,
  int? instagramShares30d,
  int? instagramPlays30d,
  int? facebookViews30d,
  int? facebookComments30d,
  int? facebookShares30d,
  int? facebookReactions30d,
  int? youtubeViews30d,
  int? youtubeLikes30d,
  int? youtubeComments30d,
  int? youtubeShares30d,
  int? youtubeAddedToPlaylists30d,
}) =>
    Creator(
      id: id,
      displayName: name,
      creatorName: name,
      handle: '@$id',
      city: city,
      category: category,
      contentStyle: '',
      featuredUntil: featuredUntil,
      verifiedFollowers: verifiedFollowers,
      verifiedFollowersSource: verifiedFollowersSource,
      verifiedMonthViews: verifiedMonthViews,
      selfReportedMonthViews: selfReportedMonthViews,
      facebookFollowers: facebookFollowers,
      youtubeSubscribers: youtubeSubscribers,
      instagramLikes30d: instagramLikes30d,
      instagramComments30d: instagramComments30d,
      instagramSaves30d: instagramSaves30d,
      instagramShares30d: instagramShares30d,
      instagramPlays30d: instagramPlays30d,
      facebookViews30d: facebookViews30d,
      facebookComments30d: facebookComments30d,
      facebookShares30d: facebookShares30d,
      facebookReactions30d: facebookReactions30d,
      youtubeViews30d: youtubeViews30d,
      youtubeLikes30d: youtubeLikes30d,
      youtubeComments30d: youtubeComments30d,
      youtubeShares30d: youtubeShares30d,
      youtubeAddedToPlaylists30d: youtubeAddedToPlaylists30d,
    );

void main() {
  group('creatorCategories', () {
    test('covers every common real creator niche', () {
      for (final c in [
        'Fashion',
        'Beauty',
        'Fitness',
        'Food',
        'Travel',
        'Tech',
        'Gaming',
        'Lifestyle',
        'Music',
        'Dance',
        'Comedy',
        'Education',
        'Photography',
        'Vlogging',
      ]) {
        expect(creatorCategories, contains(c), reason: 'missing $c');
      }
    });

    test('is non-empty, unique, alphabetical, no blank entries', () {
      expect(creatorCategories.length, greaterThan(30));
      expect(creatorCategories.toSet().length, creatorCategories.length);
      expect(creatorCategories.every((c) => c.trim().isNotEmpty), isTrue);
      final sorted = List.of(creatorCategories)
        ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
      expect(creatorCategories, sorted);
    });
  });

  group('canonicalCreatorCategory', () {
    test('matches ignoring case and trims', () {
      expect(canonicalCreatorCategory('comedy'), 'Comedy');
      expect(canonicalCreatorCategory('  FOOD '), 'Food');
    });

    test('keeps a legacy free-text value untouched', () {
      expect(canonicalCreatorCategory('Old Style'), 'Old Style');
      expect(canonicalCreatorCategory(''), '');
    });

    test('picker options keep a legacy value so editing never drops it',
        () {
      expect(creatorCategoryOptions(null), creatorCategories);
      expect(creatorCategoryOptions('Comedy'), creatorCategories);
      expect(creatorCategoryOptions('Old Style').first, 'Old Style');
    });
  });

  group('Creator engagement totals', () {
    final cr = _creator(
      id: 'a',
      name: 'Asha',
      verifiedFollowers: 1000,
      verifiedFollowersSource: 'instagram_graph',
      verifiedMonthViews: 50000,
      facebookFollowers: 500,
      youtubeSubscribers: 2000,
      instagramLikes30d: 100,
      instagramComments30d: 10,
      instagramSaves30d: 5,
      instagramShares30d: 2,
      facebookComments30d: 3,
      facebookShares30d: 1,
      facebookReactions30d: 50,
      youtubeLikes30d: 200,
      youtubeComments30d: 20,
      youtubeShares30d: 4,
      youtubeAddedToPlaylists30d: 6,
    );

    test('likes use Facebook reactions (the superset), not likes + reactions',
        () {
      // 100 (IG) + 50 (FB reactions, likes already inside) + 200 (YT).
      expect(cr.totalLikes, 350);
    });

    test('comments, shares and saves sum across platforms', () {
      expect(cr.totalComments, 33);
      expect(cr.totalShares, 7);
      // 5 IG saves + 6 YT added-to-playlists (YouTube has no saves).
      expect(cr.totalSaves, 11);
    });

    test('engagement is likes + comments + shares + saves', () {
      expect(cr.engagementTotal, 350 + 33 + 7 + 11);
    });

    test('popularity adds every platform audience once', () {
      // IG verified 1000 + FB 500 + YT 2000.
      expect(cr.popularityTotal, 3500);
    });

    test('popularity never double counts a YouTube verified audience', () {
      final yt = _creator(
        id: 'b',
        name: 'Bala',
        verifiedFollowers: 2000,
        verifiedFollowersSource: 'youtube',
        facebookFollowers: 500,
        youtubeSubscribers: 3000,
      );
      expect(yt.popularityTotal, 2500);
    });

    test('views prefer verified, then self-reported, then platform sums',
        () {
      expect(cr.totalViews, 50000);
      final selfReported = _creator(
          id: 'c', name: 'Chia', selfReportedMonthViews: 12000);
      expect(selfReported.totalViews, 12000);
      final summed = _creator(
        id: 'd',
        name: 'Dev',
        facebookViews30d: 100,
        youtubeViews30d: 200,
        instagramPlays30d: 50,
      );
      expect(summed.totalViews, 350);
      expect(_creator(id: 'e', name: 'Esha').totalViews, 0);
      expect(_creator(id: 'e', name: 'Esha').engagementTotal, 0);
    });
  });

  group('filterCreators', () {
    final seeded = [
      _creator(
        id: 'a',
        name: 'Asha',
        category: 'Comedy',
        city: 'Durg',
        featuredUntil: DateTime.now().add(const Duration(days: 1)),
        verifiedFollowers: 100,
        instagramLikes30d: 10,
      ),
      _creator(
        id: 'b',
        name: 'Bala',
        category: 'Food',
        city: 'Bhilai',
        verifiedFollowers: 9000,
        instagramLikes30d: 8000,
      ),
      _creator(
        id: 'c',
        name: 'Chia',
        category: 'Comedy',
        city: 'Raipur',
        verifiedFollowers: 500,
        instagramLikes30d: 5000,
      ),
    ];

    test('category filter keeps only that category', () {
      final out = filterCreators(seeded, category: 'Comedy');
      expect(out.map((c) => c.id), ['a', 'c']);
      expect(filterCreators(seeded, category: 'Food').map((c) => c.id),
          ['b']);
    });

    test('a legacy lowercase category still matches the chip', () {
      final legacy = [
        _creator(id: 'z', name: 'Zed', category: 'comedy', city: 'Durg')
      ];
      expect(filterCreators(legacy, category: 'Comedy').length, 1);
    });

    test('city filter and search query', () {
      expect(filterCreators(seeded, city: 'Bhilai').map((c) => c.id), ['b']);
      expect(filterCreators(seeded, query: 'raipur').map((c) => c.id), ['c']);
      expect(filterCreators(seeded, query: 'asha').map((c) => c.id), ['a']);
    });

    test('popularity sort is audience descending', () {
      final out =
          filterCreators(seeded, sort: BrowseSort.popularity);
      expect(out.map((c) => c.id), ['b', 'c', 'a']);
    });

    test('engagement sort is interactions descending', () {
      final out =
          filterCreators(seeded, sort: BrowseSort.engagement);
      expect(out.map((c) => c.id), ['b', 'c', 'a']);
    });

    test('default sort puts featured first', () {
      final out = filterCreators(seeded);
      expect(out.first.id, 'a');
    });

    test('filters combine and an empty list stays empty', () {
      final out = filterCreators(seeded,
          category: 'Comedy', city: 'Raipur', sort: BrowseSort.popularity);
      expect(out.map((c) => c.id), ['c']);
      expect(filterCreators([]), isEmpty);
    });
  });
}
