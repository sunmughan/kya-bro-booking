// Marketplace screens for the public app: Browse, Creator profile,
// Ranking, Notifications, More. All data comes from Firestore via
// MarketplaceService; empty collections render honest empty states, never
// invented creators, prices or stats.
//
// Navigation contract: [onOpen] routes a notification tap to its screen
// (implemented by HomeShell in main.dart). Every button here performs its
// real action: the header search icon opens the search screen (query +
// Category/City/Sort filters live inside search, never on Browse),
// Follow persists per device, Book opens the real booking flow for that
// creator, Approach opens the creator profile, Mark all read updates
// Firestore.

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'creator_categories.dart';
import 'creator_logic.dart';
import 'creator_registration.dart';
import 'firestore_service.dart';
import 'models.dart';
import 'marketplace_models.dart';
import 'marketplace_service.dart';
import 'marketplace_theme.dart';
import 'animations.dart';
import 'notification_service.dart';

typedef OpenScreen = void Function(String screen, String? refId);

/// Set by main.dart at startup. Opens the booking flow for a creator.
/// Kept as a callback (not an import of main.dart) so this file has no
/// import cycle with the app entry point.
class MarketplaceNavigation {
  static void Function(BuildContext context, String creatorId,
      String creatorName, {String? service})? openBooking;
  static void Function(BuildContext context)? openBrowse;
}

// ---------------- Browse ----------------

class BrowsePage extends StatefulWidget {
  final OpenScreen onOpen;
  const BrowsePage({super.key, required this.onOpen});
  @override
  State<BrowsePage> createState() => _BrowsePageState();
}

/// Home header row: "Browse creators" + search icon + notification bell.
/// This is the Home screen header now that the tab AppBar is gone on this
/// tab, so the top of Home shows only this row. Search lives behind the
/// search icon: tapping it opens the search screen, which holds the query
/// field and the Category/City/Sort filters.
class BrowseHeader extends StatelessWidget {
  final OpenScreen onOpen;
  final VoidCallback onSearch;
  const BrowseHeader({super.key, required this.onOpen, required this.onSearch});
  @override
  Widget build(BuildContext context) {
    return Row(children: [
      const Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Browse creators',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
            Text('Durg, Bhilai and nearby',
                style: TextStyle(color: MarketplaceTheme.muted)),
          ],
        ),
      ),
      IconButton(
        icon: const Icon(Icons.search),
        onPressed: onSearch,
        tooltip: 'Search',
      ),
      IconButton(
        icon: const Icon(Icons.notifications_outlined),
        onPressed: () => onOpen('notifications', null),
        tooltip: 'Notifications',
      ),
    ]);
  }
}

class _BrowsePageState extends State<BrowsePage> {
  // Filter state lives here but is edited only inside the search
  // screen (opened from the header search icon); Browse itself shows
  // no search field, no pills and no filter dropdowns.
  String _query = '';
  String _category = 'All';
  String _city = 'All';
  BrowseSort _sort = BrowseSort.featured;

  void _openSearch(List<Creator> all) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => BrowseSearchPage(
          creators: all,
          query: _query,
          category: _category,
          city: _city,
          sort: _sort,
          onOpen: widget.onOpen,
          onFiltersChanged: (q, cat, city, sort) => setState(() {
            _query = q;
            _category = cat;
            _city = city;
            _sort = sort;
          }),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<Creator>>(
      stream: MarketplaceService.creatorsStream(),
      builder: (c, snap) {
        final all = snap.data ?? [];
        if (snap.connectionState == ConnectionState.waiting && !snap.hasData) {
          return ListView(
            padding: const EdgeInsets.all(16),
            children: const [
              ShimmerBox(height: 56),
              ShimmerBox(height: 48),
              ShimmerBox(height: 96),
              ShimmerBox(height: 96),
              ShimmerBox(height: 96),
            ],
          );
        }
        // Category + city + search + sort, all in one pure function
        // (see filterCreators in marketplace_models.dart).
        final filtered = filterCreators(
          all,
          category: _category,
          city: _city,
          query: _query,
          sort: _sort,
        );
        return ListView(padding: const EdgeInsets.all(16), children: [
          BrowseHeader(
              onOpen: widget.onOpen, onSearch: () => _openSearch(all)),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            icon: const Icon(Icons.person_add_outlined),
            label: const Text('Join as a creator — register or sign in'),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => CreatorAccountPage(onOpen: widget.onOpen),
              ),
            ),
          ),
          const SizedBox(height: 12),
          if (all.isEmpty)
            const EmptyState(
              title: 'No creators yet',
              body:
                  'No creator has joined the marketplace yet. The owner adds the first creator in the admin app. Nothing here is invented.',
            )
          else if (filtered.isEmpty)
            const EmptyState(
              title: 'Nothing matches',
              body: 'Try a different search, category, city or sort.',
            )
          else
            ..._creatorCards(context, filtered, widget.onOpen),
          const SizedBox(height: 8),
          const Text('Top ranked creators',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          const Text('Ranked by bookings and ratings',
              style: TextStyle(color: MarketplaceTheme.muted)),
          const SizedBox(height: 8),
          Builder(
            builder: (c) {
              // Ranks come from the public aggregates on the creator
              // docs — campaigns are party-scoped and must never be
              // read to rank strangers.
              final ranks =
                  rankCreatorsFromAggregates(all).take(5).toList();
              if (ranks.isEmpty) {
                return const Card(
                  child: ListTile(
                    title: Text('No rankings yet'),
                    subtitle: Text(
                        'Ranks appear once creators finish paid bookings.'),
                  ),
                );
              }
              return FadeSlideIn(
                child: Column(
                children: ranks.asMap().entries.map((e) {
                  final rank = e.key + 1;
                  final r = e.value;
                  final cr = all.firstWhere(
                    (x) => x.id == r.creatorId,
                    orElse: () => Creator(
                      id: r.creatorId,
                      displayName: r.creatorId,
                      creatorName: '',
                      handle: '',
                      city: '',
                      category: '',
                      contentStyle: '',
                    ),
                  );
                  return Card(
                    child: ListTile(
                      leading: Text('$rank',
                          style: const TextStyle(
                              fontSize: 18, fontWeight: FontWeight.bold)),
                      title: Text(cr.displayName),
                      subtitle: Text(
                          '${cr.category} · ${cr.city} · ★${r.ratingAvg.toStringAsFixed(1)} · ${r.completed} bookings'),
                      trailing: TextButton(
                        onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => CreatorProfilePage(
                              creatorId: cr.id,
                              onOpen: widget.onOpen,
                            ),
                          ),
                        ),
                        child: const Text('View'),
                      ),
                    ),
                  );
                }).toList(),
                ),
              );
            },
          ),
        ]);
      },
    );
  }
}

