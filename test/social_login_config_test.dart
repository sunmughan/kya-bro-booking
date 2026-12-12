import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kya_bro_booking/creator_auth.dart';
import 'package:kya_bro_booking/marketplace_theme.dart';

/// Locks the social-login fixes from 13 Dec 2026 (user screenshots 01:06
/// IST showed all three logins broken on the Creator account screen):
/// 1. Facebook login threw MissingPluginException because the manifest
///    carried the placeholder app id "0", so the Facebook SDK could not
///    init and the plugin registration was swallowed. The manifest must
///    carry the real Meta App ID for "हमर Creators".
/// 2. The phone screen showed a fake test number (+919876543210) in the
///    number field. No fake number may appear on that screen; the honest
///    Spark-plan SMS note stays.
void main() {
  test('Android manifest carries the real Facebook App ID', () {
    final strings = File(
      'android/app/src/main/res/values/strings.xml',
    ).readAsStringSync();
    expect(
      strings,
      contains('<string name="facebook_app_id">1892323839101000</string>'),
    );
    expect(
      strings,
      contains(
        '<string name="fb_login_protocol_scheme">fb1892323839101000</string>',
      ),
    );
    expect(strings, isNot(contains('facebook_app_id">0<')));
  });

  testWidgets('phone screen shows no fake test number', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: MarketplaceTheme.theme,
        home: const Scaffold(body: PhoneAuthScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Your mobile number'), findsOneWidget);
    expect(find.text('+919876543210'), findsNothing);
    // The honest Spark-plan note stays: SMS codes cannot arrive on the
    // free plan, and Blaze is never enabled.
    expect(find.textContaining('Blaze (paid) plan'), findsOneWidget);
    expect(find.text('Send code'), findsOneWidget);
  });
}
