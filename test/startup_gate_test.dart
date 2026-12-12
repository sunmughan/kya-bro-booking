import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kya_bro_booking/main.dart';

void main() {
  testWidgets('StartupGate shows the splash first, then the child',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: StartupGate(child: Text('home screen')),
    ));

    // First frame is the splash itself: the user never sees a black
    // screen while backend init runs behind it.
    expect(find.text('हमर Creators'), findsOneWidget);
    expect(find.text('Book creators'), findsOneWidget);
    expect(find.text('home screen'), findsNothing);

    // After backend init and the 1200ms minimum, the child appears.
    await tester.pump(const Duration(milliseconds: 1200));
    await tester.pump();

    expect(find.text('home screen'), findsOneWidget);
    expect(find.text('हमर Creators'), findsNothing);
  });
}