/// Creator cards for a filtered list, shared by Browse and Search so
/// both screens render the same card and open the same profile.
List<Widget> _creatorCards(
    BuildContext context, List<Creator> creators, OpenScreen onOpen) {
  return creators.asMap().entries.map((e) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: FadeSlideIn(
          delayMs: e.key * 70,
          child: _CreatorCard(
            creator: e.value,
            onOpen: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => CreatorProfilePage(
                  creatorId: e.value.id,
                  onOpen: onOpen,
                ),
              ),
            ),
          ),
        ),
      )).toList();
}

/// Search screen, opened from the search icon in the browse header.
/// All filtering lives here and nowhere else on Browse: the query
/// field, the Category dropdown (All + the 47 canonical categories),
/// the City dropdown and the Sort by dropdown. Every change applies
/// live to the results below and is reported back through
/// [onFiltersChanged], so going back to Browse keeps the same filter.
class BrowseSearchPage extends StatefulWidget {
  final List<Creator> creators;
  final String query;
  final String category;
  final String city;
  final BrowseSort sort;
  final OpenScreen onOpen;
  final void Function(
      String query, String category, String city, BrowseSort sort)
      onFiltersChanged;

  const BrowseSearchPage({
    super.key,
    required this.creators,
    required this.query,
    required this.category,
    required this.city,
    required this.sort,
    required this.onOpen,
    required this.onFiltersChanged,
  });

  @override
  State<BrowseSearchPage> createState() => _BrowseSearchPageState();
}

class _BrowseSearchPageState extends State<BrowseSearchPage> {
  late String _query;
  late String _category;
  late String _city;
  late BrowseSort _sort;
  late final TextEditingController _search;

  @override
  void initState() {
    super.initState();
    _query = widget.query;
    _category = widget.category;
    _city = widget.city;
    _sort = widget.sort;
    _search = TextEditingController(text: _query);
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _apply() =>
      widget.onFiltersChanged(_query, _category, _city, _sort);

  @override
  Widget build(BuildContext context) {
    final cities = <String>{
      'All',
      for (final cr in widget.creators) if (cr.city.isNotEmpty) cr.city,
    }.toList()
      ..sort();
    final filtered = filterCreators(
      widget.creators,
      category: _category,
      city: _city,
      query: _query,
      sort: _sort,
    );
    return Scaffold(
      appBar: AppBar(
        title: TextField(
          controller: _search,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: 'Search creators or categories',
            border: InputBorder.none,
          ),
          onChanged: (v) => setState(() {
            _query = v.trim();
            _apply();
          }),
        ),
        actions: [
          if (_query.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.clear),
              tooltip: 'Clear search',
              onPressed: () => setState(() {
                _search.clear();
                _query = '';
                _apply();
              }),
            ),
        ],
      ),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        DropdownButtonFormField<String>(
          initialValue: _category,
          decoration: const InputDecoration(
            labelText: 'Category',
            border: OutlineInputBorder(),
            contentPadding:
                EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          ),
          isExpanded: true,
          items: ['All', ...creatorCategories]
              .map((c) => DropdownMenuItem(value: c, child: Text(c)))
              .toList(),
          onChanged: (v) => setState(() {
            _category = v ?? 'All';
            _apply();
          }),
        ),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
            child: DropdownButtonFormField<String>(
              initialValue: _city,
              decoration: const InputDecoration(
                labelText: 'City',
                border: OutlineInputBorder(),
                contentPadding:
                    EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              ),
              isExpanded: true,
              items: cities
                  .map((c) => DropdownMenuItem(
                        value: c,
                        child: Text(c,
                            softWrap: false,
                            overflow: TextOverflow.ellipsis),
                      ))
                  .toList(),
              onChanged: (v) => setState(() {
                _city = v ?? 'All';
                _apply();
              }),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: DropdownButtonFormField<BrowseSort>(
              initialValue: _sort,
              decoration: const InputDecoration(
                labelText: 'Sort by',
                border: OutlineInputBorder(),
                contentPadding:
                    EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              ),
              isExpanded: true,
              items: const [
                DropdownMenuItem(
                    value: BrowseSort.featured,
                    child: Text('Featured first')),
                DropdownMenuItem(
                    value: BrowseSort.popularity,
                    child: Text('Most popular')),
                DropdownMenuItem(
                    value: BrowseSort.engagement,
                    child: Text('Most engaging')),
              ],
              onChanged: (v) => setState(() {
                _sort = v ?? BrowseSort.featured;
                _apply();
              }),
            ),
          ),
        ]),
        const SizedBox(height: 12),
        if (widget.creators.isEmpty)
          const EmptyState(
            title: 'No creators yet',
            body:
                'No creator has joined the marketplace yet. The owner adds the first creator in the admin app. Nothing here is invented.',
          )
        else if (filtered.isEmpty)
          const EmptyState(
            title: 'Nothing matches',
            body: 'Try a different search, category, city or sort.',
          )
        else
          ..._creatorCards(context, filtered, widget.onOpen),
      ]),
    );
  }
}

