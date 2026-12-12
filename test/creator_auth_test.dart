import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kya_bro_booking/creator_auth.dart';
import 'package:kya_bro_booking/marketplace_theme.dart';

/// Structural tests for the Creator auth screens (Muse-app style, Meta
/// Astryx tokens). These lock the two defects the user reported on 12 Dec
/// 2026: no duplicate "Create account" button, and no red config banner
/// on load when Google sign-in is not configured — the button is disabled
/// with a small note instead.
///
/// NOTE: these are deliberately NOT pixel goldens. The screens were
/// verified visually from golden PNGs (test/goldens/, read by a human
/// during the fix), but exact-pixel comparison drifts ~0.15% between
/// machines (font rasterization on the CI runner vs this VM) and fails
/// CI for no real defect. The assertions below lock the defects
/// themselves instead of pixels.
void main() {
  Widget wrap(Widget child) => MaterialApp(
        theme: MarketplaceTheme.theme,
        home: Scaffold(body: child),
      );

  testWidgets('chooser, Google ready: one primary action, no error',
      (tester) async {
    await tester.pumpWidget(wrap(const CreatorAuthHome(
      googleReady: true,
      facebookReady: true,
      onGoogle: null,
      onFacebook: null,
      onEmail: null,
      onPhone: null,
    )));
    await tester.pumpAndSettle();

    expect(find.text('Create account'), findsNothing);
    expect(find.text('Sign in with Google'), findsOneWidget);
    expect(find.text('Continue with Email'), findsOneWidget);
    expect(find.text('Continue with Facebook'), findsOneWidget);
    expect(find.text('Continue with Phone'), findsOneWidget);
    expect(find.text('Not set up yet'), findsNothing);
    expect(find.byType(AuthErrorCard), findsNothing);
  });

  testWidgets('chooser, Google unconfigured: disabled, note, no banner',
      (tester) async {
    await tester.pumpWidget(wrap(const CreatorAuthHome(
      googleReady: false,
      facebookReady: true,
      onGoogle: null,
      onFacebook: null,
      onEmail: null,
      onPhone: null,
    )));
    await tester.pumpAndSettle();

    // Small note, not a screaming banner.
    expect(find.text('Not set up yet'), findsOneWidget);
    expect(find.textContaining('not configured'), findsNothing);
    expect(find.textContaining('Bad state'), findsNothing);
    expect(find.byType(AuthErrorCard), findsNothing);
    // Tapping the disabled tile does nothing: no error, no navigation.
    await tester.tap(find.text('Sign in with Google'));
    await tester.pump();
    expect(find.byType(AuthErrorCard), findsNothing);
    expect(find.text('Creator account'), findsOneWidget);
  });

  testWidgets('email auth screen, create mode: exactly one Create account',
      (tester) async {
    await tester.pumpWidget(wrap(const EmailAuthScreen()));
    await tester.pumpAndSettle();

    expect(find.text('Create account'), findsOneWidget);
    expect(find.text('Sign in'), findsNothing);
    expect(find.byType(AuthErrorCard), findsNothing);
  });

  testWidgets('phone auth screen: one purpose, no crammed sections',
      (tester) async {
    await tester.pumpWidget(wrap(const PhoneAuthScreen()));
    await tester.pumpAndSettle();

    expect(find.text('Continue with Phone'), findsOneWidget);
    expect(find.text('Send code'), findsOneWidget);
    expect(find.byType(AuthErrorCard), findsNothing);
  });
}
