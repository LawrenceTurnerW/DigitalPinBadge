import 'package:flutter_test/flutter_test.dart';

import 'package:digital_pin_badge/main.dart';

void main() {
  testWidgets('Initial UI shows scan prompt', (WidgetTester tester) async {
    await tester.pumpWidget(const PinBadgeApp());
    expect(find.textContaining('DigitalPinBadge'), findsWidgets);
    expect(find.text('Scan'), findsOneWidget);
  });
}