class _CreatorCard extends StatelessWidget {
  final Creator creator;
  final VoidCallback onOpen;
  const _CreatorCard({required this.creator, required this.onOpen});
  @override
  Widget build(BuildContext context) {
    return Card(
      child: InkWell(
        onTap: onOpen,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CreatorAvatar(initials: creator.initials, size: 46),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      Flexible(
                        child: Text(creator.displayName,
                            softWrap: false,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontWeight: FontWeight.bold, fontSize: 15)),
                      ),
                      if (creator.isFeatured) ...[
                        const SizedBox(width: 6),
                        const MPBadge('Featured'),
                      ],
                    ]),
                    Text(
                        '${creator.creatorName} · ${creator.handle}',
                        style: const TextStyle(
                            color: MarketplaceTheme.muted, fontSize: 13)),
                    Text(
                        '${creator.category} · ${creator.city}',
                        style: const TextStyle(
                            color: MarketplaceTheme.muted, fontSize: 13)),
                    if (creator.totalViews > 0 ||
                        creator.engagementTotal > 0)
                      Text(
                        '${formatCompact(creator.totalViews)} views · ${formatCompact(creator.engagementTotal)} engagement',
                        style: const TextStyle(
                            color: MarketplaceTheme.muted, fontSize: 13)),
                    Text(
                      creator.followersText ?? 'Followers updated by owner',
                      style: const TextStyle(
                          color: MarketplaceTheme.muted, fontSize: 13),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: onOpen,
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, 36),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                ),
                child: const Text('Book now', softWrap: false),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------- Creator profile ----------------

class CreatorProfilePage extends StatefulWidget {
  final String creatorId;
  final OpenScreen onOpen;
  const CreatorProfilePage({
    super.key,
    required this.creatorId,
    required this.onOpen,
  });
  @override
  State<CreatorProfilePage> createState() => _CreatorProfilePageState();
}

