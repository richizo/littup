// This is a basic Flutter widget test.
import 'package:flutter_test/flutter_test.dart';

import 'package:littup/main.dart';

void main() {
  testWidgets('cockpit renders machines screen', (WidgetTester tester) async {
    await tester.pumpWidget(const LittupApp());
    expect(find.text('Suas máquinas'), findsOneWidget);
    expect(find.text('Nova máquina'), findsOneWidget);
  });
}
