import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kya_bro_booking/admin_ui.dart';
import 'package:kya_bro_booking/marketplace.dart';
import 'package:kya_bro_booking/marketplace_theme.dart';

/// Layout locks for the defects the user reported on 13 Dec 2026:
/// (1) the More screen cards looked stuck together with no visible gap
/// between them and the bottom half of the screen sat empty; (2) the
/// "हमर Creators" brand title sat at the top of every screen (Home,
/// Campaigns, Chat, More, impersonation view, Admin). Every tab now
/// carries its own functional header instead ("Browse creators" + bell,
/// "My campaigns", "Messages", "More", "Admin").
void main() {
  Widget wrap(Widget child) => MaterialApp(
        theme: MarketplaceTheme.theme,
        home: Scaffold(body: child),
      );

  testWidgets('More: exactly 3 option cards, one clear visible gap, footer at bottom',
      (tester) async {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(wrap(MorePage(onOpen: (_, __) {})));
    await tester.pumpAndSettle();

    expect(find.text('Creator account'), findsOneWidget);
    expect(find.text('Notifications'), findsOneWidget);
    expect(find.text('Top creators'), findsOneWidget);
    expect(find.byType(Card), findsNWidgets(3));

    // Gaps between consecutive cards are equal and clearly visible
    // (16px), never stuck together.
    final rects = find.byType(Card).evaluate().map((e) {
      final box = e.renderObject as RenderBox;
      return box.localToGlobal(Offset.zero) & box.size;
    }).toList();
    final gap1 = rects[1].top - rects[0].bottom;
    final gap2 = rects[2].top - rects[1].bottom;
    expect(gap1, 16.0);
    expect(gap2, 16.0);

    // Each card has a visible border so its edge reads against the
    // background even at a glance.
    for (final card in find.byType(Card).evaluate()) {
      final shape = (card.widget as Card).shape;
      expect(shape, isA<RoundedRectangleBorder>());
      expect((shape as RoundedRectangleBorder).side.color,
          MarketplaceTheme.border);
    }

    // Footer text sits at the bottom of the screen, not mid-screen.
    final footer = tester.getRect(
        find.textContaining('payments go to the creator directly'));
    expect(footer.bottom, greaterThan(780));
    expect(footer.bottom, lessThanOrEqualTo(844));
  });

  testWidgets('Browse header: Browse creators + search + bell, no app title',
      (tester) async {
    var searched = false;
    await tester.pumpWidget(wrap(BrowseHeader(
      onOpen: (_, __) {},
      onSearch: () => searched = true,
    )));
    await tester.pumpAndSettle();

    expect(find.text('Browse creators'), findsOneWidget);
    expect(find.byIcon(Icons.search), findsOneWidget);
    expect(find.byIcon(Icons.notifications_outlined), findsOneWidget);
    expect(find.text('हमर Creators'), findsNothing);

    // The search icon sits inside the existing header row, after the
    // title and before the bell: it adds no height and no extra bar.
    // (The Row itself stretches to the Scaffold body, so the lock is
    // on its content: every child is at most one icon-button tall.)
    expect(
        tester.getCenter(find.byIcon(Icons.search)).dx,
        lessThan(
            tester.getCenter(find.byIcon(Icons.notifications_outlined)).dx));
    // Both header buttons are exactly one icon-button tall (48px):
    // the search icon adds no height to the row.
    final buttons = find.byType(IconButton).evaluate().map((e) {
      final box = e.renderObject as RenderBox;
      return box.size;
    }).toList();
    expect(buttons.length, 2);
    expect(buttons[0].height, 48.0);
    expect(buttons[1].height, 48.0);
    final titleTop = tester.getRect(find.text('Browse creators')).top;
    final subtitleBottom =
        tester.getRect(find.text('Durg, Bhilai and nearby')).bottom;
    // The title block itself is 49px tall (its own two text lines);
    // both 48px buttons fit inside it, so the added search icon
    // cannot push the header any taller than it already was.
    expect(subtitleBottom - titleTop, lessThanOrEqualTo(49.0));

    await tester.tap(find.byIcon(Icons.search));
    expect(searched, isTrue);
  });

  testWidgets('Admin: AppBar title is Admin, no brand title', (tester) async {
    // Firestore is unavailable in tests, so AdminHome takes the
    // early-return branch and renders its AppBar directly.
    await tester.pumpWidget(wrap(const AdminHome()));
    await tester.pumpAndSettle();

    expect(find.text('Admin'), findsOneWidget);
    expect(find.text('हमर Creators Admin'), findsNothing);
    expect(find.text('हमर Creators'), findsNothing);
  });
}