class _CreatorProfilePageState extends State<CreatorProfilePage> {
  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 4,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Creator profile'),
          bottom: const TabBar(tabs: [
            Tab(text: 'Overview'),
            Tab(text: 'Ads'),
            Tab(text: 'Shoots'),
            Tab(text: 'Videos'),
          ]),
        ),
        body: StreamBuilder<Creator?>(
          stream: MarketplaceService.creatorStream(widget.creatorId),
          builder: (c, snap) {
            final cr = snap.data;
            if (cr == null || cr.isEmpty) {
              return const EmptyState(
                title: 'Creator not found',
                body:
                    'This creator profile is not set up yet. The owner adds creator details in the admin app.',
              );
            }
            return TabBarView(children: [
              _overview(cr),
              _serviceTab(cr, 'Ads'),
              _serviceTab(cr, 'Shoots'),
              _serviceTab(cr, 'Videos'),
            ]);
          },
        ),
      ),
    );
  }

  /// One service per tab: what it is, whether the creator offers it,
  /// and a direct book button that opens the booking form with that
  /// service preselected. Payment goes to the creator's own UPI.
  Widget _serviceTab(Creator cr, String service) {
    final offered = cr.services.isEmpty || cr.services.contains(service);
    const descriptions = {
      'Ads':
          'Short promotional videos for your business, made by this creator.',
      'Shoots': 'On-location shoots with this creator.',
      'Videos': 'Custom video content made for you.',
    };
    return ListView(padding: const EdgeInsets.all(16), children: [
      Text(service,
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
      const SizedBox(height: 8),
      Text(descriptions[service]!),
      const SizedBox(height: 8),
      if (!offered)
        const Text('This creator does not list this service.',
            style: TextStyle(color: MarketplaceTheme.muted))
      else ...[
        if (cr.upiId == null || cr.upiId!.isEmpty)
          const Text(
              'This creator has not set a UPI ID yet, so direct UPI payment is unavailable. Booking still works; the owner confirms payment.',
              style: TextStyle(color: MarketplaceTheme.muted))
        else
          Text('Payment goes directly to the creator UPI ${cr.upiId}.'),
        const SizedBox(height: 16),
        AmberButton(
          label: 'Book $service',
          onPressed: () => MarketplaceNavigation.openBooking?.call(
              context, cr.id, cr.displayName,
              service: service),
        ),
      ],
    ]);
  }

  Widget _overview(Creator cr) {
    return FadeSlideIn(
      child: ListView(padding: const EdgeInsets.all(16), children: [
                Container(
                  height: 104,
                  decoration: BoxDecoration(
                    color: MarketplaceTheme.card2,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  alignment: Alignment.topRight,
                  padding: const EdgeInsets.all(8),
                  child: cr.isFeatured
                      ? const MPBadge('Featured')
                      : null,
                ),
                Transform.translate(
                  offset: const Offset(0, -24),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Container(
                        decoration: BoxDecoration(
                          border: Border.all(
                              color: MarketplaceTheme.bg, width: 3),
                          borderRadius: BorderRadius.circular(31),
                        ),
                        child: CreatorAvatar(
                            initials: cr.initials, size: 62),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(cr.displayName,
                                style: const TextStyle(
                                    fontSize: 20,
                                    fontWeight: FontWeight.bold)),
                            Text(
                                '${cr.creatorName} · ${cr.handle}',
                                style: const TextStyle(
                                    color: MarketplaceTheme.muted)),
                            Text(cr.city,
                                style: const TextStyle(
                                    color: MarketplaceTheme.muted)),
                          ],
                        ),
                      ),
                      _FollowButton(creatorId: widget.creatorId),
                    ],
                  ),
                ),
                if (cr.bio != null) Text(cr.bio!),
                if (cr.phone != null) ...[
                  const SizedBox(height: 8),
                  Row(children: [
                    OutlinedButton(
                      onPressed: () async {
                        final uri = Uri.parse('tel:${cr.phone}');
                        if (await canLaunchUrl(uri)) {
                          await launchUrl(uri);
                        }
                      },
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 36),
                        padding:
                            const EdgeInsets.symmetric(horizontal: 12),
                      ),
                      child: const Text('Call', softWrap: false),
                    ),
                    const SizedBox(width: 8),
                    Text('Direct call: ${cr.phone}',
                        style: const TextStyle(
                            color: MarketplaceTheme.muted)),
                  ]),
                ],
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    _Stat(cr.followersText ?? 'n/a', 'Followers'),
                    _Stat(
                        cr.ratingCount == 0
                            ? 'n/a'
                            : '★${cr.ratingAvg.toStringAsFixed(1)} · ${cr.ratingCount} reviews',
                        'Rating'),
                    _Stat('${cr.completedCount}', 'Bookings done'),
                  ],
                ),
                const SizedBox(height: 16),
                const Text('Verified analytics',
                    style: TextStyle(fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                _VerifiedAnalytics(creator: cr),
                const SizedBox(height: 16),
                if (widget.creatorId == 'kya-bro') ...[
                  const Text('Recent viral video',
                      style: TextStyle(fontWeight: FontWeight.bold)),
                  const SizedBox(height: 8),
                  StreamBuilder<List<ViralPick>>(
                    stream: FirestoreService.viralPicksStream(),
                    builder: (c, vsnap) {
                      final picks = vsnap.data ?? [];
                      if (picks.isEmpty) {
                        return const Card(
                          child: ListTile(
                            title: Text('Recent viral video'),
                            subtitle:
                                Text('Viral pick updated by owner.'),
                          ),
                        );
                      }
                      final v = picks.first;
                      return Card(
                        child: ListTile(
                          leading: const Icon(Icons.play_circle),
                          title: Text(v.title ?? 'Untitled video'),
                          subtitle: v.note == null
                              ? null
                              : Text(v.note!),
                          onTap: v.videoUrl == null
                              ? null
                              : () async {
                                  final uri = Uri.parse(v.videoUrl!);
                                  if (await canLaunchUrl(uri)) {
                                    await launchUrl(uri,
                                        mode: LaunchMode
                                            .externalApplication);
                                  }
                                },
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 16),
                ],
                const Text('Engagement this month',
                    style: TextStyle(fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                _EngagementGrid(
                  views: cr.monthViews,
                  likes: cr.monthLikes,
                  comments: cr.monthComments,
                  shares: cr.monthShares,
                ),
                const SizedBox(height: 12),
                const Text('Engagement this week',
                    style: TextStyle(fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                _EngagementGrid(
                  views: cr.weekViews,
                  likes: cr.weekLikes,
                  comments: cr.weekComments,
                  shares: cr.weekShares,
                ),
                const SizedBox(height: 16),
                const Text('Services and prices',
                    style: TextStyle(fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                if (widget.creatorId == 'kya-bro')
                  _KyaBroPlans()
                else
                  const Card(
                    child: ListTile(
                      title: Text('Prices set by the creator'),
                      subtitle: Text(
                          'This creator has not published service prices yet.'),
                    ),
                  ),
                const SizedBox(height: 16),
                AmberButton(
                  label: 'Book ${cr.displayName}',
                  onPressed: () => MarketplaceNavigation.openBooking
                      ?.call(context, cr.id, cr.displayName),
                ),
              ]),
    );
  }
}

class _Stat extends StatelessWidget {
  final String value;
  final String label;
  const _Stat(this.value, this.label);
  @override
  Widget build(BuildContext context) => Expanded(
        child: Column(children: [
          Text(value,
              textAlign: TextAlign.center,
              style: const TextStyle(
                  fontWeight: FontWeight.bold, fontSize: 14)),
          Text(label,
              textAlign: TextAlign.center,
              style: const TextStyle(
                  color: MarketplaceTheme.muted, fontSize: 12)),
        ]),
      );
}

/// Public verified-analytics block. A number is shown as verified ONLY
/// when it came from a live fetch (Instagram Graph API or YouTube Data
/// API); a typed number is shown with an amber "Self-reported,
/// unverified" badge, never as verified.
class _VerifiedAnalytics extends StatelessWidget {
  final Creator creator;
  const _VerifiedAnalytics({required this.creator});

  /// Badge in theme tokens only: amber for verified, neutral for
  /// self-reported. No green anywhere (see MarketplaceTheme).
  Widget _badge(String label, bool verified) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          color: verified ? MarketplaceTheme.amber : MarketplaceTheme.card2,
          borderRadius: BorderRadius.circular(12),
          border: verified
              ? null
              : Border.all(color: MarketplaceTheme.border),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            color: verified
                ? MarketplaceTheme.amberInk
                : MarketplaceTheme.muted,
          ),
        ),
      );

  Widget _row(String label, String value, Widget badge) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(value,
                    style: const TextStyle(fontWeight: FontWeight.bold)),
                Text(label,
                    style: const TextStyle(
                        color: MarketplaceTheme.muted, fontSize: 12)),
              ],
            ),
          ),
          badge,
        ]),
      );

  Widget _subhead(String label) => Padding(
        padding: const EdgeInsets.only(top: 8, bottom: 2),
        child: Align(
          alignment: Alignment.centerLeft,
          child: Text(label,
              style:
                  const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
        ),
      );

  /// Small grey note for a metric the platform does not expose, so a
  /// missing number is explained instead of silently dropped.
  Widget _note(String text) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Align(
          alignment: Alignment.centerLeft,
          child: Text(text,
              style: const TextStyle(
                  color: MarketplaceTheme.muted, fontSize: 12)),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final cr = creator;
    final rows = <Widget>[];
    // Instagram: verified account numbers + engagement summed over the
    // latest 25 posts (the Graph API has no account-level engagement).
    final hasInstagram = cr.verifiedMonthViews != null ||
        cr.verifiedFollowers != null ||
        cr.selfReportedMonthViews != null;
    if (hasInstagram) {
      rows.add(_subhead('Instagram'));
      if (cr.verifiedMonthViews != null) {
        rows.add(_row(
          'Monthly views, last 30 days (impressions via Meta)',
          formatCompact(cr.verifiedMonthViews!),
          _badge('Verified via Meta', true),
        ));
      } else if (cr.selfReportedMonthViews != null) {
        rows.add(_row(
          'Monthly views (what the creator entered)',
          formatCompact(cr.selfReportedMonthViews!),
          _badge('Self-reported, unverified', false),
        ));
      }
      if (cr.verifiedFollowers != null) {
        rows.add(_row(
          'Followers${cr.instagramFollowersGrowth30d == null ? '' : ' (${formatSignedCompact(cr.instagramFollowersGrowth30d!)} in 30 days)'}',
          formatCompact(cr.verifiedFollowers!),
          _badge('Verified via Meta', true),
        ));
      }
      if (cr.instagramReach30d != null) {
        rows.add(_row(
          'Reach, last 30 days',
          formatCompact(cr.instagramReach30d!),
          _badge('Verified via Meta', true),
        ));
      }
      if (cr.instagramProfileViews30d != null) {
        rows.add(_row(
          'Profile views, last 30 days',
          formatCompact(cr.instagramProfileViews30d!),
          _badge('Verified via Meta', true),
        ));
      }
      if (cr.instagramLikes30d != null) {
        rows.add(_row(
          'Likes, latest 25 posts',
          formatCompact(cr.instagramLikes30d!),
          _badge('Verified via Meta', true),
        ));
      }
      if (cr.instagramComments30d != null) {
        rows.add(_row(
          'Comments, latest 25 posts',
          formatCompact(cr.instagramComments30d!),
          _badge('Verified via Meta', true),
        ));
      }
      if (cr.instagramSaves30d != null) {
        rows.add(_row(
          'Saves, latest 25 posts',
          formatCompact(cr.instagramSaves30d!),
          _badge('Verified via Meta', true),
        ));
      }
      if (cr.instagramShares30d != null) {
        rows.add(_row(
          'Shares, latest 25 posts',
          formatCompact(cr.instagramShares30d!),
          _badge('Verified via Meta', true),
        ));
      }
      if (cr.instagramPlays30d != null) {
        rows.add(_row(
          'Reel / video plays, latest 25 posts',
          formatCompact(cr.instagramPlays30d!),
          _badge('Verified via Meta', true),
        ));
      }
    }
    // Facebook Page: insights + post sums. No saves anywhere in the
    // Facebook API — said plainly instead of faked.
    final hasFacebook = cr.facebookConnected ||
        cr.facebookFollowers != null ||
        cr.facebookViews30d != null;
    if (hasFacebook) {
      rows.add(_subhead(
        'Facebook Page${cr.facebookPageName == null ? '' : ' · ${cr.facebookPageName}'}',
      ));
      if (cr.facebookFollowers != null) {
        rows.add(_row(
          'Followers${cr.facebookFollowersGrowth30d == null ? '' : ' (${formatSignedCompact(cr.facebookFollowersGrowth30d!)} in 30 days)'}',
          formatCompact(cr.facebookFollowers!),
          _badge('Verified via Meta', true),
        ));
      }
      if (cr.facebookViews30d != null) {
        rows.add(_row(
          'Views, last 30 days',
          formatCompact(cr.facebookViews30d!),
          _badge('Verified via Meta', true),
        ));
      }
      if (cr.facebookReach30d != null) {
        rows.add(_row(
          'Reach, last 30 days',
          formatCompact(cr.facebookReach30d!),
          _badge('Verified via Meta', true),
        ));
      }
      if (cr.facebookProfileViews30d != null) {
        rows.add(_row(
          'Profile views, last 30 days',
          formatCompact(cr.facebookProfileViews30d!),
          _badge('Verified via Meta', true),
        ));
      }
      if (cr.facebookLikes30d != null) {
        rows.add(_row(
          'Likes, latest 25 posts',
          formatCompact(cr.facebookLikes30d!),
          _badge('Verified via Meta', true),
        ));
      }
      if (cr.facebookComments30d != null) {
        rows.add(_row(
          'Comments, latest 25 posts',
          formatCompact(cr.facebookComments30d!),
          _badge('Verified via Meta', true),
        ));
      }
      if (cr.facebookShares30d != null) {
        rows.add(_row(
          'Shares, latest 25 posts',
          formatCompact(cr.facebookShares30d!),
          _badge('Verified via Meta', true),
        ));
      }
      if (cr.facebookReactions30d != null) {
        rows.add(_row(
          'Reactions, latest 25 posts',
          formatCompact(cr.facebookReactions30d!),
          _badge('Verified via Meta', true),
        ));
      }
      rows.add(_note('Saves: Facebook does not expose saves via its API.'));
    }
    // YouTube: channel stats + 30-day Analytics. No saves count on
    // YouTube — added-to-playlists is the closest metric.
    if (cr.youtubeChannelId != null) {
      rows.add(_subhead(
        'YouTube${cr.youtubeChannelTitle == null ? '' : ' · ${cr.youtubeChannelTitle}'}',
      ));
      if (cr.youtubeSubscribers != null) {
        final net =
            cr.youtubeSubscribersGained30d != null && cr.youtubeSubscribersLost30d != null
                ? cr.youtubeSubscribersGained30d! -
                    cr.youtubeSubscribersLost30d!
                : null;
        rows.add(_row(
          'Subscribers${net == null ? '' : ' (${formatSignedCompact(net)} in 30 days)'}',
          formatCompact(cr.youtubeSubscribers!),
          _badge('Verified via YouTube', true),
        ));
      }
      if (cr.youtubeTotalViews != null) {
        rows.add(_row(
          'Total views',
          formatCompact(cr.youtubeTotalViews!),
          _badge('Verified via YouTube', true),
        ));
      }
      if (cr.youtubeViews30d != null) {
        rows.add(_row(
          'Views, last 30 days',
          formatCompact(cr.youtubeViews30d!),
          _badge('Verified via YouTube', true),
        ));
      }
      if (cr.youtubeWatchMinutes30d != null) {
        rows.add(_row(
          'Watch time, last 30 days',
          formatWatchTime(cr.youtubeWatchMinutes30d!),
          _badge('Verified via YouTube', true),
        ));
      }
      if (cr.youtubeLikes30d != null) {
        rows.add(_row(
          'Likes, last 30 days',
          formatCompact(cr.youtubeLikes30d!),
          _badge('Verified via YouTube', true),
        ));
      }
      if (cr.youtubeComments30d != null) {
        rows.add(_row(
          'Comments, last 30 days',
          formatCompact(cr.youtubeComments30d!),
          _badge('Verified via YouTube', true),
        ));
      }
      if (cr.youtubeShares30d != null) {
        rows.add(_row(
          'Shares, last 30 days',
          formatCompact(cr.youtubeShares30d!),
          _badge('Verified via YouTube', true),
        ));
      }
      if (cr.youtubeAddedToPlaylists30d != null) {
        rows.add(_row(
          'Added to playlists, last 30 days',
          formatCompact(cr.youtubeAddedToPlaylists30d!),
          _badge('Verified via YouTube', true),
        ));
      }
      rows.add(_note(
        'Saves: YouTube does not expose a saves count. Added to playlists is the closest metric.',
      ));
    }
    if (rows.isEmpty) {
      return const Card(
        child: ListTile(
          title: Text('No verified numbers yet'),
          subtitle: Text(
            'The creator has not connected Instagram, Facebook, or YouTube. Numbers they type are shown as self-reported, never as verified.',
          ),
        ),
      );
    }
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(children: rows),
      ),
    );
  }
}

