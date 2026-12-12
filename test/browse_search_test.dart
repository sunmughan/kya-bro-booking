import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kya_bro_booking/marketplace.dart';
import 'package:kya_bro_booking/marketplace_models.dart';
import 'package:kya_bro_booking/marketplace_theme.dart';

/// Locks for the browse/search rework the user ordered on 13 Dec 2026:
/// (1) no "All" pill and no pills row anywhere on Browse; (2) search
/// lives behind the header search icon and opens as a full search
/// screen; (3) Category, City and Sort by dropdowns live INSIDE that
/// search screen, never as separate rows on Browse; (4) nothing added
/// may eat screen height: the header stays 48px and Browse shows no
/// extra bar above its content; (5) search actually filters by name
/// and category, end to end.
void main() {
  Widget wrap(Widget child) => MaterialApp(
        theme: MarketplaceTheme.theme,
        home: Scaffold(body: child),
      );

  const seeded = [
    Creator(
      id: 'a',
      displayName: 'Asha Sharma',
      creatorName: 'Asha',
      handle: '@asha',
      city: 'Bhilai',
      category: 'Comedy',
      contentStyle: 'Video',
    ),
    Creator(
      id: 'b',
      displayName: 'Ravi Verma',
      creatorName: 'Ravi',
      handle: '@ravi',
      city: 'Raipur',
      category: 'Dance',
      contentStyle: 'Video',
    ),
    Creator(
      id: 'c',
      displayName: 'Meera Nair',
      creatorName: 'Meera',
      handle: '@meera',
      city: 'Durg',
      category: 'Comedy',
      contentStyle: 'Photo',
    ),
  ];

  Widget searchPage({
    List<Creator> creators = seeded,
    void Function(String, String, String, BrowseSort)? onChanged,
  }) =>
      wrap(BrowseSearchPage(
        creators: creators,
        query: '',
        category: 'All',
        city: 'All',
        sort: BrowseSort.featured,
        onOpen: (_, __) {},
        onFiltersChanged: onChanged ?? (_, __, ___, ____) {},
      ));

  testWidgets('Search screen: filters inside, no pills, all creators shown',
      (tester) async {
    await tester.pumpWidget(searchPage());
    await tester.pumpAndSettle();

    expect(find.text('Category'), findsOneWidget);
    expect(find.text('City'), findsOneWidget);
    expect(find.text('Sort by'), findsOneWidget);
    expect(find.byType(ChoiceChip), findsNothing);
    expect(find.text('All'), findsNWidgets(2)); // Category + City
    expect(find.text('Asha Sharma'), findsOneWidget);
    expect(find.text('Ravi Verma'), findsOneWidget);
    expect(find.text('Meera Nair'), findsOneWidget);
  });

  testWidgets('Search filters by name and reports the query back',
      (tester) async {
    final seen = <String>[];
    await tester.pumpWidget(searchPage(
        onChanged: (q, _, __, ___) => seen.add(q)));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'asha');
    await tester.pump();

    expect(find.text('Asha Sharma'), findsOneWidget);
    expect(find.text('Ravi Verma'), findsNothing);
    expect(find.text('Meera Nair'), findsNothing);
    expect(seen, contains('asha'));

    await tester.enterText(find.byType(TextField), 'zzz');
    await tester.pump();
    expect(find.text('Nothing matches'), findsOneWidget);
  });

  testWidgets('Search filters by category dropdown', (tester) async {
    await tester.pumpWidget(searchPage());
    await tester.pumpAndSettle();

    await tester.tap(find.byType(DropdownButtonFormField<String>).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Comedy').last);
    await tester.pumpAndSettle();

    expect(find.text('Asha Sharma'), findsOneWidget);
    expect(find.text('Meera Nair'), findsOneWidget);
    expect(find.text('Ravi Verma'), findsNothing);
  });

  testWidgets('Search with no creators: honest empty state, filters stay',
      (tester) async {
    await tester.pumpWidget(searchPage(creators: const []));
    await tester.pumpAndSettle();

    expect(find.text('No creators yet'), findsOneWidget);
    expect(find.text('Category'), findsOneWidget);
    expect(find.byType(ChoiceChip), findsNothing);
  });

  // NOTE: BrowsePage itself is not pumped here: it subscribes to the
  // Firestore creators stream in build, and without a Firebase app
  // that throws [core/no-app] before anything renders. The browse
  // layout locks live in more_home_layout_test.dart (header height
  // 48px, search icon inside the header before the bell), and the
  // search screen tests above prove the filters moved inside search.
}
