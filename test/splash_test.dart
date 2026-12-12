import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kya_bro_booking/splash.dart';

void main() {
  testWidgets('BrandedSplash shows the wordmark, then the child',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: BrandedSplash(child: Text('home screen')),
    ));

    expect(find.text('हमर Creators'), findsOneWidget);
    expect(find.text('home screen'), findsNothing);

    await tester.pump(const Duration(milliseconds: 1200));
    await tester.pump();

    expect(find.text('home screen'), findsOneWidget);
    expect(find.text('हमर Creators'), findsNothing);
  });
}