class _EngagementGrid extends StatelessWidget {
  final int? views, likes, comments, shares;
  const _EngagementGrid({this.views, this.likes, this.comments, this.shares});
  @override
  Widget build(BuildContext context) {
    Widget cell(String label, int? v) => Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: MarketplaceTheme.card,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(v == null ? 'n/a' : _compact(v),
                  style: const TextStyle(fontWeight: FontWeight.bold)),
              Text(label,
                  style: const TextStyle(
                      color: MarketplaceTheme.muted, fontSize: 12)),
            ],
          ),
        );
    return GridView.count(
      crossAxisCount: 2,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      mainAxisSpacing: 8,
      crossAxisSpacing: 8,
      childAspectRatio: 2.6,
      children: [
        cell('Views', views),
        cell('Likes', likes),
        cell('Comments', comments),
        cell('Shares', shares),
      ],
    );
  }

  String _compact(int v) {
    if (v >= 1000000) return '${(v / 1000000).toStringAsFixed(1)}M';
    if (v >= 1000) return '${(v / 1000).toStringAsFixed(1)}K';
    return '$v';
  }
}

/// Services list for Kya Bro: the owner's global plans (v1). Other
/// creators show their own prices once per-creator plans exist; until then
/// the profile says so instead of inventing prices.
class _KyaBroPlans extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<Plan>>(
      stream: FirestoreService.plansStream(),
      builder: (c, s) {
        final plans = s.data ?? [];
        if (plans.isEmpty) {
          return const Card(
            child: ListTile(
              title: Text('Prices set by the creator'),
              subtitle:
                  Text('No service prices published yet. The owner sets them in the admin app.'),
            ),
          );
        }
        return Column(
          children: plans.map((p) => Card(
            child: ListTile(
              title: Text(p.name),
              subtitle: Text(
                  '${p.kind}${p.durationSeconds != null ? ' · ${p.durationSeconds}s' : ''}${p.storyCount != null ? ' · x${p.storyCount}' : ''}'),
              trailing: Text(inr(p.basePrice),
                  style: const TextStyle(fontWeight: FontWeight.bold)),
            ),
          )).toList(),
        );
      },
    );
  }
}

