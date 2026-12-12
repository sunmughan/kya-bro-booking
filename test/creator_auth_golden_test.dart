import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kya_bro_booking/creator_auth.dart';
import 'package:kya_bro_booking/marketplace_theme.dart';

/// Golden tests for the Creator auth screens (Muse-app style, Meta Astryx
/// tokens). These lock the two defects the user reported on 12 Dec 2026:
/// no duplicate "Create account" button, and no red config banner on load
/// when Google sign-in is not configured — the button is disabled with a
/// small note instead.
///
/// Real Roboto + a 6-glyph MaterialIcons subset are loaded from
/// test/fonts (bundled with the repo so CI can load them too) so the
/// goldens show real text, not the Ahem placeholder blocks flutter_test
/// uses by default.
void main() {
  setUpAll(() async {
    // flutter test runs with CWD = package root; Platform.script points
    // at the compiled test entrypoint under the package root. Try both.
    final candidates = <String>[
      '${Directory.current.path}/test/fonts',
      '${File(Platform.script.toFilePath()).parent.path}/test/fonts',
      '${File(Platform.script.toFilePath()).parent.path}/fonts',
    ];
    final fontsDir = candidates.firstWhere(
      (dir) => File('$dir/Roboto-Regular.ttf').existsSync(),
      orElse: () => candidates.first,
    );
    Future<ByteData> loadFont(String name) =>
        File('$fontsDir/$name').readAsBytes().then(
              (bytes) => ByteData.view(bytes.buffer),
            );
    final roboto = FontLoader('Roboto')..addFont(loadFont('Roboto-Regular.ttf'));
    await roboto.load();
    final robotoBold = FontLoader('Roboto')..addFont(loadFont('Roboto-Bold.ttf'));
    await robotoBold.load();
    final icons = FontLoader('MaterialIcons')
      ..addFont(loadFont('MaterialIcons-subset.otf'));
    await icons.load();
  });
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
    expect(find.text('Not set up yet'), findsNothing);
    await expectLater(
      find.byType(CreatorAuthHome),
      matchesGoldenFile('goldens/creator_auth_home_google_ready.png'),
    );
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

    expect(find.text('Not set up yet'), findsOneWidget);
    expect(find.textContaining('not configured'), findsNothing);
    expect(find.textContaining('Bad state'), findsNothing);
    await expectLater(
      find.byType(CreatorAuthHome),
      matchesGoldenFile('goldens/creator_auth_home_google_unset.png'),
    );
  });

  testWidgets('email auth screen, create mode: exactly one Create account',
      (tester) async {
    await tester.pumpWidget(wrap(const EmailAuthScreen()));
    await tester.pumpAndSettle();

    expect(find.text('Create account'), findsOneWidget);
    expect(find.text('Sign in'), findsNothing);
    await expectLater(
      find.byType(EmailAuthScreen),
      matchesGoldenFile('goldens/creator_auth_email_create.png'),
    );
  });

  testWidgets('phone auth screen: one purpose, no crammed sections',
      (tester) async {
    await tester.pumpWidget(wrap(const PhoneAuthScreen()));
    await tester.pumpAndSettle();

    expect(find.text('Continue with Phone'), findsOneWidget);
    await expectLater(
      find.byType(PhoneAuthScreen),
      matchesGoldenFile('goldens/creator_auth_phone.png'),
    );
  });
}