/// Follow is per device: the FCM token is the device identity we already
/// register. Tapping toggles a real Firestore document; the state survives
/// reloads. With no token (notifications unavailable) the button says so.
class _FollowButton extends StatefulWidget {
  final String creatorId;
  const _FollowButton({required this.creatorId});
  @override
  State<_FollowButton> createState() => _FollowButtonState();
}

class _FollowButtonState extends State<_FollowButton> {
  bool _busy = false;
  @override
  Widget build(BuildContext context) {
    return StreamBuilder<bool>(
      stream: MarketplaceService.followStream(widget.creatorId),
      builder: (c, s) {
        final following = s.data ?? false;
        return OutlinedButton(
          onPressed: _busy
              ? null
              : () async {
                  setState(() => _busy = true);
                  try {
                    await MarketplaceService.toggleFollow(
                        widget.creatorId, !following);
                  } catch (e) {
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('Follow failed: $e')));
                    }
                  } finally {
                    if (mounted) setState(() => _busy = false);
                  }
                },
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(0, 36),
            padding: const EdgeInsets.symmetric(horizontal: 12),
          ),
          child: Text(following ? 'Following' : 'Follow', softWrap: false),
        );
      },
    );
  }
}

// ---------------- Ranking ----------------

class RankingPage extends StatefulWidget {
  final OpenScreen onOpen;
  const RankingPage({super.key, required this.onOpen});
  @override
  State<RankingPage> createState() => _RankingPageState();
}

class _RankingPageState extends State<RankingPage> {
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Top creators')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        const Text('Public leaderboard',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        // All-time only: the public aggregates carry no time window, and
        // campaigns are party-scoped — a stranger must never read other
        // people's bookings to build a weekly or monthly rank.
        const Text('All-time ranks from completed bookings and ratings.',
            style: TextStyle(color: MarketplaceTheme.muted)),
        const SizedBox(height: 12),
        StreamBuilder<List<Creator>>(
          stream: MarketplaceService.creatorsStream(),
          builder: (c, crsnap) {
            final creators = {
              for (final cr in crsnap.data ?? []) cr.id: cr
            };
            final ranks =
                rankCreatorsFromAggregates(crsnap.data ?? []);
            if (ranks.isEmpty) {
              return const EmptyState(
                title: 'No rankings yet',
                body:
                    'Ranks appear once creators finish paid bookings.',
              );
            }
            return Column(
                  children: ranks.asMap().entries.map((e) {
                    final rank = e.key + 1;
                    final r = e.value;
                    final cr = creators[r.creatorId];
                    final name = cr?.displayName ?? r.creatorId;
                    return Card(
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Row(children: [
                          Text('$rank',
                              style: const TextStyle(
                                  fontSize: 20, fontWeight: FontWeight.bold)),
                          const SizedBox(width: 12),
                          CreatorAvatar(
                              initials: cr?.initials ?? '?', size: 40),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(children: [
                                  Flexible(
                                    child: Text(name,
                                        softWrap: false,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                            fontWeight: FontWeight.bold)),
                                  ),
                                  if (cr?.isFeatured == true) ...[
                                    const SizedBox(width: 6),
                                    const MPBadge('Featured'),
                                  ],
                                ]),
                                Text(
                                    '★${r.ratingAvg.toStringAsFixed(1)} · ${r.completed} bookings done',
                                    style: const TextStyle(
                                        color: MarketplaceTheme.muted,
                                        fontSize: 13)),
                              ],
                            ),
                          ),
                          FilledButton(
                            onPressed: () => Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => CreatorProfilePage(
                                  creatorId: r.creatorId,
                                  onOpen: widget.onOpen,
                                ),
                              ),
                            ),
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(0, 36),
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 12),
                            ),
                            child: const Text('Approach', softWrap: false),
                          ),
                        ]),
                      ),
                    );
                  }).toList(),
                );
          },
        ),
        const SizedBox(height: 16),
        const Text('How ranking works',
            style: TextStyle(fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        const _RuleCard('Completed bookings count the most',
            'Finished and delivered campaigns move a creator up.'),
        const _RuleCard('Ratings from real clients',
            'Only clients with a paid booking can rate.'),
        const _RuleCard('Featured is separate',
            'Paying for Featured adds a badge on browse. It never changes the rank.'),
      ]),
    );
  }
}

class _RuleCard extends StatelessWidget {
  final String title;
  final String body;
  const _RuleCard(this.title, this.body);
  @override
  Widget build(BuildContext context) => Card(
        child: ListTile(
          title: Text(title),
          subtitle: Text(body),
        ),
      );
}

// ---------------- Notifications ----------------

class NotificationsPage extends StatefulWidget {
  final OpenScreen onOpen;
  const NotificationsPage({super.key, required this.onOpen});
  @override
  State<NotificationsPage> createState() => _NotificationsPageState();
}

class _NotificationsPageState extends State<NotificationsPage> {
  @override
  void initState() {
    super.initState();
    // Notification permission is asked here, on the Notifications screen,
    // never at app start (user order 12 Dec 2026).
    NotificationService.requestPermission();
  }

  @override
  Widget build(BuildContext context) {
    // The inbox is scoped to one user: the query filters by the
    // signed-in uid server-side, and the rules refuse anyone else's
    // items. Anonymous users have a uid too.
    final uid = FirebaseAuth.instance.currentUser?.uid;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Notifications'),
        actions: [
          TextButton(
            onPressed: uid == null
                ? null
                : () => MarketplaceService.markAllNotificationsRead(
                    'client', uid),
            child: const Text('Mark all read'),
          ),
        ],
      ),
      body: uid == null
          ? const EmptyState(
              title: 'Sign in to see notifications',
              body:
                  'Your booking updates appear here once you are signed in.',
            )
          : StreamBuilder<List<AppNotification>>(
              stream:
                  MarketplaceService.notificationsStream('client', uid),
        builder: (c, s) {
          final items = s.data ?? [];
          if (items.isEmpty) {
            return const EmptyState(
              title: 'No notifications yet',
              body:
                  'Booking updates, delay alerts and delivery notices appear here. Tap any item to open its screen.',
            );
          }
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              const Text('Tap any item to open its screen',
                  style: TextStyle(color: MarketplaceTheme.muted)),
              const SizedBox(height: 8),
              ...items.map((n) => Card(
                    color: n.read
                        ? MarketplaceTheme.card
                        : MarketplaceTheme.card2,
                    child: ListTile(
                      leading: Icon(
                        n.screen == 'chat'
                            ? Icons.chat_bubble_outline
                            : n.screen == 'payment'
                                ? Icons.payments_outlined
                                : n.title
                                        .toLowerCase()
                                        .contains('delay')
                                    ? Icons.warning_amber_outlined
                                    : Icons.check_circle_outline,
                        color: n.title.toLowerCase().contains('delay')
                            ? MarketplaceTheme.amber
                            : Colors.white,
                      ),
                      title: Text(n.title,
                          style: TextStyle(
                              fontWeight: n.read
                                  ? FontWeight.normal
                                  : FontWeight.bold)),
                      subtitle: Text('${n.body}\nOpens: ${_screenName(n.screen)}',
                          style: const TextStyle(
                              color: MarketplaceTheme.muted)),
                      isThreeLine: true,
                      onTap: () {
                        MarketplaceService.markNotificationRead(n.id);
                        widget.onOpen(n.screen, n.refId);
                      },
                    ),
                  )),
            ],
          );
        },
      ),
    );
  }

  String _screenName(String screen) {
    switch (screen) {
      case 'chat':
        return 'Chat';
      case 'payment':
        return 'Payment receipt';
      case 'booking':
        return 'Booking detail';
      case 'ranking':
        return 'Top creators';
      case 'campaign':
      default:
        return 'Campaign detail';
    }
  }
}

// ---------------- More ----------------

class MorePage extends StatelessWidget {
  final OpenScreen onOpen;
  const MorePage({super.key, required this.onOpen});
  Widget _option({
    required BuildContext context,
    required IconData icon,
    required String title,
    required String subtitle,
    required Widget page,
  }) {
    return Card(
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(12)),
        side: BorderSide(color: MarketplaceTheme.border),
      ),
      child: ListTile(
        leading: Icon(icon),
        title: Text(title),
        subtitle: Text(subtitle),
        trailing: const Icon(Icons.chevron_right),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        onTap: () => Navigator.of(context)
            .push(MaterialPageRoute(builder: (_) => page)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Clear visible 16px gaps between cards (4px grid) so each option
    // reads as its own card, never stuck to its neighbour. Footer is
    // anchored at the bottom of the screen so the page never reads as
    // half empty. The column stretches to the full viewport height; on
    // a short screen it scrolls instead of clipping.
    return LayoutBuilder(
      builder: (context, constraints) {
        return SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: IntrinsicHeight(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text('More',
                        style: TextStyle(
                            fontSize: 20, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 16),
                    _option(
                      context: context,
                      icon: Icons.person_outline,
                      title: 'Creator account',
                      subtitle:
                          'Register as a creator, sign in, see your bookings and manage your profile',
                      page: CreatorAccountPage(onOpen: onOpen),
                    ),
                    const SizedBox(height: 16),
                    _option(
                      context: context,
                      icon: Icons.notifications_outlined,
                      title: 'Notifications',
                      subtitle:
                          'Booking updates, delay alerts, delivery notices',
                      page: NotificationsPage(onOpen: onOpen),
                    ),
                    const SizedBox(height: 16),
                    _option(
                      context: context,
                      icon: Icons.leaderboard_outlined,
                      title: 'Top creators',
                      subtitle: 'Public leaderboard and ranking rules',
                      page: RankingPage(onOpen: onOpen),
                    ),
                    const Spacer(),
                    const SizedBox(height: 16),
                    const Text(
                        'हमर Creators marketplace: creators take bookings, clients track campaigns, payments go to the creator directly by UPI.',
                        style: TextStyle(
                            color: MarketplaceTheme.muted, fontSize: 12)),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
